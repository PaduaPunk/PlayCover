// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in, passive inspection of the API token -> public IRTCParams boundary.
// Never modify, persist or log credentials, identifiers, payloads or signatures.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>
#import <stdatomic.h>
#import <stdint.h>
#import <string.h>
#import "ClapperAuthTicketInspector.h"

static IMP PCAuthEnterOriginal, PCAuthRoleOriginal, PCAuthRoleKeyOriginal;
static atomic_uint PCAuthEntries, PCAuthRoleChanges;
static NSMutableArray *PCAuthObservers;

static BOOL PCAuthSignature(Method method, const char *result, unsigned count, const char **arguments) {
    if (method == NULL || method_getNumberOfArguments(method) != count + 2) return NO;
    char type[128] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, result) != 0) return NO;
    for (unsigned index = 0; index < count + 2; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        if (strcmp(type, index == 0 ? "@" : index == 1 ? ":" : arguments[index - 2]) != 0) return NO;
    }
    return YES;
}

static Method PCAuthOwnMethod(Class target, SEL selector) {
    unsigned count = 0;
    Method *methods = class_copyMethodList(target, &count);
    Method found = NULL;
    for (unsigned index = 0; index < count; index++)
        if (method_getName(methods[index]) == selector) { found = methods[index]; break; }
    free(methods);
    return found;
}

static BOOL PCAuthKnownImage(const struct mach_header_64 *header) {
    static const uint8_t uuid[16] = {0x41,0x54,0x7d,0x17,0x52,0x0b,0x3b,0x33,0x87,0x72,0xc8,0x21,0xe0,0x60,0x8f,0x6e};
    if (!header || header->magic != MH_MAGIC_64 || header->filetype != MH_EXECUTE ||
        header->cputype != CPU_TYPE_ARM64 || header->ncmds == 0 || header->ncmds > 1024 || header->sizeofcmds > 1048576) return NO;
    const uint8_t *bytes = (const void *)(header + 1);
    size_t offset = 0;
    BOOL matched = NO, catalyst = NO;
    for (uint32_t index = 0; index < header->ncmds; index++) {
        if (offset > header->sizeofcmds || header->sizeofcmds - offset < sizeof(struct load_command)) return NO;
        const struct load_command *cmd = (const void *)(bytes + offset);
        if (cmd->cmdsize < sizeof(*cmd) || cmd->cmdsize % 8 || cmd->cmdsize > header->sizeofcmds - offset) return NO;
        if (cmd->cmd == LC_UUID) {
            if (cmd->cmdsize < sizeof(struct uuid_command) || memcmp(((const struct uuid_command *)cmd)->uuid, uuid, 16)) return NO;
            matched = YES;
        }
        if (cmd->cmd == LC_BUILD_VERSION) {
            if (cmd->cmdsize < sizeof(struct build_version_command) || ((const struct build_version_command *)cmd)->platform != PLATFORM_MACCATALYST) return NO;
            catalyst = YES;
        }
        offset += cmd->cmdsize;
    }
    return matched && catalyst && offset == header->sizeofcmds;
}

static BOOL PCAuthScope(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverLiveAuthDiagnostics"];
    return [bundle.bundleIdentifier isEqual:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue] && NSProcessInfo.processInfo.isMacCatalystApp;
}

static BOOL PCAuthString(id value, NSUInteger limit) {
    Class runtime = object_getClass(value);
    if (!runtime) return NO;
    const char *image = class_getImageName(runtime);
    if (!image || !(strncmp(image,"/System/Library/",16) == 0 || strncmp(image,"/System/iOSSupport/",19) == 0 ||
        strncmp(image,"/usr/lib/swift/",15) == 0) ||
        !(strstr(image,"/Foundation.framework/") || strstr(image,"/CoreFoundation.framework/") ||
          strstr(image,"/libswiftCore.dylib") || strstr(image,"/libswiftFoundation.dylib"))) return NO;
    for (Class cls = object_getClass(value); cls != Nil; cls = class_getSuperclass(cls))
        if (cls == NSString.class) return [(NSString *)value length] <= limit;
    return NO;
}

static NSString *PCAuthRole(NSInteger role) { return role == 20 ? @"anchor" : role == 21 ? @"audience" : @"other"; }
static NSString *PCAuthScene(NSInteger scene) { return scene == 0 ? @"video_call" : scene == 1 ? @"live" : scene == 2 ? @"audio_call" : scene == 3 ? @"voice_chat" : @"other"; }

static NSDictionary *PCAuthManagerSummary(id cloud, id user, id signature, id privateKey, NSInteger role) {
    if (!NSThread.isMainThread) return @{@"managerKnown":@NO};
    Class cloudClass = objc_getClass("IRTCCloud");
    if (!cloudClass || object_getClass(cloud) != cloudClass) return @{@"managerKnown":@NO};
    Method delegateGetter = PCAuthOwnMethod(cloudClass, sel_registerName("delegate"));
    if (!PCAuthSignature(delegateGetter, "@", 0, NULL)) return @{@"managerKnown":@NO};
    id manager = ((id (*)(id,SEL))method_getImplementation(delegateGetter))(cloud, sel_registerName("delegate"));
    Class expected = objc_getClass("_TtC7Clapper14TRTCRtcManager");
    if (!expected || object_getClass(manager) != expected || class_getInstanceSize(expected) != 464) return @{@"managerKnown":@NO};
    const char *names[] = {"tokenInfo", "clientRole", "userRole", "trtcCloud"};
    const ptrdiff_t offsets[] = {216, 12, 185, 32};
    Ivar fields[4] = {0};
    unsigned count = 0;
    Ivar *ivars = class_copyIvarList(expected, &count);
    for (unsigned i = 0; i < count; i++) for (unsigned j = 0; j < 4; j++)
        if (strcmp(ivar_getName(ivars[i]), names[j]) == 0) fields[j] = ivars[i];
    BOOL valid = count == 47;
    for (unsigned j = 0; j < 4; j++) valid &= fields[j] && ivar_getOffset(fields[j]) == offsets[j];
    free(ivars);
    if (!valid) return @{@"managerKnown":@NO};
    const uint8_t *storage = (__bridge const void *)manager;
    __unsafe_unretained id token = nil;
    memcpy(&token, storage + offsets[0], sizeof(token));
    __unsafe_unretained id mainCloud = nil;
    memcpy(&mainCloud, storage + offsets[3], sizeof(mainCloud));
    BOOL primary = mainCloud == cloud;
    uint8_t client = storage[offsets[1]], current = storage[offsets[2]];
    NSMutableDictionary *summary = [@{@"managerKnown":@YES, @"clientRoleKnown":@(client <= 1),
        @"userRoleKnown":@(current <= 1), @"sourceIsMainCloud":@(primary), @"dtoComparisonApplicable":@(primary),
        @"roleMappingKnown":@(primary && client <= 1 && current <= 1),
        @"roleMappingMatches":@(primary && client <= 1 && current <= 1 && role == ((client == 0 || current == 0) ? 20 : 21))} mutableCopy];
    // PK sub-clouds can have a different room ticket while sharing this manager
    // as delegate. Its primary tokenInfo is not their selected DTO.
    if (!primary) return summary;
    Class helper = NSClassFromString(@"PCClapperLiveAuthReflection");
    SEL selector = sel_registerName("summaryForTokenInfo:sdkUserId:userSig:privateMapKey:");
    const char *args[] = {"@", "@", "@", "@"};
    Method method = class_getClassMethod(helper, selector);
    if (token != nil && PCAuthSignature(method, "@", 4, args)) {
        NSDictionary *reflection = ((id (*)(id,SEL,id,id,id,id))method_getImplementation(method))(helper, selector, token, user, signature, privateKey);
        if ([reflection isKindOfClass:NSDictionary.class]) {
            // Project the bridge result again at the logging boundary. A future
            // helper change must not accidentally introduce an identifier.
            NSMutableDictionary *safe = [NSMutableDictionary new];
            NSArray *flags = @[@"modelKnown",@"fieldsWithinLimit",@"uidKnown",@"uidPresent",@"sdkUserIdPresent",@"uidMatchKnown",@"uidMatches",
                @"tokenKnown",@"tokenPresent",@"sdkUserSigPresent",@"userSigMatchKnown",@"userSigMatches",@"privateKeyKnown",@"privateKeyPresent",
                @"sdkPrivateMapPresent",@"privateMapMatchKnown",@"privateMapMatches",@"platformKnown",@"latencyKnown",@"changeBroadcastKnown",
                @"changeBroadcast",@"ttlKnown",@"ttlClamped"];
            for (NSString *key in flags) if ([reflection[key] isKindOfClass:NSNumber.class]) safe[key] = @([reflection[key] boolValue]);
            NSDictionary *limits = @{@"platform":@3,@"latency":@2,@"ttlSeconds":@31536000};
            for (NSString *key in limits) {
                id value = reflection[key];
                if (![value isKindOfClass:NSNumber.class]) continue;
                long long number = [value longLongValue], limit = [limits[key] longLongValue];
                if (number >= ([key isEqual:@"ttlSeconds"] ? -limit : 0) && number <= limit) safe[key] = @(number);
            }
            summary[@"dto"] = safe;
        }
    }
    return summary;
}

static NSDictionary *PCAuthParamsSummary(id cloud, id params, NSInteger scene, NSTimeInterval now) {
    Class target = objc_getClass("IRTCParams");
    if (!target || object_getClass(params) != target) return @{@"paramsKnown":@NO};
    const char *names[] = {"sdkAppId","roomId","role","strRoomId","userId","userSig","privateMapKey","bussInfo","streamId","userDefineRecordId"};
    const char *returns[] = {"I","I","q","@","@","@","@","@","@","@"};
    Method methods[10] = {0};
    for (unsigned i = 0; i < 10; i++) {
        methods[i] = PCAuthOwnMethod(target, sel_registerName(names[i]));
        if (!PCAuthSignature(methods[i], returns[i], 0, NULL)) return @{@"paramsKnown":@NO};
    }
    uint32_t app = ((uint32_t (*)(id,SEL))method_getImplementation(methods[0]))(params, sel_registerName(names[0]));
    uint32_t room = ((uint32_t (*)(id,SEL))method_getImplementation(methods[1]))(params, sel_registerName(names[1]));
    NSInteger role = ((NSInteger (*)(id,SEL))method_getImplementation(methods[2]))(params, sel_registerName(names[2]));
    id values[7] = {nil};
    for (unsigned i = 3; i < 10; i++) {
        values[i-3] = ((id (*)(id,SEL))method_getImplementation(methods[i]))(params, sel_registerName(names[i]));
        if (values[i-3] != nil && !PCAuthString(values[i-3], i == 5 || i == 6 ? 131072 : 4096)) return @{@"paramsKnown":@NO};
    }
    NSString *stringRoom = values[0], *user = values[1], *signature = values[2], *privateKey = values[3];
    return @{@"paramsKnown":@YES, @"sdkAppIdPresent":@(app != 0), @"userPresent":@(user.length != 0),
        @"role":PCAuthRole(role), @"scene":PCAuthScene(scene),
        @"businessInfoPresent":@([values[4] length] != 0), @"streamIdPresent":@([values[5] length] != 0),
        @"recordIdPresent":@([values[6] length] != 0),
        @"userSig":PCAuthTicketSummary(signature,app,user,room,stringRoom,role,scene,now,NO),
        @"privateMap":PCAuthTicketSummary(privateKey,app,user,room,stringRoom,role,scene,now,YES),
        @"source":PCAuthManagerSummary(cloud,user,signature,privateKey,role)};
}

static void PCAuthFlatten(NSDictionary *summary, NSString *prefix, NSUInteger depth, NSMutableDictionary *flat) {
    if (depth > 3 || flat.count >= 160) return;
    for (NSString *key in summary) {
        if (![key isKindOfClass:NSString.class] || key.length > 80 || flat.count >= 160) continue;
        NSString *path = prefix.length ? [prefix stringByAppendingFormat:@".%@",key] : key;
        id value = summary[key];
        if ([value isKindOfClass:NSDictionary.class]) PCAuthFlatten(value,path,depth+1,flat);
        else if ([value isKindOfClass:NSNumber.class] || ([value isKindOfClass:NSString.class] && [value length] <= 64)) flat[path] = value;
    }
}

static void PCAuthEmit(const char *event, unsigned ordinal, NSDictionary *summary) {
    // Unified logging truncates large NSString arguments. Emit small, ordered
    // chunks so every equality/expiry result survives the logging boundary.
    NSMutableDictionary *flat = [NSMutableDictionary new];
    PCAuthFlatten(summary,@"",0,flat);
    NSArray *keys = [flat.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger chunks = (keys.count + 7) / 8;
    for (NSUInteger index = 0; index < chunks; index++) {
        NSMutableDictionary *part = [@{@"chunk":@(index+1),@"chunks":@(chunks)} mutableCopy];
        for (NSUInteger j = index*8; j < MIN(keys.count,(index+1)*8); j++) part[keys[j]] = flat[keys[j]];
        NSData *data = [NSJSONSerialization dataWithJSONObject:part options:NSJSONWritingSortedKeys error:NULL];
        if (!data || data.length > 768) continue;
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        os_log(OS_LOG_DEFAULT, "[PlayCover] Live auth %{public}s ordinal=%{public}u summary=%{public}@", event, ordinal, json);
    }
}

static void PCAuthEnterRoom(id cloud, SEL selector, id params, NSInteger scene) {
    unsigned count = atomic_fetch_add_explicit(&PCAuthEntries, 1, memory_order_relaxed) + 1;
    if (count <= 64) {
        @try { PCAuthEmit("enter", count, PCAuthParamsSummary(cloud, params, scene, NSDate.date.timeIntervalSince1970)); }
        @catch (__unused NSException *exception) { PCAuthEmit("enter", count, @{@"inspectionException":@YES}); }
    }
    ((void (*)(id,SEL,id,NSInteger))PCAuthEnterOriginal)(cloud,selector,params,scene);
}

static void PCAuthSwitchRole(id cloud, SEL selector, NSInteger role) {
    unsigned count = atomic_fetch_add_explicit(&PCAuthRoleChanges, 1, memory_order_relaxed) + 1;
    if (count <= 64) {
        @try { PCAuthEmit("switch_role",count,@{@"role":PCAuthRole(role),@"explicitPrivateMap":@NO}); }
        @catch (__unused NSException *exception) { }
    }
    ((void (*)(id,SEL,NSInteger))PCAuthRoleOriginal)(cloud,selector,role);
}

static void PCAuthSwitchRoleKey(id cloud, SEL selector, NSInteger role, id key) {
    unsigned count = atomic_fetch_add_explicit(&PCAuthRoleChanges, 1, memory_order_relaxed) + 1;
    if (count <= 64) {
        @try { PCAuthEmit("switch_role",count,@{@"role":PCAuthRole(role),@"explicitPrivateMap":@YES,
            @"privateMapPresent":@(PCAuthString(key,131072) && [(NSString *)key length] != 0)}); }
        @catch (__unused NSException *exception) { }
    }
    ((void (*)(id,SEL,NSInteger,id))PCAuthRoleKeyOriginal)(cloud,selector,role,key);
}

static void PCAuthInstall(void) {
    if (!NSThread.isMainThread || !PCAuthScope() || !PCAuthKnownImage((const void *)_dyld_get_image_header(0))) return;
    Class target = objc_getClass("IRTCCloud");
    if (!target) return;
    const char *selectors[] = {"enterRoom:appScene:","switchRole:","switchRole:privateMapKey:"};
    const char *args[3][2] = {{"@","q"},{"q",NULL},{"q","@"}};
    unsigned counts[] = {2,1,2};
    IMP replacements[] = {(IMP)PCAuthEnterRoom,(IMP)PCAuthSwitchRole,(IMP)PCAuthSwitchRoleKey};
    IMP *originals[] = {&PCAuthEnterOriginal,&PCAuthRoleOriginal,&PCAuthRoleKeyOriginal};
    for (unsigned i = 0; i < 3; i++) {
        if (*originals[i]) continue;
        SEL selector = sel_registerName(selectors[i]);
        Method method = PCAuthOwnMethod(target,selector);
        if (!PCAuthSignature(method,"v",counts[i],args[i])) continue;
        IMP original = method_getImplementation(method);
        if (!original || original == replacements[i]) continue;
        *originals[i] = original;
        class_replaceMethod(target,selector,replacements[i],method_getTypeEncoding(method));
        os_log(OS_LOG_DEFAULT,"[PlayCover] Live auth observer hook=%{public}u installed=%{public}d",i,
            class_getMethodImplementation(target,selector) == replacements[i]);
    }
}

@interface PCClapperLiveAuthDiagnostics : NSObject @end
@implementation PCClapperLiveAuthDiagnostics
+ (void)load {
#if !defined(PC_LIVE_AUTH_DIAGNOSTICS_TEST)
    if (!PCAuthScope()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        PCAuthObservers = [NSMutableArray new];
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,UIApplicationDidBecomeActiveNotification])
            [PCAuthObservers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { PCAuthInstall(); }]];
        PCAuthInstall();
    });
#endif
}
@end
