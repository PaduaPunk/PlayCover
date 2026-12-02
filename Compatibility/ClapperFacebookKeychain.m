// SPDX-License-Identifier: GPL-3.0-or-later
// Keep Facebook's own keychain contract when an ad hoc Catalyst signature
// cannot use the iOS data-protection keychain. Values stay in macOS Keychain.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>

typedef OSStatus (*PCFacebookLegacyAdd)(void *, UInt32, const char *, UInt32, const char *,
                                     UInt32, const void *, CFTypeRef *);
typedef OSStatus (*PCFacebookLegacyFind)(void *, UInt32, const char *, UInt32, const char *,
                                      UInt32 *, void **, CFTypeRef *);
typedef OSStatus (*PCFacebookLegacyModify)(CFTypeRef, const void *, UInt32, const void *);
typedef OSStatus (*PCFacebookLegacyDelete)(CFTypeRef);
typedef OSStatus (*PCFacebookLegacyFree)(const void *, void *);

static PCFacebookLegacyAdd PCFacebookAdd;
static PCFacebookLegacyFind PCFacebookFind;
static PCFacebookLegacyModify PCFacebookModify;
static PCFacebookLegacyDelete PCFacebookDelete;
static PCFacebookLegacyFree PCFacebookFree;
static NSLock *PCFacebookKeychainLock;
static BOOL (*PCOriginalFacebookWrite)(id, SEL, NSData *, NSString *, CFTypeRef);
static NSData *(*PCOriginalFacebookRead)(id, SEL, NSString *);

static void *PCFacebookSecurityHandle(void) {
    static void *security;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
    });
    return security;
}

static BOOL PCFacebookVerifiedMissingIdentity(void) {
    static BOOL missingIdentity;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *security = PCFacebookSecurityHandle();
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
            if (error != NULL) {
                absent = NO; // Ambiguous inspection must leave the SDK alone.
                CFRelease(error);
            }
            if (value != NULL) {
                id object = (__bridge id)value;
                BOOL empty = ([object isKindOfClass:NSString.class] && [(NSString *)object length] == 0) ||
                             ([object isKindOfClass:NSArray.class] && [(NSArray *)object count] == 0);
                if (!empty) absent = NO;
                CFRelease(value);
            }
        }
        CFRelease(task);
        missingIdentity = absent;
    });
    return missingIdentity;
}

static id PCFacebookStoreProperty(id store, NSString *name, const char *ivarName) {
    SEL selector = NSSelectorFromString(name);
    if ([store respondsToSelector:selector]) {
        return ((id (*)(id, SEL))objc_msgSend)(store, selector);
    }
    Ivar ivar = class_getInstanceVariable(object_getClass(store), ivarName);
    return ivar == NULL ? nil : object_getIvar(store, ivar);
}

static BOOL PCFacebookIdentity(id store, NSString *key, NSString **service, NSString **group) {
    if (![key isKindOfClass:NSString.class] || key.length == 0) {
        return NO;
    }
    id candidate = PCFacebookStoreProperty(store, @"service", "_service");
    id accessGroup = PCFacebookStoreProperty(store, @"accessGroup", "_accessGroup");
    if (![candidate isKindOfClass:NSString.class] ||
        ![(NSString *)candidate hasPrefix:@"com.facebook.sdk."] ||
        (accessGroup != nil && ![accessGroup isKindOfClass:NSString.class])) {
        return NO;
    }
    *service = candidate;
    *group = accessGroup;
    return YES;
}

static OSStatus PCFacebookProbeStatus(NSString *service, NSString *group, NSString *key) {
    // This query is exact and requests no password data. A missing item or any
    // other error leaves Facebook's normal implementation in charge.
    NSMutableDictionary *query = [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: service,
        (__bridge id)kSecAttrAccount: key,
        (__bridge id)kSecUseDataProtectionKeychain: @YES,
        (__bridge id)kSecReturnAttributes: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    } mutableCopy];
    if (group.length != 0) {
        query[(__bridge id)kSecAttrAccessGroup] = group;
    } else if (PCFacebookVerifiedMissingIdentity()) {
        // With no default group, a read may return item-not-found before it
        // checks entitlements. Probe a group in our own namespace only after
        // SecTask confirms that no keychain/application identity is declared.
        query[(__bridge id)kSecAttrAccessGroup] = @"io.playcover.ClapperCompatibility.Facebook.Probe";
    }
    CFTypeRef attributes = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &attributes);
    if (attributes != NULL) CFRelease(attributes);
    return status;
}

static BOOL PCFacebookNeedsFallback(NSString *service, NSString *group, NSString *key) {
    return PCFacebookProbeStatus(service, group, key) == errSecMissingEntitlement;
}

static NSString *PCFacebookLegacyService(NSString *service, NSString *group) {
    NSData *serviceBytes = [service dataUsingEncoding:NSUTF8StringEncoding];
    NSData *groupBytes = [(group ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    if (serviceBytes == nil || groupBytes == nil) return nil;
    // Length prefixes make the identity unambiguous, including Unicode and
    // delimiters. Hashing also keeps the original access group out of labels.
    NSMutableData *identity = [[NSString stringWithFormat:@"%lu:",
        (unsigned long)serviceBytes.length] dataUsingEncoding:NSUTF8StringEncoding].mutableCopy;
    [identity appendData:serviceBytes];
    [identity appendData:[[NSString stringWithFormat:@"%lu:",
        (unsigned long)groupBytes.length] dataUsingEncoding:NSUTF8StringEncoding]];
    [identity appendData:groupBytes];
    if (identity.length > UINT32_MAX) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(identity.bytes, (CC_LONG)identity.length, digest);
    NSMutableString *name = [@"io.playcover.ClapperCompatibility.Facebook." mutableCopy];
    for (NSUInteger index = 0; index < sizeof(digest); index++) {
        [name appendFormat:@"%02x", digest[index]];
    }
    return name;
}

static BOOL PCFacebookLoadLegacy(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // These macOS entry points are intentionally resolved at runtime:
        // Catalyst headers do not declare the legacy keychain API as usable.
        void *security = PCFacebookSecurityHandle();
        if (security != NULL) {
            PCFacebookAdd = (PCFacebookLegacyAdd)dlsym(security, "SecKeychainAddGenericPassword");
            PCFacebookFind = (PCFacebookLegacyFind)dlsym(security, "SecKeychainFindGenericPassword");
            PCFacebookModify = (PCFacebookLegacyModify)dlsym(security, "SecKeychainItemModifyAttributesAndData");
            PCFacebookDelete = (PCFacebookLegacyDelete)dlsym(security, "SecKeychainItemDelete");
            PCFacebookFree = (PCFacebookLegacyFree)dlsym(security, "SecKeychainItemFreeContent");
        }
    });
    return PCFacebookAdd != NULL && PCFacebookFind != NULL && PCFacebookModify != NULL &&
           PCFacebookDelete != NULL && PCFacebookFree != NULL;
}

static BOOL PCFacebookWriteLegacy(NSString *service, NSString *group, NSString *key, NSData *value) {
    NSData *serviceBytes = [PCFacebookLegacyService(service, group) dataUsingEncoding:NSUTF8StringEncoding];
    NSData *accountBytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    if (serviceBytes == nil || accountBytes == nil || accountBytes.length > UINT32_MAX ||
        (value != nil && ![value isKindOfClass:NSData.class]) || value.length > UINT32_MAX) {
        return NO;
    }
    CFTypeRef item = NULL;
    OSStatus status = PCFacebookFind(NULL, (UInt32)serviceBytes.length, serviceBytes.bytes,
        (UInt32)accountBytes.length, accountBytes.bytes, NULL, NULL, &item);
    if (value == nil) {
        if (status == errSecSuccess) {
            status = PCFacebookDelete(item);
        }
        if (item != NULL) CFRelease(item);
        return status == errSecSuccess || status == errSecItemNotFound;
    }
    const void *bytes = value.length == 0 ? "" : value.bytes;
    if (status == errSecSuccess) {
        status = PCFacebookModify(item, NULL, (UInt32)value.length, bytes);
    } else if (status == errSecItemNotFound) {
        status = PCFacebookAdd(NULL, (UInt32)serviceBytes.length, serviceBytes.bytes,
            (UInt32)accountBytes.length, accountBytes.bytes, (UInt32)value.length, bytes, NULL);
        // Another Clapper process may have inserted the same item meanwhile.
        if (status == errSecDuplicateItem) {
            status = PCFacebookFind(NULL, (UInt32)serviceBytes.length, serviceBytes.bytes,
                (UInt32)accountBytes.length, accountBytes.bytes, NULL, NULL, &item);
            if (status == errSecSuccess) {
                status = PCFacebookModify(item, NULL, (UInt32)value.length, bytes);
            }
        }
    }
    if (item != NULL) CFRelease(item);
    return status == errSecSuccess;
}

static NSData *PCFacebookReadLegacy(NSString *service, NSString *group, NSString *key) {
    NSData *serviceBytes = [PCFacebookLegacyService(service, group) dataUsingEncoding:NSUTF8StringEncoding];
    NSData *accountBytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    if (serviceBytes == nil || accountBytes == nil || accountBytes.length > UINT32_MAX) {
        return nil;
    }
    UInt32 length = 0;
    void *bytes = NULL;
    OSStatus status = PCFacebookFind(NULL, (UInt32)serviceBytes.length, serviceBytes.bytes,
        (UInt32)accountBytes.length, accountBytes.bytes, &length, &bytes, NULL);
    NSData *value = status == errSecSuccess ? [NSData dataWithBytes:bytes length:length] : nil;
    if (bytes != NULL) PCFacebookFree(NULL, bytes);
    return value;
}

static BOOL PCFacebookWrite(id store, SEL selector, NSData *value, NSString *key, CFTypeRef accessibility) {
    NSString *service = nil;
    NSString *group = nil;
    if (!PCFacebookIdentity(store, key, &service, &group) ||
        !PCFacebookNeedsFallback(service, group, key) || !PCFacebookLoadLegacy()) {
        return PCOriginalFacebookWrite(store, selector, value, key, accessibility);
    }
    [PCFacebookKeychainLock lock];
    BOOL result = PCFacebookWriteLegacy(service, group, key, value);
    [PCFacebookKeychainLock unlock];
    return result;
}

static NSData *PCFacebookRead(id store, SEL selector, NSString *key) {
    NSString *service = nil;
    NSString *group = nil;
    if (!PCFacebookIdentity(store, key, &service, &group) ||
        !PCFacebookNeedsFallback(service, group, key) || !PCFacebookLoadLegacy()) {
        return PCOriginalFacebookRead(store, selector, key);
    }
    [PCFacebookKeychainLock lock];
    NSData *value = PCFacebookReadLegacy(service, group, key);
    [PCFacebookKeychainLock unlock];
    return value;
}

@interface PCClapperFacebookKeychain : NSObject
@end

@implementation PCClapperFacebookKeychain
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) {
            return;
        }
        Class store = NSClassFromString(@"FBSDKKeychainStore");
        SEL writeSelector = NSSelectorFromString(@"setData:forKey:accessibility:");
        SEL readSelector = NSSelectorFromString(@"dataForKey:");
        Method write = class_getInstanceMethod(store, writeSelector);
        Method read = class_getInstanceMethod(store, readSelector);
        if (write == NULL || read == NULL || method_getNumberOfArguments(write) != 5 ||
            method_getNumberOfArguments(read) != 3) {
            return;
        }
        PCFacebookKeychainLock = [NSLock new];
        PCOriginalFacebookWrite = (void *)method_getImplementation(write);
        PCOriginalFacebookRead = (void *)method_getImplementation(read);
        class_replaceMethod(store, writeSelector, (IMP)PCFacebookWrite, method_getTypeEncoding(write));
        class_replaceMethod(store, readSelector, (IMP)PCFacebookRead, method_getTypeEncoding(read));
        NSLog(@"[PlayCover] Facebook keychain compatibility loaded");
    }
}
@end
