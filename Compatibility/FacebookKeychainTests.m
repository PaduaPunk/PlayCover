// SPDX-License-Identifier: GPL-3.0-or-later
// A stand-in with FBSDK 16.3.1's exact selectors and real SecItem behavior.
// The production +load installs its hooks on this class, just as in Clapper.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>

static NSUInteger PCSDKOriginalWrites;
static NSUInteger PCSDKOriginalReads;

@interface FBSDKKeychainStore : NSObject
@property(nonatomic, copy, readonly) NSString *service;
@property(nonatomic, copy, readonly) NSString *accessGroup;
- (instancetype)initWithService:(NSString *)service accessGroup:(NSString *)accessGroup;
- (BOOL)setData:(NSData *)data forKey:(NSString *)key accessibility:(CFTypeRef)accessibility;
- (NSData *)dataForKey:(NSString *)key;
@end

@implementation FBSDKKeychainStore
- (instancetype)initWithService:(NSString *)service accessGroup:(NSString *)accessGroup {
    self = [super init];
    if (self) { _service = service.copy; _accessGroup = accessGroup.copy; }
    return self;
}
- (NSMutableDictionary *)queryForKey:(NSString *)key {
    NSMutableDictionary *query = [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:self.service, (__bridge id)kSecAttrAccount:key ?: @""} mutableCopy];
    if (self.accessGroup.length != 0) query[(__bridge id)kSecAttrAccessGroup] = self.accessGroup;
    return query;
}
- (BOOL)setData:(NSData *)data forKey:(NSString *)key accessibility:(CFTypeRef)accessibility {
    PCSDKOriginalWrites++;
    NSMutableDictionary *query = [self queryForKey:key];
    if (data == nil) {
        OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
        return status == errSecSuccess || status == errSecItemNotFound;
    }
    NSDictionary *attributes = @{(__bridge id)kSecValueData:data};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)attributes);
    if (status == errSecItemNotFound) {
        [query addEntriesFromDictionary:attributes];
        if (accessibility != NULL) query[(__bridge id)kSecAttrAccessible] = (__bridge id)accessibility;
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    return status == errSecSuccess;
}
- (NSData *)dataForKey:(NSString *)key {
    PCSDKOriginalReads++;
    NSMutableDictionary *query = [self queryForKey:key];
    query[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess) { if (result) CFRelease(result); return nil; }
    return CFBridgingRelease(result);
}
@end

#import "ClapperFacebookKeychain.m"

static void PCRequire(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

static FBSDKKeychainStore *PCStore(NSString *identifier, NSString *suffix, NSString *group) {
    NSString *service = [NSString stringWithFormat:@"com.facebook.sdk.playcovertests.%@%@", identifier, suffix];
    return [[FBSDKKeychainStore alloc] initWithService:service accessGroup:group];
}

static NSData *PCDigest(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}

static NSData *PCRandomData(void) {
    return [NSUUID.UUID.UUIDString dataUsingEncoding:NSUTF8StringEncoding];
}

static void PCCleanup(NSString *identifier) {
    for (NSString *suffix in @[@"", @".other-service"]) {
        for (id group in @[NSNull.null, @"io.playcover.TestGroupA", @"io.playcover.TestGroupB"]) {
            FBSDKKeychainStore *store = PCStore(identifier, suffix, group == NSNull.null ? nil : group);
            NSMutableArray<NSString *> *keys = [@[@"persist", @"persist-digest", @"value", @"empty", @"inicio-🔐-á", @"shared", @"unknown"] mutableCopy];
            for (NSUInteger index = 0; index < 24; index++) [keys addObject:[NSString stringWithFormat:@"concurrent-%lu", (unsigned long)index]];
            for (NSString *key in keys) [store setData:nil forKey:key accessibility:NULL];
        }
    }
}

static void PCFunctional(NSString *identifier) {
    FBSDKKeychainStore *store = PCStore(identifier, @"", nil);
    PCRequire(PCFacebookNeedsFallback(store.service, nil, @"value"), "test profile must reproduce missing data-protection entitlement");
    PCRequire([store dataForKey:@"unknown"] == nil, "an unknown exact key must return nil");
    PCRequire([store setData:nil forKey:@"unknown" accessibility:NULL], "deleting an unknown key must succeed");
    NSData *first = PCRandomData();
    NSData *second = PCRandomData();
    PCRequire([store setData:first forKey:@"value" accessibility:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly], "initial write must succeed");
    PCRequire([[store dataForKey:@"value"] isEqualToData:first], "read must return the original bytes");
    PCRequire([store setData:second forKey:@"value" accessibility:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly], "duplicate write must update");
    PCRequire([[store dataForKey:@"value"] isEqualToData:second], "updated bytes must be returned");
    PCRequire([store setData:NSData.data forKey:@"empty" accessibility:NULL], "empty data must be stored");
    PCRequire([[store dataForKey:@"empty"] isEqualToData:NSData.data], "empty data must differ from missing data");
    PCRequire([store setData:first forKey:@"inicio-🔐-á" accessibility:NULL], "Unicode key must be accepted");
    PCRequire([[store dataForKey:@"inicio-🔐-á"] isEqualToData:first], "Unicode key must round-trip");
    PCRequire([store setData:nil forKey:@"value" accessibility:NULL], "delete must succeed");
    PCRequire([store dataForKey:@"value"] == nil, "deleted item must not be returned");
    PCRequire([store setData:nil forKey:@"value" accessibility:NULL], "repeated delete must be idempotent");

    FBSDKKeychainStore *groupA = PCStore(identifier, @"", @"io.playcover.TestGroupA");
    FBSDKKeychainStore *groupB = PCStore(identifier, @"", @"io.playcover.TestGroupB");
    FBSDKKeychainStore *otherService = PCStore(identifier, @".other-service", nil);
    PCRequire([groupA setData:first forKey:@"shared" accessibility:NULL], "group A write must succeed");
    PCRequire([groupB dataForKey:@"shared"] == nil, "group B must not see group A");
    PCRequire([groupB setData:second forKey:@"shared" accessibility:NULL], "group B write must succeed");
    PCRequire([[groupA dataForKey:@"shared"] isEqualToData:first] && [[groupB dataForKey:@"shared"] isEqualToData:second], "groups must remain isolated");
    PCRequire([store setData:first forKey:@"shared" accessibility:NULL], "default group write must succeed");
    PCRequire([otherService dataForKey:@"shared"] == nil, "another service must not see the item");

    NSObject *failureLock = [NSObject new];
    __block NSUInteger failures = 0;
    dispatch_apply(24, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
        @autoreleasepool {
            NSString *key = [NSString stringWithFormat:@"concurrent-%lu", (unsigned long)index];
            NSData *value = PCRandomData();
            BOOL ok = [store setData:value forKey:key accessibility:NULL] &&
                [[store dataForKey:key] isEqualToData:value] && [store setData:nil forKey:key accessibility:NULL] &&
                [store dataForKey:key] == nil;
            if (!ok) @synchronized(failureLock) { failures++; }
        }
    });
    PCRequire(failures == 0, "concurrent exact keys must round-trip without losing values");

    NSUInteger writes = PCSDKOriginalWrites, reads = PCSDKOriginalReads;
    FBSDKKeychainStore *unrelated = [[FBSDKKeychainStore alloc] initWithService:[@"io.playcover.unrelated." stringByAppendingString:identifier] accessGroup:nil];
    PCRequire(![unrelated setData:first forKey:@"value" accessibility:NULL], "unrelated services must retain the original failing SDK behavior");
    PCRequire([unrelated dataForKey:@"value"] == nil, "unrelated read must retain original SDK behavior");
    PCRequire(![store setData:first forKey:@"" accessibility:NULL], "empty keys must retain original SDK behavior");
    PCRequire(PCSDKOriginalWrites == writes + 2 && PCSDKOriginalReads == reads + 1, "out-of-scope calls must reach the original implementation");
    PCCleanup(identifier);
    puts("PASS: real missing-entitlement probe; write/read/update/delete, empty/Unicode data, namespaces, concurrency, original SDK scope");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        PCRequire(argc == 3, "expected mode and a fresh test UUID");
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        NSString *identifier = [NSString stringWithUTF8String:argv[2]];
        PCRequire([[NSUUID alloc] initWithUUIDString:identifier] != nil, "test identity must be a UUID");
        BOOL scoped = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        FBSDKKeychainStore *store = PCStore(identifier, @"", nil);
        if ([mode isEqualToString:@"unpatched"]) {
            PCRequire(!scoped && PCOriginalFacebookRead == NULL, "another app must not install hooks");
            PCRequire(![store setData:PCRandomData() forKey:@"value" accessibility:NULL] && [store dataForKey:@"value"] == nil,
                      "another app must keep original missing-entitlement behavior");
            PCRequire(PCSDKOriginalWrites == 1 && PCSDKOriginalReads == 1, "another app must call the original SDK");
            puts("PASS: unrelated bundle remains unpatched");
            return 0;
        }
        PCRequire(scoped && PCOriginalFacebookWrite != NULL && PCOriginalFacebookRead != NULL, "production hooks must be installed");
        if ([mode isEqualToString:@"identity"]) {
            PCRequire(!PCFacebookVerifiedMissingIdentity(), "a declared application identity must disable the synthetic-group probe");
            // A macOS application identifier alone does not grant a valid
            // data-protection keychain group. This control only checks that
            // SecTask recognizes the identity; it must not pretend to test a
            // provisioned SDK session or create any original-SDK records.
            puts("PASS: declared application identity is recognized without a synthetic missing-identity proof");
        } else if ([mode isEqualToString:@"produce"]) {
            NSData *value = PCRandomData();
            printf("probe_status=%d legacy_symbols=%s\n",
                (int)PCFacebookProbeStatus(store.service, nil, @"persist"),
                PCFacebookLoadLegacy() ? "yes" : "no");
            PCRequire([store setData:value forKey:@"persist" accessibility:NULL] &&
                [store setData:PCDigest(value) forKey:@"persist-digest" accessibility:NULL], "cross-process test data must be written");
            puts("PASS: persistence producer (test value never exported)");
        } else if ([mode isEqualToString:@"consume"]) {
            NSData *value = [store dataForKey:@"persist"];
            NSData *digest = [store dataForKey:@"persist-digest"];
            PCRequire(value.length == 36 && [digest isEqualToData:PCDigest(value)], "a new process must read the same encrypted test value");
            PCCleanup(identifier);
            puts("PASS: cross-process persistence and exact-item cleanup");
        } else if ([mode isEqualToString:@"functional"]) {
            PCFunctional(identifier);
        } else if ([mode isEqualToString:@"cleanup"]) {
            PCCleanup(identifier);
        } else {
            PCRequire(NO, "unknown test mode");
        }
    }
    return 0;
}
