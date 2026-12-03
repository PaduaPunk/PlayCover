// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in, read-only view metadata and explicitly listed playback flags.
// Never read text, images, media, or arbitrary model payloads. Native policy
// observation is limited to the guarded scalar fields listed below.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <dlfcn.h>
#import <math.h>
#import <string.h>
#import <stdbool.h>
#import <stdint.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>

static const NSUInteger PCCaptureMaximumViews = 1500;
// The navigation, table, secure host and video cell can exceed 20 levels.
// Keep the global node budget while allowing the renderer itself to be reached.
static const NSUInteger PCCaptureMaximumDepth = 64;
static const NSUInteger PCCaptureMaximumLines = 79; // One additional header.
static NSTimer *PCCaptureDiagnosticTimer;
static NSString *PCCapturePreviousSignature;

@interface PCCaptureSnapshot : NSObject
@property(nonatomic) NSUInteger scanned;
@property(nonatomic) BOOL truncated;
@property(nonatomic, strong) NSMutableArray<NSString *> *primary, *secondary;
@property(nonatomic, strong) NSHashTable<UIViewController *> *controllers;
@end
@implementation PCCaptureSnapshot
- (instancetype)init {
    if ((self = [super init])) {
        _primary = [NSMutableArray new]; _secondary = [NSMutableArray new];
        _controllers = [NSHashTable weakObjectsHashTable];
    }
    return self;
}
@end

static NSString *PCCaptureClass(id object) {
    NSString *name = object != nil ? NSStringFromClass(object_getClass(object)) : @"nil";
    return name.length <= 160 ? name : [name substringToIndex:160];
}
static BOOL PCCaptureNamed(id object, NSString *name) {
    NSString *actual = PCCaptureClass(object);
    return [actual isEqualToString:name] || [actual hasSuffix:[@"." stringByAppendingString:name]] ||
        ([actual hasPrefix:@"_TtC"] && [actual hasSuffix:name]);
}
static NSString *PCCaptureNumber(CGFloat value) {
    return isfinite(value) ? [NSString stringWithFormat:@"%.2f", (double)value] : @"nonfinite";
}
static NSString *PCCaptureBounds(CGRect bounds) {
    return [NSString stringWithFormat:@"[%@,%@,%@,%@]", PCCaptureNumber(bounds.origin.x),
        PCCaptureNumber(bounds.origin.y), PCCaptureNumber(bounds.size.width), PCCaptureNumber(bounds.size.height)];
}
static UIViewController *PCCaptureOwner(UIView *view) {
    UIResponder *responder = view;
    for (NSUInteger depth = 0; responder != nil && depth < PCCaptureMaximumDepth; depth++, responder = responder.nextResponder)
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    return nil;
}
static BOOL PCCaptureVisible(UIView *view) {
    UIWindow *window = view.window;
    if (window == nil || window.hidden || window.alpha <= 0.01 ||
        !isfinite(view.bounds.size.width) || !isfinite(view.bounds.size.height) ||
        view.bounds.size.width <= 0 || view.bounds.size.height <= 0) return NO;
    UIView *ancestor = view;
    double effectiveAlpha = 1;
    for (NSUInteger depth = 0; ancestor != nil && depth <= PCCaptureMaximumDepth; depth++, ancestor = ancestor.superview) {
        if (ancestor.hidden || !isfinite(ancestor.alpha) || ancestor.alpha <= 0.01) return NO;
        effectiveAlpha *= ancestor.alpha;
        if (effectiveAlpha <= 0.01) return NO;
        if (ancestor.clipsToBounds && !CGRectIntersectsRect([view convertRect:view.bounds toView:ancestor], ancestor.bounds)) return NO;
        if (ancestor == window) return CGRectIntersectsRect([view convertRect:view.bounds toView:window], window.bounds);
    }
    return NO;
}
static NSString *PCCaptureChildren(UIView *view) {
    NSMutableArray<NSString *> *classes = [NSMutableArray new];
    NSArray<UIView *> *children = view.subviews;
    for (NSUInteger index = 0; index < MIN(children.count, (NSUInteger)10); index++)
        [classes addObject:PCCaptureClass(children[index])];
    if (children.count > 10) [classes addObject:@"limit"];
    return [classes componentsJoinedByString:@","];
}
static void PCCaptureAppend(PCCaptureSnapshot *snapshot, NSString *line, BOOL primary) {
    NSMutableArray<NSString *> *lines = primary ? snapshot.primary : snapshot.secondary;
    if (lines.count < PCCaptureMaximumLines) [lines addObject:line];
    else snapshot.truncated = YES;
}
static NSString *PCCaptureViewState(UIView *view) {
    CALayer *layer = view.layer;
    NSMutableArray<NSString *> *layerClasses = [NSMutableArray new];
    NSArray<CALayer *> *sublayers = layer.sublayers;
    // The view's layer plus at most nine child layers: ten metadata reads.
    for (NSUInteger index = 0; index < MIN(sublayers.count, (NSUInteger)9); index++)
        [layerClasses addObject:PCCaptureClass(sublayers[index])];
    if (sublayers.count > 9) [layerClasses addObject:@"limit"];
    return [NSString stringWithFormat:@"class=%@ hidden=%d alpha=%@ bounds=%@ window=%@ visible=%d children=[%@] layer=%@ sublayers=[%@]",
        PCCaptureClass(view), view.hidden, PCCaptureNumber(view.alpha), PCCaptureBounds(view.bounds),
        PCCaptureClass(view.window), PCCaptureVisible(view), PCCaptureChildren(view), PCCaptureClass(layer), [layerClasses componentsJoinedByString:@","]];
}
// Read only object ivars. Unsupported Swift storage is reported as unreadable
// rather than guessing its memory layout or invoking a getter/KVC.
static id PCCaptureObjectIvar(id object, const char *name, BOOL *exists, BOOL *readable) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    *exists = ivar != NULL;
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    *readable = type != NULL && type[0] == '@';
    return *readable ? object_getIvar(object, ivar) : nil;
}
static BOOL PCCaptureIvarFits(id object, Ivar ivar, NSUInteger size) {
    if (ivar == NULL) return NO;
    ptrdiff_t offset = ivar_getOffset(ivar);
    NSUInteger instanceSize = class_getInstanceSize(object_getClass(object));
    return offset >= 0 && (NSUInteger)offset <= instanceSize && size <= instanceSize - (NSUInteger)offset;
}
static BOOL PCCaptureMissingEncoding(const char *type) {
    return type == NULL || type[0] == '\0';
}
static ptrdiff_t PCCaptureLogicalOffset(id object, Ivar ivar);
static NSString *PCCaptureIvarMetadata(id object, Ivar ivar) {
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    Class kind = object_getClass(object), superclass = kind != Nil ? class_getSuperclass(kind) : Nil;
    ptrdiff_t logicalOffset = PCCaptureLogicalOffset(object, ivar);
    ptrdiff_t delta = logicalOffset >= 0 && ivar != NULL ? ivar_getOffset(ivar) - logicalOffset : 0;
    return [NSString stringWithFormat:@"offset=%td logicalOffset=%td delta=%td classSize=%lu superSize=%lu typeNull=%d typeEmpty=%d",
        ivar != NULL ? ivar_getOffset(ivar) : (ptrdiff_t)-1,
        logicalOffset, delta,
        (unsigned long)(kind != Nil ? class_getInstanceSize(kind) : 0),
        (unsigned long)(superclass != Nil ? class_getInstanceSize(superclass) : 0),
        type == NULL, type != NULL && type[0] == '\0'];
}
typedef struct {
    const char *name;
    ptrdiff_t logicalOffset;
    NSUInteger size;
} PCCaptureLayoutField;
static const PCCaptureLayoutField PCCaptureOldLayout[] = {
    {"inLiveRoom", 96, 1}, {"joinErrorCode", 864, 8}, {"showVideo", 872, 1},
    {"livePauseState", 904, 8}, {"joiningRoom", 1184, 1}, {"joiningRoomErr", 1185, 1}
};
static const PCCaptureLayoutField PCCaptureContainerLayout[] = {
    {"canvasBlurView", 32, 8}, {"zoomScrollView", 96, 8}, {"containerView", 104, 8},
    {"waitView", 112, 8}, {"videoView", 120, 8}, {"pauseView", 128, 8}, {"noVideoView", 136, 8}
};
static const PCCaptureLayoutField PCCaptureNewLayout[] = {
    {"model", 48, 8}, {"hasJoined", 64, 1}, {"hasPulling", 65, 1}, {"fypHasHostFirstVideoFrame", 66, 1},
    {"dely_check", 208, 1}, {"recCheckTimer", 264, 8}, {"recCheckDelayWorkItem", 272, 8}
};
static ptrdiff_t PCCaptureLogicalOffset(id object, Ivar ivar) {
    if (ivar == NULL) return -1;
    const char *name = ivar_getName(ivar);
    if (name == NULL) return -1;
    const PCCaptureLayoutField *profile = NULL;
    NSUInteger count = 0;
    if (PCCaptureNamed(object, @"TRLiveRoomViewController")) {
        profile = PCCaptureOldLayout; count = sizeof(PCCaptureOldLayout) / sizeof(PCCaptureOldLayout[0]);
    } else if (PCCaptureNamed(object, @"TRLiveCanvasVideoContainerView")) {
        profile = PCCaptureContainerLayout; count = sizeof(PCCaptureContainerLayout) / sizeof(PCCaptureContainerLayout[0]);
    } else if (PCCaptureNamed(object, @"TRVideoLiveRoomController")) {
        profile = PCCaptureNewLayout; count = sizeof(PCCaptureNewLayout) / sizeof(PCCaptureNewLayout[0]);
    } else if (PCCaptureNamed(object, @"TRVideoLiveModel") && strcmp(name, "is_forbidden") == 0) return 216;
    for (NSUInteger index = 0; index < count; index++)
        if (strcmp(name, profile[index].name) == 0) return profile[index].logicalOffset;
    return -1;
}
static BOOL PCCaptureRelativeLayout(id object, Ivar requested, ptrdiff_t logicalOffset, NSUInteger size,
                                    const PCCaptureLayoutField *profile, NSUInteger profileCount, Class expectedSuperclass) {
    Class kind = object_getClass(object);
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList(kind, &count);
    if (ivars == NULL || count > 512) { free(ivars); return NO; }
    Class superclass = class_getSuperclass(kind);
    NSUInteger superSize = superclass != Nil ? class_getInstanceSize(superclass) : 0;
    BOOL valid = YES, requestedMatched = NO, haveShift = NO;
    ptrdiff_t shift = 0;
    // Catalyst may rebase a Swift subclass after its UIKit superclass grows.
    // Accept only a single aligned shift shared by every verified own ivar.
    // Metadata is inspected first; no object bytes are read by this validator.
    for (NSUInteger index = 0; index < profileCount && valid; index++) {
        const PCCaptureLayoutField *field = &profile[index];
        Ivar actual = NULL;
        for (unsigned int ivarIndex = 0; ivarIndex < count; ivarIndex++) {
            const char *name = ivar_getName(ivars[ivarIndex]);
            if (name != NULL && strcmp(name, field->name) == 0) { actual = ivars[ivarIndex]; break; }
        }
        if (actual == NULL || !PCCaptureIvarFits(object, actual, field->size)) { valid = NO; break; }
        ptrdiff_t actualOffset = ivar_getOffset(actual);
        if ((NSUInteger)actualOffset < superSize || actualOffset < field->logicalOffset) { valid = NO; break; }
        ptrdiff_t candidateShift = actualOffset - field->logicalOffset;
        if (candidateShift % (ptrdiff_t)sizeof(uintptr_t) != 0 || (haveShift && candidateShift != shift)) { valid = NO; break; }
        shift = candidateShift; haveShift = YES;
        NSUInteger nextOffset = class_getInstanceSize(kind);
        for (unsigned int ivarIndex = 0; ivarIndex < count; ivarIndex++) {
            if (ivars[ivarIndex] == actual) continue;
            ptrdiff_t otherOffset = ivar_getOffset(ivars[ivarIndex]);
            if (otherOffset == actualOffset) { valid = NO; break; }
            if (otherOffset > actualOffset && (NSUInteger)otherOffset < nextOffset) nextOffset = (NSUInteger)otherOffset;
        }
        if (!valid || field->size > nextOffset - (NSUInteger)actualOffset) { valid = NO; break; }
        if (actual == requested)
            requestedMatched = logicalOffset == field->logicalOffset && size == field->size;
    }
    free(ivars);
    if (valid && shift != 0) {
        // Only UIKit subclasses can use a nonzero Catalyst rebase. Delta-zero
        // fixtures retain the original strict layout checks.
        BOOL hierarchyMatches = NO;
        for (Class ancestor = class_getSuperclass(kind); ancestor != Nil; ancestor = class_getSuperclass(ancestor))
            if (ancestor == expectedSuperclass) { hierarchyMatches = YES; break; }
        valid = hierarchyMatches;
    }
    return valid && requestedMatched;
}

// A separate profile for this API-only event leaves the existing six-anchor
// controller snapshot and its fixtures unchanged.
static const PCCaptureLayoutField PCCapturePolicyControllerLayout[] = {
    {"inLiveRoom", 96, 1}, {"joinErrorCode", 864, 8}, {"showVideo", 872, 1},
    {"livePauseState", 904, 8}, {"liveDetailModel", 944, 8},
    {"joiningRoom", 1184, 1}, {"joiningRoomErr", 1185, 1}
};
static const PCCaptureLayoutField PCCapturePolicyModelLayout[] = {
    {"role", 320, 1}, {"private_info", 344, 8}, {"live_platform", 760, 8},
    {"exclusive_info", 896, 8}, {"screen_recording_state", 904, 8}
};
typedef struct {
    BOOL controllerReadable, modelPresent, modelExact, modelReadable;
    BOOL stateReadable, roleReadable, platformReadable, privatePresent, exclusivePresent;
    int64_t state, role, platform;
    ptrdiff_t controllerDelta;
} PCCapturePolicySummary;

static BOOL PCCapturePolicyScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}
static BOOL PCCapturePolicyKnownImage(const struct mach_header_64 *header) {
    static const uint8_t uuid[16] = {0x41,0x54,0x7d,0x17,0x52,0x0b,0x3b,0x33,0x87,0x72,0xc8,0x21,0xe0,0x60,0x8f,0x6e};
    if (header == NULL || header->magic != MH_MAGIC_64 || header->filetype != MH_EXECUTE ||
        header->cputype != CPU_TYPE_ARM64 || header->ncmds == 0 || header->ncmds > 1024 || header->sizeofcmds > 1024*1024) return NO;
    const uint8_t *commands = (const void *)(header + 1);
    size_t offset = 0;
    BOOL foundUUID = NO, catalyst = NO;
    for (uint32_t index = 0; index < header->ncmds; index++) {
        if (offset > header->sizeofcmds || header->sizeofcmds-offset < sizeof(struct load_command)) return NO;
        const struct load_command *command = (const void *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize % 8 != 0 || command->cmdsize > header->sizeofcmds-offset) return NO;
        if (command->cmd == LC_UUID) {
            if (command->cmdsize < sizeof(struct uuid_command) ||
                memcmp(((const struct uuid_command *)command)->uuid, uuid, sizeof(uuid)) != 0) return NO;
            foundUUID = YES;
        }
        if (command->cmd == LC_BUILD_VERSION) {
            if (command->cmdsize < sizeof(struct build_version_command) ||
                ((const struct build_version_command *)command)->platform != PLATFORM_MACCATALYST) return NO;
            catalyst = YES;
        }
        offset += command->cmdsize;
    }
    return foundUUID && catalyst && offset == header->sizeofcmds;
}
static BOOL PCCapturePolicyExact(id object, const char *canonical, const char *mangled) {
    Class kind = object_getClass(object);
    if (kind == Nil) return NO;
    const char *name = class_getName(kind);
    return strcmp(name, canonical) == 0 || strcmp(name, mangled) == 0;
}
static BOOL PCCapturePolicyEncoding(Ivar ivar, const PCCaptureLayoutField *field) {
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    if (ivar == NULL) return NO;
    if (PCCaptureMissingEncoding(type)) return YES;
    BOOL object = strcmp(field->name, "liveDetailModel") == 0 || strcmp(field->name, "private_info") == 0 ||
        strcmp(field->name, "exclusive_info") == 0;
    BOOL matches = object ? type[0] == '@' : (field->size == 1 ?
        (strcmp(type, "B") == 0 || strcmp(type, "C") == 0 || strcmp(type, "c") == 0) : strcmp(type, "q") == 0);
    NSUInteger size = 0, alignment = 0;
    if (matches) NSGetSizeAndAlignment(type, &size, &alignment);
    return matches && size == field->size;
}
static BOOL PCCapturePolicyLayout(id object, const PCCaptureLayoutField *profile, NSUInteger count,
                                  NSUInteger requestedIndex, Class superclass, BOOL allowRebase) {
    BOOL hierarchyMatches = NO;
    for (Class ancestor = class_getSuperclass(object_getClass(object)); ancestor != Nil; ancestor = class_getSuperclass(ancestor))
        if (ancestor == superclass) { hierarchyMatches = YES; break; }
    if (!hierarchyMatches) return NO;
    for (NSUInteger index = 0; index < count; index++) {
        Ivar ivar = class_getInstanceVariable(object_getClass(object), profile[index].name);
        if (!PCCapturePolicyEncoding(ivar, &profile[index]) ||
            (!allowRebase && ivar_getOffset(ivar) != profile[index].logicalOffset)) return NO;
    }
    const PCCaptureLayoutField *field = &profile[requestedIndex];
    Ivar requested = class_getInstanceVariable(object_getClass(object), field->name);
    return PCCaptureRelativeLayout(object, requested, field->logicalOffset, field->size, profile, count, superclass);
}
static PCCapturePolicySummary PCCaptureReadNativePolicy(id controller, const struct mach_header_64 *header) {
    PCCapturePolicySummary summary = {.state = -1, .role = -1, .platform = -1};
    if (!PCCapturePolicyScope() || !PCCapturePolicyKnownImage(header) ||
        !PCCapturePolicyExact(controller, "Clapper.TRLiveRoomViewController", "_TtC7Clapper24TRLiveRoomViewController")) return summary;
    if (!PCCapturePolicyLayout(controller, PCCapturePolicyControllerLayout,
        sizeof(PCCapturePolicyControllerLayout)/sizeof(*PCCapturePolicyControllerLayout), 4, UIViewController.class, YES)) return summary;
    Ivar modelIvar = class_getInstanceVariable(object_getClass(controller), "liveDetailModel");
    summary.controllerReadable = YES;
    summary.controllerDelta = ivar_getOffset(modelIvar) - 944;
    uintptr_t pointer = 0;
    const uint8_t *storage = (__bridge const void *)controller;
    memcpy(&pointer, storage + ivar_getOffset(modelIvar), sizeof(pointer));
    summary.modelPresent = pointer != 0;
    if (!summary.modelPresent) return summary;
    // This verified native field is a strong reference. Main-thread callers
    // retain its owning controller; never message or describe the model/children.
    __unsafe_unretained id model = (__bridge id)(void *)pointer;
    summary.modelExact = PCCapturePolicyExact(model, "Clapper.TRLiveDetailModel", "_TtC7Clapper17TRLiveDetailModel");
    if (!summary.modelExact || !PCCapturePolicyLayout(model, PCCapturePolicyModelLayout,
        sizeof(PCCapturePolicyModelLayout)/sizeof(*PCCapturePolicyModelLayout), 4, NSObject.class, NO)) return summary;
    summary.modelReadable = YES;
    storage = (__bridge const void *)model;
    uint8_t role = 0;
    int64_t state = 0, platform = 0;
    uintptr_t privateInfo = 0, exclusiveInfo = 0;
    memcpy(&role, storage + 320, sizeof(role));
    memcpy(&privateInfo, storage + 344, sizeof(privateInfo));
    memcpy(&platform, storage + 760, sizeof(platform));
    memcpy(&exclusiveInfo, storage + 896, sizeof(exclusiveInfo));
    memcpy(&state, storage + 904, sizeof(state));
    summary.roleReadable = role <= 3;
    summary.stateReadable = state >= 0 && state <= 2;
    summary.platformReadable = platform >= 0 && platform <= 3;
    if (summary.roleReadable) summary.role = role;
    if (summary.stateReadable) summary.state = state;
    if (summary.platformReadable) summary.platform = platform;
    summary.privatePresent = privateInfo != 0;
    summary.exclusivePresent = exclusiveInfo != 0;
    return summary;
}

__attribute__((visibility("default")))
void PCCaptureObserveNativeLivePolicy(UIView *wrapper) {
    static NSUInteger emitted;
    if (!NSThread.isMainThread || emitted >= 64 || !PCCapturePolicyScope()) return;
    const struct mach_header_64 *header = (const void *)_dyld_get_image_header(0);
    if (!PCCapturePolicyKnownImage(header)) return;
    UIViewController *controller = PCCaptureOwner(wrapper);
    if (!PCCapturePolicyExact(controller, "Clapper.TRLiveRoomViewController", "_TtC7Clapper24TRLiveRoomViewController")) return;
    PCCapturePolicySummary summary = PCCaptureReadNativePolicy(controller, header);
    emitted++;
    os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API native-policy event=%{public}lu controllerReadable=%{public}d controllerDelta=%{public}td modelPresent=%{public}d modelExact=%{public}d modelReadable=%{public}d stateReadable=%{public}d state=%{public}lld roleReadable=%{public}d role=%{public}lld platformReadable=%{public}d platformRaw=%{public}lld platformKnown=%{public}d platformOther=%{public}d privatePresent=%{public}d exclusivePresent=%{public}d",
        (unsigned long)emitted, summary.controllerReadable, summary.controllerDelta, summary.modelPresent, summary.modelExact,
        summary.modelReadable, summary.stateReadable, (long long)summary.state, summary.roleReadable, (long long)summary.role,
        summary.platformReadable, (long long)summary.platform, summary.platformReadable && summary.platform <= 1,
        summary.platformReadable && summary.platform >= 2, summary.privatePresent, summary.exclusivePresent);
}

static BOOL PCCaptureVerifiedLayout(id object, Ivar ivar, NSString *className, ptrdiff_t offset, NSUInteger size) {
    // Observed in Clapper 14.6.1 (23404426): these Swift ivars have empty
    // Objective-C type encodings. This local opt-in diagnostic fallback is
    // limited to the verified class, field offset, version and instance size.
    NSString *actual = PCCaptureClass(object);
    NSString *swiftName = [@"Clapper." stringByAppendingString:className];
    NSString *mangledName = [NSString stringWithFormat:@"_TtC7Clapper%lu%@", (unsigned long)className.length, className];
    BOOL exactClass = [actual isEqualToString:swiftName] || [actual isEqualToString:mangledName];
    BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        exactClass && ivar != NULL;
    if (!scoped) return NO;
    if ([className isEqualToString:@"TRLiveRoomViewController"])
        return PCCaptureRelativeLayout(object, ivar, offset, size, PCCaptureOldLayout,
            sizeof(PCCaptureOldLayout) / sizeof(PCCaptureOldLayout[0]), UIViewController.class);
    if ([className isEqualToString:@"TRVideoLiveRoomController"])
        return PCCaptureRelativeLayout(object, ivar, offset, size, PCCaptureNewLayout,
            sizeof(PCCaptureNewLayout) / sizeof(PCCaptureNewLayout[0]), UIViewController.class);
    if ([className isEqualToString:@"TRLiveCanvasVideoContainerView"])
        return PCCaptureRelativeLayout(object, ivar, offset, size, PCCaptureContainerLayout,
            sizeof(PCCaptureContainerLayout) / sizeof(PCCaptureContainerLayout[0]), UICollectionViewCell.class);
    return ivar_getOffset(ivar) == offset && PCCaptureIvarFits(object, ivar, size);
}
static BOOL PCCaptureVerifiedScalar(id object, Ivar ivar, NSString *name, BOOL boolean) {
    if (!boolean) {
        if ([name isEqualToString:@"is_forbidden"] && PCCaptureVerifiedLayout(object, ivar, @"TRVideoLiveModel", 216, 8)) return YES;
        NSDictionary<NSString *, NSNumber *> *oldOffsets = @{@"joinErrorCode": @864, @"livePauseState": @904};
        NSNumber *oldOffset = oldOffsets[name];
        return oldOffset != nil && PCCaptureVerifiedLayout(object, ivar, @"TRLiveRoomViewController", oldOffset.longLongValue, 8);
    }
    NSDictionary<NSString *, NSNumber *> *offsets = @{@"hasJoined": @64, @"hasPulling": @65,
        @"fypHasHostFirstVideoFrame": @66, @"dely_check": @208};
    NSNumber *offset = offsets[name];
    if (offset != nil && PCCaptureVerifiedLayout(object, ivar, @"TRVideoLiveRoomController", offset.longLongValue, 1)) return YES;
    NSDictionary<NSString *, NSNumber *> *oldOffsets = @{@"showVideo": @872, @"inLiveRoom": @96,
        @"joiningRoom": @1184, @"joiningRoomErr": @1185};
    NSNumber *oldOffset = oldOffsets[name];
    return oldOffset != nil && PCCaptureVerifiedLayout(object, ivar, @"TRLiveRoomViewController", oldOffset.longLongValue, 1);
}
static NSString *PCCaptureScalarIvar(id object, NSString *name, BOOL boolean) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name.UTF8String);
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    NSUInteger size = 0, alignment = 0;
    BOOL readable = type != NULL && strcmp(type, boolean ? @encode(bool) : @encode(long long)) == 0;
    if (readable) NSGetSizeAndAlignment(type, &size, &alignment);
    readable = readable && size == (boolean ? 1 : sizeof(long long)) && PCCaptureIvarFits(object, ivar, size);
    BOOL verifiedLayout = !readable && PCCaptureMissingEncoding(type) && PCCaptureVerifiedScalar(object, ivar, name, boolean);
    readable = readable || verifiedLayout;
    ptrdiff_t offset = ivar != NULL ? ivar_getOffset(ivar) : -1;
    long long value = 0;
    if (readable) {
        const unsigned char *storage = (__bridge const void *)object;
        if (boolean) { uint8_t flag = 0; memcpy(&flag, storage + offset, 1); value = flag != 0 ? 1 : 0; }
        else memcpy(&value, storage + offset, sizeof(value));
    }
    return [NSString stringWithFormat:@"%@.ivar=%d %@.offset=%td %@.readable=%d %@.verifiedLayout=%d %@ %@.value=%lld", name, ivar != NULL,
        name, offset, name, readable, name, verifiedLayout, PCCaptureIvarMetadata(object, ivar), name, value];
}
static NSString *PCCapturePointerPresence(id object, NSString *name, ptrdiff_t verifiedOffset) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name.UTF8String);
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    BOOL readable = type != NULL && type[0] == '@' && PCCaptureIvarFits(object, ivar, sizeof(uintptr_t));
    BOOL verifiedLayout = !readable && PCCaptureMissingEncoding(type) &&
        PCCaptureVerifiedLayout(object, ivar, @"TRVideoLiveRoomController", verifiedOffset, sizeof(uintptr_t));
    readable = readable || verifiedLayout;
    uintptr_t pointer = 0;
    if (readable) {
        const unsigned char *storage = (__bridge const void *)object;
        memcpy(&pointer, storage + ivar_getOffset(ivar), sizeof(pointer));
    }
    return [NSString stringWithFormat:@"%@.ivar=%d %@.readable=%d %@.verifiedLayout=%d %@ %@.present=%d",
        name, ivar != NULL, name, readable, name, verifiedLayout, PCCaptureIvarMetadata(object, ivar), name, pointer != 0];
}
static void PCCaptureLiveModel(PCCaptureSnapshot *snapshot, UIViewController *controller, NSString *path) {
    BOOL exists = NO, readable = NO;
    id model = PCCaptureObjectIvar(controller, "model", &exists, &readable);
    Ivar ivar = class_getInstanceVariable(object_getClass(controller), "model");
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    BOOL verifiedLayout = !readable && PCCaptureMissingEncoding(type) &&
        PCCaptureVerifiedLayout(controller, ivar, @"TRVideoLiveRoomController", 48, sizeof(uintptr_t));
    if (verifiedLayout) {
        uintptr_t pointer = 0;
        const unsigned char *storage = (__bridge const void *)controller;
        memcpy(&pointer, storage + ivar_getOffset(ivar), sizeof(pointer));
        model = (__bridge id)(void *)pointer;
        readable = YES;
    }
    BOOL exact = readable && PCCaptureNamed(model, @"TRVideoLiveModel");
    PCCaptureAppend(snapshot, [NSString stringWithFormat:@"%@ model.ivar=%d model.readable=%d model.verifiedLayout=%d model.exact=%d %@ %@",
        path, exists, readable, verifiedLayout, exact, PCCaptureIvarMetadata(controller, ivar), exact ? PCCaptureScalarIvar(model, @"is_forbidden", NO) : @""], YES);
}
static void PCCaptureController(PCCaptureSnapshot *snapshot, UIViewController *controller, NSString *path) {
    BOOL oldLive = PCCaptureNamed(controller, @"TRLiveRoomViewController");
    if ((!oldLive && !PCCaptureNamed(controller, @"TRVideoLiveRoomController")) || [snapshot.controllers containsObject:controller]) return;
    [snapshot.controllers addObject:controller];
    NSMutableArray<NSString *> *flags = [NSMutableArray new];
    if (oldLive) {
        for (NSString *name in @[@"showVideo", @"inLiveRoom", @"joiningRoom", @"joiningRoomErr"])
            [flags addObject:PCCaptureScalarIvar(controller, name, YES)];
        for (NSString *name in @[@"joinErrorCode", @"livePauseState"])
            [flags addObject:PCCaptureScalarIvar(controller, name, NO)];
        PCCaptureAppend(snapshot, [NSString stringWithFormat:@"%@ controller=%@ %@", path,
            PCCaptureClass(controller), [flags componentsJoinedByString:@" "]], YES);
        return;
    }
    [flags addObject:PCCapturePointerPresence(controller, @"recCheckTimer", 264)];
    [flags addObject:PCCapturePointerPresence(controller, @"recCheckDelayWorkItem", 272)];
    for (NSString *name in @[@"portraitBlurOverlay", @"canvasBGImageView"]) {
        BOOL exists = NO, readable = NO;
        id value = PCCaptureObjectIvar(controller, name.UTF8String, &exists, &readable);
        [flags addObject:[NSString stringWithFormat:@"%@.ivar=%d %@.readable=%d %@.present=%d", name, exists, name, readable, name, value != nil]];
        if (exists && readable && [value isKindOfClass:UIView.class])
            PCCaptureAppend(snapshot, [NSString stringWithFormat:@"%@ controllerIvar=%@ %@", path, name, PCCaptureViewState(value)], YES);
    }
    for (NSString *name in @[@"hasJoined", @"hasPulling", @"fypHasHostFirstVideoFrame", @"dely_check"])
        [flags addObject:PCCaptureScalarIvar(controller, name, YES)];
    PCCaptureAppend(snapshot, [NSString stringWithFormat:@"%@ controller=%@ %@", path,
        PCCaptureClass(controller), [flags componentsJoinedByString:@" "]], YES);
    PCCaptureLiveModel(snapshot, controller, path);
}
static BOOL PCCaptureRenderer(NSString *name) {
    for (NSString *part in @[@"RTC", @"Video", @"Render", @"Canvas", @"BGImage", @"DisplayLayer"])
        if ([name rangeOfString:part options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}
static void PCCaptureVideoContainer(PCCaptureSnapshot *snapshot, UIView *container, NSString *path) {
    if (!PCCaptureNamed(container, @"TRLiveCanvasVideoContainerView")) return;
    NSDictionary<NSString *, NSNumber *> *offsets = @{@"videoView": @120, @"containerView": @104,
        @"waitView": @112, @"pauseView": @128, @"noVideoView": @136, @"canvasBlurView": @32, @"zoomScrollView": @96};
    for (NSString *name in @[@"videoView", @"containerView", @"waitView", @"pauseView", @"noVideoView", @"canvasBlurView", @"zoomScrollView"]) {
        Ivar ivar = class_getInstanceVariable(object_getClass(container), name.UTF8String);
        BOOL readable = PCCaptureVerifiedLayout(container, ivar, @"TRLiveCanvasVideoContainerView",
            offsets[name].longLongValue, sizeof(uintptr_t));
        uintptr_t pointer = 0;
        if (readable) {
            const unsigned char *storage = (__bridge const void *)container;
            memcpy(&pointer, storage + ivar_getOffset(ivar), sizeof(pointer));
        }
        id value = pointer != 0 ? (__bridge id)(void *)pointer : nil;
        BOOL isView = value != nil && [value isKindOfClass:UIView.class];
        PCCaptureAppend(snapshot, [NSString stringWithFormat:@"%@ containerIvar=%@ ivar=%d readable=%d present=%d view=%d %@ %@",
            path, name, ivar != NULL, readable, pointer != 0, isView, PCCaptureIvarMetadata(container, ivar), isView ? PCCaptureViewState(value) : @""], YES);
    }
}
static void PCCaptureWalk(PCCaptureSnapshot *snapshot, UIView *view, NSString *path, NSUInteger depth) {
    if (snapshot.scanned >= PCCaptureMaximumViews || depth > PCCaptureMaximumDepth) { snapshot.truncated = YES; return; }
    snapshot.scanned++;
    UIViewController *owner = PCCaptureOwner(view);
    PCCaptureController(snapshot, owner, path);
    BOOL wrapper = PCCaptureNamed(view, @"HeeeNoScreenShotView");
    BOOL videoContainer = PCCaptureNamed(view, @"TRLiveCanvasVideoContainerView");
    BOOL exactTarget = wrapper || videoContainer || PCCaptureNamed(view, @"TRDisableCapturedView") || PCCaptureNamed(view, @"TRLiveCanvasBlurView");
    BOOL effect = [view isKindOfClass:UIVisualEffectView.class];
    if (exactTarget || effect || PCCaptureRenderer(PCCaptureClass(view))) {
        NSString *line = [NSString stringWithFormat:@"%@ owner=%@ root=%@ %@", path,
            PCCaptureClass(owner), PCCaptureClass(view.window.rootViewController), PCCaptureViewState(view)];
        if (wrapper || PCCaptureNamed(view, @"TRDisableCapturedView")) {
            BOOL exists = NO, readable = NO;
            id field = PCCaptureObjectIvar(view, "textField", &exists, &readable);
            BOOL exactField = object_getClass(field) == UITextField.class;
            BOOL secure = exactField && [(UITextField *)field isSecureTextEntry];
            BOOL empty = exactField && ![(UITextField *)field hasText];
            BOOL delegateExact = exactField && [(UITextField *)field delegate] == (id)view;
            line = [line stringByAppendingFormat:@" field.ivar=%d field.readable=%d field.exact=%d field.secure=%d field.empty=%d field.delegateExact=%d",
                exists, readable, exactField, secure, empty, delegateExact];
        }
        PCCaptureAppend(snapshot, line, exactTarget);
    }
    if (videoContainer) PCCaptureVideoContainer(snapshot, view, path);
    NSArray<UIView *> *children = view.subviews;
    if (depth == PCCaptureMaximumDepth) { if (children.count != 0) snapshot.truncated = YES; return; }
    for (NSUInteger index = 0; index < children.count; index++) {
        if (snapshot.scanned >= PCCaptureMaximumViews) { snapshot.truncated = YES; break; }
        PCCaptureWalk(snapshot, children[index], [path stringByAppendingFormat:@".%lu", (unsigned long)index], depth + 1);
    }
}
static NSString *PCCaptureSetterImage(void) {
    Method method = class_getInstanceMethod(UITextField.class, @selector(setSecureTextEntry:));
    Dl_info info = {0};
    if (method == NULL || dladdr((const void *)method_getImplementation(method), &info) == 0 || info.dli_fname == NULL) return @"unknown";
    return [[NSString stringWithUTF8String:info.dli_fname] lastPathComponent] ?: @"unknown";
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSString *PCCaptureScreenState(void) {
    return [NSString stringWithFormat:@"screens=%lu captured=%d", (unsigned long)UIScreen.screens.count, UIScreen.mainScreen.isCaptured];
}
#pragma clang diagnostic pop

static void PCCaptureDiagnosticScan(void) {
    if (!NSThread.isMainThread) return;
    @autoreleasepool {
        PCCaptureSnapshot *snapshot = [PCCaptureSnapshot new];
        NSUInteger windows = 0;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState == UISceneActivationStateBackground ||
                scene.activationState == UISceneActivationStateUnattached) continue;
            // Foreground-inactive windows remain useful while diagnostic tools
            // have focus. Observe their state without activating the app.
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.hidden || window.alpha <= 0.01) continue;
                if (windows >= 16 || snapshot.scanned >= PCCaptureMaximumViews) { snapshot.truncated = YES; break; }
                NSString *path = [NSString stringWithFormat:@"window%02lu", (unsigned long)windows++];
                PCCaptureAppend(snapshot, [NSString stringWithFormat:@"%@ root=%@ role=%@ sceneState=%ld key=%d %@",
                    path, PCCaptureClass(window.rootViewController), scene.session.role ?: @"nil", (long)scene.activationState,
                    window.isKeyWindow, PCCaptureViewState(window)], YES);
                PCCaptureController(snapshot, window.rootViewController, path);
                PCCaptureWalk(snapshot, window, path, 0);
            }
        }
        NSMutableArray<NSString *> *lines = [snapshot.primary mutableCopy];
        NSUInteger available = PCCaptureMaximumLines - lines.count;
        if (snapshot.secondary.count > available) snapshot.truncated = YES;
        [lines addObjectsFromArray:[snapshot.secondary subarrayWithRange:NSMakeRange(0, MIN(available, snapshot.secondary.count))]];
        [lines sortUsingSelector:@selector(compare:)];
        NSString *state = [NSString stringWithFormat:@"bundle=%@ setterImage=%@ %@ windows=%lu truncated=%d",
            NSBundle.mainBundle.bundleURL.lastPathComponent, PCCaptureSetterImage(), PCCaptureScreenState(),
            (unsigned long)windows, snapshot.truncated];
        NSString *signature = [state stringByAppendingFormat:@"\n%@", [lines componentsJoinedByString:@"\n"]];
        if ([PCCapturePreviousSignature isEqualToString:signature]) return;
        PCCapturePreviousSignature = signature;
        os_log(OS_LOG_DEFAULT, "[PlayCover] Capture snapshot %{public}@ scanned=%{public}lu lines=%{public}lu", state,
            (unsigned long)snapshot.scanned, (unsigned long)lines.count);
        for (NSString *line in lines) os_log(OS_LOG_DEFAULT, "[PlayCover] Capture view %{public}@", line);
    }
}

@interface PCClapperCaptureDiagnostics : NSObject @end
@implementation PCClapperCaptureDiagnostics
+ (void)load {
    @autoreleasepool {
        id enabled = [NSBundle.mainBundle objectForInfoDictionaryKey:@"PlayCoverCaptureDiagnostics"];
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] ||
            ![enabled isKindOfClass:NSNumber.class] || ![enabled boolValue]) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            PCCaptureDiagnosticTimer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(__unused NSTimer *timer) {
                PCCaptureDiagnosticScan();
            }];
            [NSRunLoop.mainRunLoop addTimer:PCCaptureDiagnosticTimer forMode:NSRunLoopCommonModes];
            PCCaptureDiagnosticScan();
        });
    }
}
@end
