// SPDX-License-Identifier: GPL-3.0-or-later
// Linked against a separate interposer dylib: every SecItem call below reaches
// the real dyld binding path. Test tags/services are unique compile-time UUIDs.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>

#if !defined(PC_LIVE_KEYCHAIN_TEST_TAG) || !defined(PC_LIVE_KEYCHAIN_TEST_SERVICE)
#error "The Live keychain test must use a fresh compile-time UUID namespace"
#endif

typedef OSStatus (*PCTestAdd)(void *, UInt32, const char *, UInt32, const char *, UInt32, const void *, CFTypeRef *);
typedef OSStatus (*PCTestFind)(void *, UInt32, const char *, UInt32, const char *, UInt32 *, void **, CFTypeRef *);
typedef OSStatus (*PCTestDelete)(CFTypeRef);
typedef OSStatus (*PCTestFree)(const void *, void *);
static PCTestAdd TestAdd;
static PCTestFind TestFind;
static PCTestDelete TestDelete;
static PCTestFree TestFree;

static void Require(BOOL condition, const char *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

static NSMutableDictionary *Query(void) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassKey,
        (__bridge id)kSecAttrApplicationTag:[@PC_LIVE_KEYCHAIN_TEST_TAG dataUsingEncoding:NSUTF8StringEncoding],
        (__bridge id)kSecAttrKeyType:(__bridge id)kSecAttrKeyTypeRSA,
        (__bridge id)kSecAttrKeyClass:(__bridge id)kSecAttrKeyClassPrivate} mutableCopy];
}

static SecKeyRef NewKey(void) CF_RETURNS_RETAINED;
static SecKeyRef NewKey(void) {
    NSDictionary *attributes = @{(__bridge id)kSecAttrKeyType:(__bridge id)kSecAttrKeyTypeRSA,
        (__bridge id)kSecAttrKeySizeInBits:@2048};
    CFErrorRef error = NULL;
    SecKeyRef key = SecKeyCreateRandomKey((__bridge CFDictionaryRef)attributes, &error);
    if (error != NULL) CFRelease(error);
    Require(key != NULL, "the SDK's in-memory RSA-2048 generation must remain functional");
    return key;
}

static OSStatus Save(SecKeyRef key) {
    NSMutableDictionary *attributes = Query();
    attributes[(__bridge id)kSecValueRef] = (__bridge id)key;
    attributes[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    return SecItemAdd((__bridge CFDictionaryRef)attributes, NULL);
}

static OSStatus Load(CFTypeRef *result) {
    NSMutableDictionary *query = Query();
    query[(__bridge id)kSecReturnRef] = @YES;
    return SecItemCopyMatching((__bridge CFDictionaryRef)query, result);
}

static NSData *PublicDigest(SecKeyRef key) {
    Require(CFGetTypeID(key) == SecKeyGetTypeID(), "ReturnRef must return a SecKey object");
    SecKeyRef publicKey = SecKeyCopyPublicKey(key);
    Require(publicKey != NULL, "the original public key must be derivable");
    CFErrorRef error = NULL;
    CFDataRef data = SecKeyCopyExternalRepresentation(publicKey, &error);
    if (error != NULL) CFRelease(error);
    Require(data != NULL, "the public representation must be available");
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(CFDataGetBytePtr(data), (CC_LONG)CFDataGetLength(data), hash);
    NSData *digest = [NSData dataWithBytes:hash length:sizeof(hash)];
    CFRelease(data); CFRelease(publicKey);
    return digest;
}

static void CryptoRoundTrip(SecKeyRef key) {
    SecKeyRef publicKey = SecKeyCopyPublicKey(key);
    Require(publicKey != NULL, "the loaded RSA private key must retain its public key");
    unsigned char bytes[32];
    Require(SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) == errSecSuccess, "random test bytes must be generated");
    NSData *plaintext = [NSData dataWithBytes:bytes length:sizeof(bytes)];
    CFErrorRef error = NULL;
    CFDataRef encrypted = SecKeyCreateEncryptedData(publicKey, kSecKeyAlgorithmRSAEncryptionOAEPSHA1,
        (__bridge CFDataRef)plaintext, &error);
    if (error != NULL) CFRelease(error);
    Require(encrypted != NULL, "the original RSA OAEP-SHA1 algorithm must encrypt");
    error = NULL;
    CFDataRef decrypted = SecKeyCreateDecryptedData(key, kSecKeyAlgorithmRSAEncryptionOAEPSHA1, encrypted, &error);
    if (error != NULL) CFRelease(error);
    Require(decrypted != NULL && [(__bridge NSData *)decrypted isEqualToData:plaintext], "the original key must decrypt the same random bytes");
    CFRelease(decrypted); CFRelease(encrypted); CFRelease(publicKey);
}

static void LegacyFunctions(void) {
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
    Require(security != NULL, "Security must be available");
    TestAdd = (PCTestAdd)dlsym(security, "SecKeychainAddGenericPassword");
    TestFind = (PCTestFind)dlsym(security, "SecKeychainFindGenericPassword");
    TestDelete = (PCTestDelete)dlsym(security, "SecKeychainItemDelete");
    TestFree = (PCTestFree)dlsym(security, "SecKeychainItemFreeContent");
    Require(TestAdd && TestFind && TestDelete && TestFree, "legacy test verification functions must exist");
}

static NSData *VerificationService(void) {
    return [[@PC_LIVE_KEYCHAIN_TEST_SERVICE stringByAppendingString:@".verification"] dataUsingEncoding:NSUTF8StringEncoding];
}

static void StoreDigest(NSData *digest) {
    NSData *service = VerificationService();
    Require(TestAdd(NULL, (UInt32)service.length, service.bytes, 6, "digest", (UInt32)digest.length, digest.bytes, NULL) == errSecSuccess,
            "the public digest must be stored in its own encrypted verification item");
}

static NSData *ReadDigest(void) {
    NSData *service = VerificationService();
    UInt32 length = 0; void *bytes = NULL;
    OSStatus status = TestFind(NULL, (UInt32)service.length, service.bytes, 6, "digest", &length, &bytes, NULL);
    NSData *result = status == errSecSuccess ? [NSData dataWithBytes:bytes length:length] : nil;
    if (bytes != NULL) TestFree(NULL, bytes);
    return result;
}

static void Cleanup(void) {
    SecItemDelete((__bridge CFDictionaryRef)Query());
    NSData *service = VerificationService(); CFTypeRef item = NULL;
    OSStatus status = TestFind(NULL, (UInt32)service.length, service.bytes, 6, "digest", NULL, NULL, &item);
    if (status == errSecSuccess) TestDelete(item);
    if (item != NULL) CFRelease(item);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        Require(argc == 2, "expected test mode");
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        LegacyFunctions();
        if ([mode isEqualToString:@"cleanup"]) { Cleanup(); return 0; }
        if ([mode isEqualToString:@"foreign"]) {
            SecKeyRef key = NewKey();
            Require(Save(key) == errSecMissingEntitlement, "another bundle must keep the original Add error");
            CFTypeRef loaded = NULL;
            Require(Load(&loaded) != errSecSuccess && loaded == NULL, "another bundle must not load compatibility data");
            CFRelease(key);
            puts("PASS: another bundle is untouched");
            return 0;
        }
        if ([mode isEqualToString:@"produce"]) {
            Cleanup();
            SecKeyRef key = NewKey();
            NSData *digest = PublicDigest(key);
            Require(Save(key) == errSecSuccess, "the exact SDK Add shape must reach the compatibility backend");
            SecKeyRef otherKey = NewKey();
            Require(Save(otherKey) == errSecDuplicateItem, "duplicate Add must not overwrite the existing RSA key");
            CFRelease(otherKey);
            CFTypeRef loaded = NULL;
            Require(Load(&loaded) == errSecSuccess && loaded != NULL, "the exact SDK ReturnRef query must succeed");
            Require([PublicDigest((SecKeyRef)loaded) isEqualToData:digest], "the loaded public fingerprint must match the SDK-generated key");
            CryptoRoundTrip((SecKeyRef)loaded);
            CFRelease(loaded); // The hook transfers SecKeyCreateWithData's +1.
            Require(Load(NULL) == errSecSuccess, "ReturnRef with a NULL result must support an existence check");
            StoreDigest(digest);
            CFRelease(key);
            puts("PASS: separate-image interpose, exact SDK Add/ReturnRef, duplicate preservation, OAEP-SHA1");
        } else if ([mode isEqualToString:@"consume"]) {
            NSData *digest = ReadDigest();
            Require(digest.length == CC_SHA256_DIGEST_LENGTH, "the encrypted expected fingerprint must survive a process boundary");
            CFTypeRef loaded = NULL;
            Require(Load(&loaded) == errSecSuccess && loaded != NULL, "a new process must recover the RSA key");
            Require([PublicDigest((SecKeyRef)loaded) isEqualToData:digest], "the public fingerprint must remain identical across processes");
            CryptoRoundTrip((SecKeyRef)loaded);
            CFRelease(loaded);
            NSMutableDictionary *unsupported = Query();
            unsupported[(__bridge id)kSecReturnData] = @YES;
            CFTypeRef data = NULL;
            Require(SecItemCopyMatching((__bridge CFDictionaryRef)unsupported, &data) != errSecSuccess, "ReturnData is outside the whitelist");
            if (data != NULL) CFRelease(data);
            unsupported = Query();
            unsupported[(__bridge id)kSecReturnRef] = @YES;
            unsupported[(__bridge id)kSecAttrAccessGroup] = @"io.playcover.LiveKeychainTests.UnrelatedGroup";
            Require(SecItemCopyMatching((__bridge CFDictionaryRef)unsupported, NULL) != errSecSuccess, "access-group queries are outside the whitelist");
            unsupported = Query();
            unsupported[(__bridge id)kSecAttrApplicationTag] = [[@PC_LIVE_KEYCHAIN_TEST_TAG stringByAppendingString:@".other"] dataUsingEncoding:NSUTF8StringEncoding];
            unsupported[(__bridge id)kSecReturnRef] = @YES;
            Require(SecItemCopyMatching((__bridge CFDictionaryRef)unsupported, NULL) != errSecSuccess, "another tag must not return the compatibility key");
            Require(SecItemDelete((__bridge CFDictionaryRef)Query()) == errSecSuccess, "the exact SDK Delete shape must delete its key");
            loaded = NULL;
            Require(Load(&loaded) == errSecItemNotFound && loaded == NULL, "a deleted key must not reappear");
            Require(SecItemDelete((__bridge CFDictionaryRef)Query()) == errSecItemNotFound, "a repeated Delete must retain item-not-found semantics");
            Cleanup();
            puts("PASS: cross-process identity, SecKey type/+1 ownership, crypto, strict query/tag scope, Delete/not-found, cleanup");
        } else {
            Require(NO, "unknown test mode");
        }
    }
    return 0;
}
