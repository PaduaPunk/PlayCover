// SPDX-License-Identifier: GPL-3.0-or-later
// Experimental, opt-in compatibility for two standard macOS files incorrectly
// included in one verified iOS jailbreak path loop. Preserve every native query
// outside that exact callsite, executable, platform and pair of literal paths.
#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>
#import <dlfcn.h>
#import <stdatomic.h>
#import <stdint.h>
#import <string.h>

typedef struct {
    BOOL resolved;
    const void *base;
    const char *imageName;
    uintptr_t address;
} PCMacEnvironmentCaller;

static IMP PCMacEnvironmentOriginal;
static atomic_bool PCMacEnvironmentInstalled;
static atomic_uint_fast64_t PCMacEnvironmentCorrectionCounts[2];
static const struct mach_header_64 *PCMacEnvironmentMainHeader;

static BOOL PCMacEnvironmentScope(void) {
#if !TARGET_OS_MACCATALYST
    return NO;
#else
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverMacEnvironmentCompatibility"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
#endif
}

static BOOL PCMacEnvironmentMainImage(const struct mach_header_64 *header) {
    static const uint8_t expectedUUID[16] = {
        0x41, 0x54, 0x7d, 0x17, 0x52, 0x0b, 0x3b, 0x33,
        0x87, 0x72, 0xc8, 0x21, 0xe0, 0x60, 0x8f, 0x6e
    };
    if (header == NULL || header->magic != MH_MAGIC_64 || header->filetype != MH_EXECUTE ||
        header->cputype != CPU_TYPE_ARM64 || header->ncmds == 0 || header->ncmds > 1024 ||
        header->sizeofcmds > 1024 * 1024) return NO;
    const uint8_t *commands = (const uint8_t *)(header + 1);
    size_t offset = 0;
    BOOL uuidMatches = NO, catalyst = NO;
    for (uint32_t index = 0; index < header->ncmds; index++) {
        if (offset > header->sizeofcmds || header->sizeofcmds - offset < sizeof(struct load_command)) return NO;
        const struct load_command *command = (const struct load_command *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize % 8 != 0 ||
            command->cmdsize > header->sizeofcmds - offset) return NO;
        if (command->cmd == LC_UUID) {
            if (command->cmdsize < sizeof(struct uuid_command)) return NO;
            const struct uuid_command *uuid = (const struct uuid_command *)command;
            if (memcmp(uuid->uuid, expectedUUID, sizeof(expectedUUID)) != 0) return NO;
            uuidMatches = YES;
        }
        if (command->cmd == LC_BUILD_VERSION) {
            if (command->cmdsize < sizeof(struct build_version_command)) return NO;
            const struct build_version_command *version = (const struct build_version_command *)command;
            if (version->platform != PLATFORM_MACCATALYST) return NO;
            catalyst = YES;
        }
        offset += command->cmdsize;
    }
    return uuidMatches && catalyst && offset == header->sizeofcmds;
}

static PCMacEnvironmentCaller PCMacEnvironmentResolveCaller(uintptr_t address) {
    Dl_info info = {0};
    BOOL resolved = dladdr((const void *)address, &info) != 0;
    return (PCMacEnvironmentCaller){resolved, info.dli_fbase, info.dli_fname, address};
}

static BOOL PCMacEnvironmentExactCaller(PCMacEnvironmentCaller caller) {
    if (!caller.resolved || caller.base != PCMacEnvironmentMainHeader || caller.imageName == NULL ||
        caller.address < (uintptr_t)caller.base || caller.address - (uintptr_t)caller.base != 0x1ae6c4) return NO;
    const char *separator = strrchr(caller.imageName, '/');
    const char *name = separator != NULL ? separator + 1 : caller.imageName;
    return strcmp(name, "Clapper") == 0;
}

static BOOL PCMacEnvironmentString(id value) {
    Class cls = object_getClass(value);
    for (NSUInteger depth = 0; cls != Nil && depth < 32; depth++, cls = class_getSuperclass(cls))
        if (cls == NSString.class) return YES;
    return NO;
}

static BOOL PCMacEnvironmentForward(id receiver, SEL selector, id path, uintptr_t address,
                                     PCMacEnvironmentCaller (*resolver)(uintptr_t)) {
    // The original always runs exactly once, with every argument intact. No
    // path object is inspected unless the native result and caller both match.
    BOOL native = ((BOOL (*)(id, SEL, id))PCMacEnvironmentOriginal)(receiver, selector, path);
    if (!native || !atomic_load_explicit(&PCMacEnvironmentInstalled, memory_order_acquire) || resolver == NULL ||
        !PCMacEnvironmentExactCaller(resolver(address)) || !PCMacEnvironmentString(path)) return native;
    NSUInteger kind;
    if ([path isEqualToString:@"/bin/bash"]) kind = 0;
    else if ([path isEqualToString:@"/usr/sbin/sshd"]) kind = 1;
    else return native;
    uint_fast64_t count = atomic_fetch_add_explicit(&PCMacEnvironmentCorrectionCounts[kind], 1, memory_order_relaxed) + 1;
    // Fixed enums only: 1=standard shell, 2=standard SSH executable. Never emit
    // a path, object description, address, report payload or file contents.
    os_log(OS_LOG_DEFAULT, "[PlayCover] Mac environment compatibility kind=%{public}lu count=%{public}llu",
        (unsigned long)kind + 1, (unsigned long long)count);
    return NO;
}

__attribute__((noinline))
static BOOL PCMacEnvironmentFileExists(id receiver, SEL selector, id path) {
    uintptr_t caller = (uintptr_t)__builtin_extract_return_addr(__builtin_return_address(0));
    return PCMacEnvironmentForward(receiver, selector, path, caller, PCMacEnvironmentResolveCaller);
}

static BOOL PCMacEnvironmentSignature(Method method) {
    if (method == NULL || method_getNumberOfArguments(method) != 3) return NO;
    char type[32] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "B") != 0) return NO;
    const char *arguments[] = {"@", ":", "@"};
    for (unsigned int index = 0; index < 3; index++) {
        method_getArgumentType(method, index, type, sizeof(type));
        if (strcmp(type, arguments[index]) != 0) return NO;
    }
    return YES;
}

static void PCMacEnvironmentInstallTarget(Class target, const struct mach_header_64 *header, BOOL catalyst) {
    if (atomic_load_explicit(&PCMacEnvironmentInstalled, memory_order_acquire) || !PCMacEnvironmentScope() ||
        !catalyst || !PCMacEnvironmentMainImage(header) || target == Nil) return;
    SEL selector = sel_registerName("fileExistsAtPath:");
    Method method = class_getInstanceMethod(target, selector);
    if (!PCMacEnvironmentSignature(method)) return;
    IMP original = method_getImplementation(method);
    if (original == NULL || original == (IMP)PCMacEnvironmentFileExists) return;
    PCMacEnvironmentOriginal = original;
    PCMacEnvironmentMainHeader = header;
    // Add a class-local override if the method is inherited. Never mutate a
    // superclass implementation or recapture a later outer compatibility hook.
    class_replaceMethod(target, selector, (IMP)PCMacEnvironmentFileExists, method_getTypeEncoding(method));
    BOOL installed = class_getMethodImplementation(target, selector) == (IMP)PCMacEnvironmentFileExists;
    atomic_store_explicit(&PCMacEnvironmentInstalled, installed, memory_order_release);
    if (installed) os_log(OS_LOG_DEFAULT, "[PlayCover] Mac environment compatibility installed");
}

@interface PCMacEnvironmentBootstrap : NSObject @end
@implementation PCMacEnvironmentBootstrap
+ (void)load {
#if !defined(PC_MAC_ENVIRONMENT_TEST)
    @autoreleasepool {
        if (!PCMacEnvironmentScope()) return;
        BOOL catalyst = NSProcessInfo.processInfo.isMacCatalystApp;
        const struct mach_header *header = _dyld_get_image_header(0);
        PCMacEnvironmentInstallTarget(NSFileManager.class, (const struct mach_header_64 *)header, catalyst);
    }
#endif
}
@end
