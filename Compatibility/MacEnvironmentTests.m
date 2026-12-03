// SPDX-License-Identifier: GPL-3.0-or-later
// Synthetic executable metadata and file queries; never access real files.
#define PC_MAC_ENVIRONMENT_TEST 1
#import "ClapperMacEnvironment.m"
#import <stdio.h>
#import <stdlib.h>

static void PCMacRequire(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); abort(); }
}

typedef struct {
    struct mach_header_64 header;
    struct uuid_command uuid;
    struct build_version_command build;
} PCMacHeaderFixture;

static PCMacHeaderFixture PCMacHeader, PCMacOtherHeader;
static PCMacHeaderFixture PCMacValidHeader(void) {
    PCMacHeaderFixture fixture = {0};
    fixture.header.magic = MH_MAGIC_64;
    fixture.header.cputype = CPU_TYPE_ARM64;
    fixture.header.cpusubtype = CPU_SUBTYPE_ARM64_ALL;
    fixture.header.filetype = MH_EXECUTE;
    fixture.header.ncmds = 2;
    fixture.header.sizeofcmds = sizeof(fixture.uuid) + sizeof(fixture.build);
    fixture.uuid.cmd = LC_UUID;
    fixture.uuid.cmdsize = sizeof(fixture.uuid);
    const uint8_t uuid[16] = {0x41, 0x54, 0x7d, 0x17, 0x52, 0x0b, 0x3b, 0x33,
        0x87, 0x72, 0xc8, 0x21, 0xe0, 0x60, 0x8f, 0x6e};
    memcpy(fixture.uuid.uuid, uuid, sizeof(uuid));
    fixture.build.cmd = LC_BUILD_VERSION;
    fixture.build.cmdsize = sizeof(fixture.build);
    fixture.build.platform = PLATFORM_MACCATALYST;
    return fixture;
}

static void PCMacTestHeaders(void) {
    PCMacHeaderFixture fixture = PCMacValidHeader();
    PCMacRequire(PCMacEnvironmentMainImage(&fixture.header), "verified executable rejected");
    PCMacRequire(!PCMacEnvironmentMainImage(NULL), "NULL executable accepted");
    fixture.header.magic = MH_CIGAM_64;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "wrong magic accepted");
    fixture = PCMacValidHeader(); fixture.header.filetype = MH_DYLIB;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "non-executable accepted");
    fixture = PCMacValidHeader(); fixture.header.cputype = CPU_TYPE_X86_64;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "wrong CPU accepted");
    fixture = PCMacValidHeader(); fixture.header.ncmds = 0;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "empty commands accepted");
    fixture = PCMacValidHeader(); fixture.header.ncmds = 1025;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "command budget exceeded");
    fixture = PCMacValidHeader(); fixture.header.sizeofcmds = 1024 * 1024 + 1;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "command byte budget exceeded");
    fixture = PCMacValidHeader(); fixture.header.sizeofcmds = sizeof(fixture.uuid);
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "truncated commands accepted");
    fixture = PCMacValidHeader(); fixture.header.ncmds = 3;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "command count overrun accepted");
    fixture = PCMacValidHeader(); fixture.uuid.uuid[0] ^= 1;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "wrong UUID accepted");
    fixture = PCMacValidHeader(); fixture.build.platform = PLATFORM_MACOS;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "non-Catalyst platform accepted");
    fixture = PCMacValidHeader(); fixture.uuid.cmdsize = 0;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "zero command length accepted");
    fixture = PCMacValidHeader(); fixture.uuid.cmdsize = sizeof(struct load_command);
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "short UUID accepted");
    fixture = PCMacValidHeader(); fixture.uuid.cmdsize = 9;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "unaligned command accepted");
    fixture = PCMacValidHeader(); fixture.uuid.cmd = 0;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "missing UUID accepted");
    fixture = PCMacValidHeader(); fixture.build.cmd = 0;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "missing platform command accepted");
    fixture = PCMacValidHeader(); fixture.header.ncmds = 1;
    PCMacRequire(!PCMacEnvironmentMainImage(&fixture.header), "unused command bytes accepted");
    // Keep all bytes valid and allocated while making only the next command's
    // alignment invalid. UBSan must see a rejection before its typed load.
    union { uint64_t alignment; uint8_t bytes[sizeof(PCMacHeaderFixture) + 8]; } unaligned = {0};
    fixture = PCMacValidHeader();
    fixture.uuid.cmdsize = sizeof(fixture.uuid) + 1;
    fixture.header.sizeofcmds++;
    memcpy(unaligned.bytes, &fixture.header, sizeof(fixture.header));
    memcpy(unaligned.bytes + sizeof(fixture.header), &fixture.uuid, sizeof(fixture.uuid));
    memcpy(unaligned.bytes + sizeof(fixture.header) + fixture.uuid.cmdsize, &fixture.build, sizeof(fixture.build));
    PCMacRequire(!PCMacEnvironmentMainImage((const void *)unaligned.bytes), "unaligned next command accepted");
}

static BOOL PCMacNativeResult = YES;
static NSUInteger PCMacNativeCalls, PCMacResolverCalls;
static __unsafe_unretained id PCMacNativeReceiver, PCMacNativePath;
static SEL PCMacNativeSelector;
static PCMacEnvironmentCaller PCMacResolved;

@interface PCMacFileManager : NSObject
- (BOOL)fileExistsAtPath:(id)path;
@end
@implementation PCMacFileManager
- (BOOL)fileExistsAtPath:(id)path {
    PCMacNativeCalls++;
    PCMacNativeReceiver = self;
    PCMacNativePath = path;
    PCMacNativeSelector = _cmd;
    return PCMacNativeResult;
}
@end

@interface PCMacWrongReturn : NSObject
- (NSInteger)fileExistsAtPath:(id)path;
@end
@implementation PCMacWrongReturn
- (NSInteger)fileExistsAtPath:(id)path { (void)path; return 1; }
@end
@interface PCMacWrongArgument : NSObject
- (BOOL)fileExistsAtPath:(NSInteger)path;
@end
@implementation PCMacWrongArgument
- (BOOL)fileExistsAtPath:(NSInteger)path { (void)path; return YES; }
@end

@interface PCMacOpaquePath : NSObject @end
@implementation PCMacOpaquePath
- (NSString *)description { PCMacRequire(NO, "opaque description inspected"); return nil; }
- (NSString *)debugDescription { PCMacRequire(NO, "opaque debugDescription inspected"); return nil; }
- (BOOL)isKindOfClass:(Class)cls { (void)cls; PCMacRequire(NO, "opaque isKindOfClass messaged"); return NO; }
- (BOOL)isEqualToString:(id)other { (void)other; PCMacRequire(NO, "opaque path compared"); return NO; }
@end

static PCMacEnvironmentCaller PCMacResolve(uintptr_t address) {
    PCMacRequire(PCMacNativeCalls == 1, "resolver ran before native or native ran twice");
    PCMacRequire(address == PCMacResolved.address, "caller argument changed");
    PCMacResolverCalls++;
    return PCMacResolved;
}

static PCMacEnvironmentCaller PCMacCaller(void) {
    return (PCMacEnvironmentCaller){YES, &PCMacHeader.header,
        "/synthetic/Clapper.app/Clapper", (uintptr_t)&PCMacHeader.header + 0x1ae6c4};
}

static void PCMacRunForward(PCMacFileManager *receiver, id path, BOOL native, BOOL expected,
                            PCMacEnvironmentCaller caller, BOOL hasResolver) {
    PCMacNativeCalls = PCMacResolverCalls = 0;
    PCMacNativeResult = native;
    PCMacResolved = caller;
    BOOL result = PCMacEnvironmentForward(receiver, @selector(fileExistsAtPath:), path,
        caller.address, hasResolver ? PCMacResolve : NULL);
    PCMacRequire(result == expected && PCMacNativeCalls == 1 && PCMacNativeReceiver == receiver &&
        PCMacNativePath == path && sel_isEqual(PCMacNativeSelector, @selector(fileExistsAtPath:)), "native forwarding changed");
    NSUInteger resolverCalls = native && atomic_load(&PCMacEnvironmentInstalled) && hasResolver ? 1u : 0u;
    PCMacRequire(PCMacResolverCalls == resolverCalls, "resolver ran outside positive installed scope");
}

static uint_fast64_t PCMacCorrections(void) {
    return atomic_load(&PCMacEnvironmentCorrectionCounts[0]) + atomic_load(&PCMacEnvironmentCorrectionCounts[1]);
}

static BOOL (*PCMacOuterOriginal)(id, SEL, id);
static NSUInteger PCMacOuterCalls;
static BOOL PCMacOuter(id receiver, SEL selector, id path) {
    PCMacOuterCalls++;
    return PCMacOuterOriginal(receiver, selector, path);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCMacRequire(argc == 2, "mode missing");
        BOOL enabled = strcmp(argv[1], "enabled") == 0;
        PCMacHeader = PCMacValidHeader(); PCMacOtherHeader = PCMacValidHeader();
        if (strcmp(argv[1], "wrong-uuid") == 0) PCMacHeader.uuid.uuid[0] ^= 1;
        if (strcmp(argv[1], "wrong-platform") == 0) PCMacHeader.build.platform = PLATFORM_MACOS;
        BOOL catalyst = strcmp(argv[1], "not-catalyst") != 0;
        PCMacTestHeaders();
        PCMacRequire(PCMacEnvironmentSignature(class_getInstanceMethod(NSFileManager.class, @selector(fileExistsAtPath:))),
            "native Foundation query ABI rejected");
        PCMacRequire(!PCMacEnvironmentSignature(NULL) &&
            !PCMacEnvironmentSignature(class_getInstanceMethod(PCMacWrongReturn.class, @selector(fileExistsAtPath:))) &&
            !PCMacEnvironmentSignature(class_getInstanceMethod(PCMacWrongArgument.class, @selector(fileExistsAtPath:))), "wrong query ABI accepted");
        IMP native = class_getMethodImplementation(PCMacFileManager.class, @selector(fileExistsAtPath:));
        PCMacEnvironmentInstallTarget(PCMacWrongReturn.class, &PCMacHeader.header, catalyst);
        PCMacRequire(!atomic_load(&PCMacEnvironmentInstalled), "wrong target ABI installed");
        PCMacEnvironmentInstallTarget(PCMacFileManager.class, &PCMacHeader.header, catalyst);
        PCMacEnvironmentInstallTarget(PCMacFileManager.class, &PCMacHeader.header, catalyst);
        IMP current = class_getMethodImplementation(PCMacFileManager.class, @selector(fileExistsAtPath:));
        PCMacRequire(atomic_load(&PCMacEnvironmentInstalled) == enabled &&
            (enabled ? current != native && PCMacEnvironmentOriginal == native : current == native), "installation scope differs");
        PCMacFileManager *manager = [PCMacFileManager new];
        id opaque = [PCMacOpaquePath new];
        PCMacNativeCalls = 0;
        PCMacRequire([manager fileExistsAtPath:opaque] && PCMacNativeCalls == 1 && PCMacNativePath == opaque && PCMacCorrections() == 0,
            "ordinary query caller changed");
        if (!enabled) {
            // Exercise the forwarding guard without installing a method outside
            // scope. The explicit fixture IMP remains this process's native one.
            PCMacEnvironmentOriginal = native;
            PCMacRunForward(manager, opaque, YES, YES, PCMacCaller(), YES);
            PCMacRunForward(manager, @"/bin/bash", YES, YES, PCMacCaller(), YES);
            PCMacRequire(PCMacCorrections() == 0, "correction escaped scope");
        } else {
            PCMacRunForward(manager, @"/bin/bash", YES, NO, PCMacCaller(), YES);
            PCMacRunForward(manager, @"/usr/sbin/sshd", YES, NO, PCMacCaller(), YES);
            PCMacRequire(atomic_load(&PCMacEnvironmentCorrectionCounts[0]) == 1 &&
                atomic_load(&PCMacEnvironmentCorrectionCounts[1]) == 1, "literal path counts differ");
            PCMacEnvironmentCaller caller = PCMacCaller(); caller.imageName = "Clapper";
            PCMacRunForward(manager, [@"/bin/bash" mutableCopy], YES, NO, caller, YES);
            uint_fast64_t corrections = PCMacCorrections();
            for (id path in @[@"/bin/bash/", @"/BIN/bash", @"/usr/sbin/sshd2", @"/private/bin/bash",
                    @"/var/jb/usr/sbin/sshd", @"/Library/MobileSubstrate/MobileSubstrate.dylib", @"FridaGadget", @"RTC/SDK/path"]) {
                PCMacRunForward(manager, path, YES, YES, PCMacCaller(), YES);
            }
            PCMacRunForward(manager, nil, YES, YES, PCMacCaller(), YES);
            PCMacRunForward(manager, opaque, YES, YES, PCMacCaller(), YES);
            PCMacRunForward(manager, opaque, NO, NO, PCMacCaller(), YES);
            PCMacRunForward(manager, @"/bin/bash", NO, NO, PCMacCaller(), YES);
            PCMacRunForward(manager, opaque, YES, YES, PCMacCaller(), NO);
            for (NSUInteger index = 0; index < 9; index++) {
                caller = PCMacCaller();
                switch (index) {
                    case 0: caller.resolved = NO; break;
                    case 1: caller.base = &PCMacOtherHeader.header; break;
                    case 2: caller.imageName = "Other"; break;
                    case 3: caller.imageName = "ClapperSuffix"; break;
                    case 4: caller.imageName = NULL; break;
                    case 5: caller.imageName = "/synthetic/Clapper/"; break;
                    case 6: caller.address += 4; break;
                    case 7: caller.address -= 4; break;
                    case 8: caller.address = (uintptr_t)caller.base - 1; break;
                }
                PCMacRunForward(manager, opaque, YES, YES, caller, YES);
                PCMacRunForward(manager, @"/bin/bash", YES, YES, caller, YES);
            }
            PCMacRequire(PCMacCorrections() == corrections && corrections == 3, "correction escaped exact caller or paths");
            PCMacOuterOriginal = (void *)current;
            Method method = class_getInstanceMethod(PCMacFileManager.class, @selector(fileExistsAtPath:));
            class_replaceMethod(PCMacFileManager.class, @selector(fileExistsAtPath:), (IMP)PCMacOuter, method_getTypeEncoding(method));
            PCMacEnvironmentInstallTarget(PCMacFileManager.class, &PCMacHeader.header, catalyst);
            PCMacEnvironmentInstallTarget(PCMacFileManager.class, &PCMacHeader.header, catalyst);
            PCMacRequire(class_getMethodImplementation(PCMacFileManager.class, @selector(fileExistsAtPath:)) == (IMP)PCMacOuter &&
                PCMacEnvironmentOriginal == native, "reinstallation recaptured outer wrapper");
            PCMacNativeCalls = 0;
            PCMacRequire([manager fileExistsAtPath:opaque] && PCMacNativeCalls == 1 && PCMacOuterCalls == 1 &&
                PCMacCorrections() == corrections, "outer forwarding chain changed");
        }
        printf("PASS: Mac environment %s\n", argv[1]);
    }
    return 0;
}
