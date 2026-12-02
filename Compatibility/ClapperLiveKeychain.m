// SPDX-License-Identifier: GPL-3.0-or-later
// Preserve Clapper's RSA key identity when an ad hoc Catalyst app cannot store
// its exact Live key in the data-protection keychain. No cipher is substituted.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <dlfcn.h>

#if defined(PC_LIVE_KEYCHAIN_TEST)
#if !defined(PC_LIVE_KEYCHAIN_TEST_TAG) || !defined(PC_LIVE_KEYCHAIN_TEST_SERVICE)
#error "Live keychain tests require their own compile-time tag and service"
#endif
static NSString *const PCLiveTagString = @PC_LIVE_KEYCHAIN_TEST_TAG;
static NSString *const PCLiveServiceString = @PC_LIVE_KEYCHAIN_TEST_SERVICE;
#else
static NSString *const PCLiveTagString = @"com.clapper.livetoken.rsa.privatekey";
static NSString *const PCLiveServiceString = @"io.playcover.ClapperCompatibility.LiveRSA";
#endif

typedef OSStatus (*PCLiveLegacyAdd)(void *, UInt32, const char *, UInt32, const char *,
                                 UInt32, const void *, CFTypeRef *);
typedef OSStatus (*PCLiveLegacyFind)(void *, UInt32, const char *, UInt32, const char *,
                                  UInt32 *, void **, CFTypeRef *);
typedef OSStatus (*PCLiveLegacyDelete)(CFTypeRef);
typedef OSStatus (*PCLiveLegacyFree)(const void *, void *);

static PCLiveLegacyAdd PCLiveAddPassword;
static PCLiveLegacyFind PCLiveFindPassword;
static PCLiveLegacyDelete PCLiveDeletePassword;
static PCLiveLegacyFree PCLiveFreePassword;

static void PCLiveClearBuffer(void *buffer, size_t length) {
    volatile unsigned char *bytes = buffer;
    while (length-- != 0) *bytes++ = 0;
}

static NSLock *PCLiveLock(void) {
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    return lock;
}

static void *PCLiveSecurity(void) {
    static void *security;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
    });
    return security;
}

static BOOL PCLiveIsClapper(void) {
    static BOOL clapper;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        clapper = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
    });
    return clapper;
}

static BOOL PCLiveVerifiedMissingIdentity(void) {
    static BOOL missing;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *security = PCLiveSecurity();
        if (security == NULL) return;
        CFTypeRef (*createTask)(CFAllocatorRef) = (void *)dlsym(security, "SecTaskCreateFromSelf");
        CFTypeRef (*copyEntitlement)(CFTypeRef, CFStringRef, CFErrorRef *) =
            (void *)dlsym(security, "SecTaskCopyValueForEntitlement");
        if (createTask == NULL || copyEntitlement == NULL) return;
        CFTypeRef task = createTask(NULL);
        if (task == NULL) return;
        BOOL absent = YES;
        for (NSString *name in @[@"keychain-access-groups", @"application-identifier",
                                 @"com.apple.application-identifier"]) {
            CFErrorRef error = NULL;
            CFTypeRef value = copyEntitlement(task, (__bridge CFStringRef)name, &error);
            if (error != NULL) { absent = NO; CFRelease(error); }
            if (value != NULL) {
                id object = (__bridge id)value;
                BOOL empty = ([object isKindOfClass:NSString.class] && [(NSString *)object length] == 0) ||
                             ([object isKindOfClass:NSArray.class] && [(NSArray *)object count] == 0);
                if (!empty) absent = NO;
                CFRelease(value);
            }
        }
        CFRelease(task);
        missing = absent;
    });
    return missing;
}

static BOOL PCLiveLoadLegacy(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *security = PCLiveSecurity();
        if (security != NULL) {
            PCLiveAddPassword = (PCLiveLegacyAdd)dlsym(security, "SecKeychainAddGenericPassword");
            PCLiveFindPassword = (PCLiveLegacyFind)dlsym(security, "SecKeychainFindGenericPassword");
            PCLiveDeletePassword = (PCLiveLegacyDelete)dlsym(security, "SecKeychainItemDelete");
            PCLiveFreePassword = (PCLiveLegacyFree)dlsym(security, "SecKeychainItemFreeContent");
        }
    });
    return PCLiveAddPassword != NULL && PCLiveFindPassword != NULL &&
           PCLiveDeletePassword != NULL && PCLiveFreePassword != NULL;
}

static NSDictionary *PCLiveBaseQuery(CFDictionaryRef attributes) {
    if (attributes == NULL || CFGetTypeID(attributes) != CFDictionaryGetTypeID()) return nil;
    NSDictionary *query = (__bridge NSDictionary *)attributes;
    id tag = query[(__bridge id)kSecAttrApplicationTag];
    if (![query[(__bridge id)kSecClass] isEqual:(__bridge id)kSecClassKey] ||
        ![query[(__bridge id)kSecAttrKeyType] isEqual:(__bridge id)kSecAttrKeyTypeRSA] ||
        ![query[(__bridge id)kSecAttrKeyClass] isEqual:(__bridge id)kSecAttrKeyClassPrivate] ||
        ![tag isKindOfClass:NSData.class] ||
        ![(NSData *)tag isEqualToData:[PCLiveTagString dataUsingEncoding:NSUTF8StringEncoding]]) {
        return nil;
    }
    return PCLiveIsClapper() ? query : nil;
}

static BOOL PCLiveKeyIsExpected(SecKeyRef key) {
    if (key == NULL || CFGetTypeID(key) != SecKeyGetTypeID()) return NO;
    CFDictionaryRef raw = SecKeyCopyAttributes(key);
    if (raw == NULL) return NO;
    NSDictionary *attributes = (__bridge NSDictionary *)raw;
    BOOL valid = [attributes[(__bridge id)kSecAttrKeyType] isEqual:(__bridge id)kSecAttrKeyTypeRSA] &&
                 [attributes[(__bridge id)kSecAttrKeyClass] isEqual:(__bridge id)kSecAttrKeyClassPrivate] &&
                 [attributes[(__bridge id)kSecAttrKeySizeInBits] unsignedIntegerValue] == 2048;
    CFRelease(raw);
    return valid;
}

static OSStatus PCLiveStore(SecKeyRef key) {
    CFErrorRef error = NULL;
    CFDataRef raw = SecKeyCopyExternalRepresentation(key, &error);
    if (error != NULL) CFRelease(error);
    if (raw == NULL) return errSecDecode;
    NSData *data = (__bridge NSData *)raw;
    NSData *service = [PCLiveServiceString dataUsingEncoding:NSUTF8StringEncoding];
    NSData *account = [PCLiveTagString dataUsingEncoding:NSUTF8StringEncoding];
    OSStatus status = data.length == 0 || data.length > UINT32_MAX ? errSecDecode :
        PCLiveAddPassword(NULL, (UInt32)service.length, service.bytes, (UInt32)account.length, account.bytes,
                          (UInt32)data.length, data.bytes, NULL);
    CFRelease(raw);
    return status;
}

static OSStatus PCLiveRead(CFTypeRef *result) {
    NSData *service = [PCLiveServiceString dataUsingEncoding:NSUTF8StringEncoding];
    NSData *account = [PCLiveTagString dataUsingEncoding:NSUTF8StringEncoding];
    UInt32 length = 0;
    void *bytes = NULL;
    OSStatus status = PCLiveFindPassword(NULL, (UInt32)service.length, service.bytes,
        (UInt32)account.length, account.bytes, &length, &bytes, NULL);
    if (status != errSecSuccess) {
        if (bytes != NULL) PCLiveFreePassword(NULL, bytes);
        return status;
    }
    NSData *data = [NSData dataWithBytes:bytes length:length];
    if (bytes != NULL && length != 0) PCLiveClearBuffer(bytes, length);
    if (bytes != NULL) PCLiveFreePassword(NULL, bytes);
    NSDictionary *attributes = @{
        (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA,
        (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPrivate,
        (__bridge id)kSecAttrKeySizeInBits: @2048,
        (__bridge id)kSecAttrIsPermanent: @NO
    };
    CFErrorRef error = NULL;
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)data, (__bridge CFDictionaryRef)attributes, &error);
    if (error != NULL) CFRelease(error);
    if (!PCLiveKeyIsExpected(key)) {
        if (key != NULL) CFRelease(key);
        return errSecDecode;
    }
    if (result == NULL) {
        CFRelease(key);
    } else {
        // SecItemCopyMatching's ReturnRef result must transfer a +1 reference.
        *result = key;
    }
    return errSecSuccess;
}

static OSStatus PCLiveRemove(void) {
    NSData *service = [PCLiveServiceString dataUsingEncoding:NSUTF8StringEncoding];
    NSData *account = [PCLiveTagString dataUsingEncoding:NSUTF8StringEncoding];
    CFTypeRef item = NULL;
    OSStatus status = PCLiveFindPassword(NULL, (UInt32)service.length, service.bytes,
        (UInt32)account.length, account.bytes, NULL, NULL, &item);
    if (status == errSecSuccess) status = PCLiveDeletePassword(item);
    if (item != NULL) CFRelease(item);
    return status;
}

static void PCLiveLog(NSString *operation, OSStatus original, OSStatus compatibility) {
    NSLog(@"[PlayCover] Live RSA keychain op=%@ original=%d compat=%d",
          operation, (int)original, (int)compatibility);
}

static OSStatus PCLiveSecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    OSStatus original = SecItemAdd(attributes, result);
    NSDictionary *query = PCLiveBaseQuery(attributes);
    if (query.count != 6 ||
        ![query[(__bridge id)kSecAttrAccessible] isEqual:(__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] ||
        query[(__bridge id)kSecValueRef] == nil) {
        return original;
    }
    OSStatus compatibility = original;
    if (original == errSecMissingEntitlement && PCLiveLoadLegacy()) {
        SecKeyRef key = (__bridge SecKeyRef)query[(__bridge id)kSecValueRef];
        if (PCLiveKeyIsExpected(key)) {
            [PCLiveLock() lock];
            compatibility = PCLiveStore(key);
            [PCLiveLock() unlock];
            if (compatibility == errSecSuccess) {
                if (result != NULL) *result = NULL;
            }
        }
    }
    PCLiveLog(@"add", original, compatibility);
    return compatibility == errSecSuccess || compatibility == errSecDuplicateItem ? compatibility : original;
}

static OSStatus PCLiveSecItemCopyMatching(CFDictionaryRef attributes, CFTypeRef *result) {
    OSStatus original = SecItemCopyMatching(attributes, result);
    NSDictionary *query = PCLiveBaseQuery(attributes);
    id returnRef = query[(__bridge id)kSecReturnRef];
    if (query.count != 5 || returnRef == nil || CFGetTypeID((__bridge CFTypeRef)returnRef) != CFBooleanGetTypeID() ||
        !CFBooleanGetValue((__bridge CFBooleanRef)returnRef)) {
        return original;
    }
    OSStatus compatibility = original;
    BOOL denied = original == errSecMissingEntitlement ||
                  (original == errSecItemNotFound && PCLiveVerifiedMissingIdentity());
    if (denied && PCLiveLoadLegacy()) {
        [PCLiveLock() lock];
        compatibility = PCLiveRead(result);
        [PCLiveLock() unlock];
    }
    PCLiveLog(@"copy", original, compatibility);
    return compatibility == errSecSuccess || compatibility == errSecItemNotFound ? compatibility : original;
}

static OSStatus PCLiveSecItemDelete(CFDictionaryRef attributes) {
    OSStatus original = SecItemDelete(attributes);
    NSDictionary *query = PCLiveBaseQuery(attributes);
    if (query.count != 4) return original;
    OSStatus compatibility = original;
    if (original == errSecMissingEntitlement && PCLiveLoadLegacy()) {
        [PCLiveLock() lock];
        compatibility = PCLiveRemove();
        [PCLiveLock() unlock];
    }
    PCLiveLog(@"delete", original, compatibility);
    return compatibility == errSecSuccess || compatibility == errSecItemNotFound ? compatibility : original;
}

#define PC_LIVE_INTERPOSE(replacement, original) \
    __attribute__((used)) static struct { const void *replace; const void *original; } \
    pc_live_interpose_##original __attribute__((section("__DATA,__interpose"))) = \
    { (const void *)(uintptr_t)&replacement, (const void *)(uintptr_t)&original }

PC_LIVE_INTERPOSE(PCLiveSecItemAdd, SecItemAdd);
PC_LIVE_INTERPOSE(PCLiveSecItemCopyMatching, SecItemCopyMatching);
PC_LIVE_INTERPOSE(PCLiveSecItemDelete, SecItemDelete);
