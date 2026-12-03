// SPDX-License-Identifier: GPL-3.0-or-later
// Synthetic, deliberately unsigned fixtures. No real ticket, secret or HMAC.
#import "ClapperAuthTicketInspector.h"
#import <zlib.h>
#import <math.h>
#import <stdio.h>

static const NSTimeInterval PCAuthNow = 1700000000;
static NSString *const PCAuthUser = @"FIXTURE_USER_PRIVATE_SENTINEL";
static NSString *const PCAuthRoom = @"FIXTURE_ROOM_PRIVATE_SENTINEL";
static NSUInteger PCAuthChecks;

static void PCAuthRequire(BOOL condition, const char *label) {
    PCAuthChecks++;
    if (!condition) { fprintf(stderr, "FAIL: %s\n", label); exit(1); }
}

static NSSet *PCAuthKeys(void) {
    return [NSSet setWithArray:@[@"format", @"parseStatus", @"signatureCheck", @"privateMapRequested", @"role", @"scene",
        @"identityKnown", @"sdkAppIdMatch", @"userMatch", @"timeKnown", @"expired", @"futureIssued", @"remainingClamped", @"remainingSeconds",
        @"privateMapStatus", @"privateIdentityKnown", @"privateSdkAppIdMatch", @"privateUserMatch", @"roomInputMode", @"roomClaimMode",
        @"roomMatchKnown", @"roomMatch", @"privateTimeKnown", @"privateExpired", @"privateRemainingClamped", @"privateRemainingSeconds",
        @"privilegesKnown", @"canEnter", @"canReceiveAudio", @"canReceiveVideo", @"canSendAudio", @"canSendVideo"]];
}

static void PCAuthSafeSummary(NSDictionary *summary) {
    PCAuthRequire([summary isKindOfClass:NSDictionary.class], "summary dictionary");
    PCAuthRequire([[NSSet setWithArray:summary.allKeys] isEqual:PCAuthKeys()], "fixed schema only");
    NSDictionary *enums = @{
        @"format": @[@"unknown", @"tls2"],
        @"parseStatus": @[@"empty", @"unknown", @"malformed", @"over_limit", @"parsed"],
        @"signatureCheck": @[@"not_performed"],
        @"role": @[@"anchor", @"audience", @"other"],
        @"scene": @[@"video_call", @"live", @"audio_call", @"voice_chat", @"other"],
        @"privateMapStatus": @[@"not_requested", @"absent", @"unknown", @"malformed", @"over_limit", @"parsed"],
        @"roomInputMode": @[@"numeric", @"string", @"ambiguous", @"missing"],
        @"roomClaimMode": @[@"numeric", @"string", @"unknown"]
    };
    for (NSString *key in PCAuthKeys()) {
        id value = summary[key];
        if (enums[key] != nil) {
            PCAuthRequire([enums[key] containsObject:value], "fixed enum only");
        } else {
            PCAuthRequire([value isKindOfClass:NSNumber.class], "scalar summary only");
            double number = [value doubleValue];
            PCAuthRequire(isfinite(number), "finite summary number");
            if ([key isEqualToString:@"remainingSeconds"] || [key isEqualToString:@"privateRemainingSeconds"])
                PCAuthRequire(fabs(number) <= 365.0 * 86400.0, "relative seconds clamped");
            else PCAuthRequire(number == 0 || number == 1, "boolean summary only");
        }
    }
    NSData *serialized = [NSJSONSerialization dataWithJSONObject:summary options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:serialized encoding:NSUTF8StringEncoding];
    for (NSString *sentinel in @[PCAuthUser, PCAuthRoom, @"UNRECOGNIZED_PRIVATE_FIELD_SENTINEL", @"SYNTHETIC_NOT_A_SIGNATURE"])
        PCAuthRequire([text rangeOfString:sentinel].location == NSNotFound, "private fixture redacted");
}

static NSDictionary *PCAuthInspect(NSString *ticket, uint32_t app, NSString *user, uint32_t room,
                                   NSString *stringRoom, NSInteger role, NSInteger scene, NSTimeInterval now, BOOL privateMap) {
    NSDictionary *summary = PCAuthTicketSummary(ticket, app, user, room, stringRoom, role, scene, now, privateMap);
    PCAuthSafeSummary(summary);
    return summary;
}

static NSData *PCAuthDeflate(NSData *source) {
    uLongf capacity = compressBound((uLong)source.length);
    NSMutableData *compressed = [NSMutableData dataWithLength:capacity];
    int status = compress2(compressed.mutableBytes, &capacity, source.bytes, (uLong)source.length, Z_BEST_SPEED);
    PCAuthRequire(status == Z_OK, "synthetic compression");
    compressed.length = capacity;
    return compressed;
}

static NSString *PCAuthCustomBase64(NSData *source) {
    NSString *result = [source base64EncodedStringWithOptions:0];
    result = [result stringByReplacingOccurrencesOfString:@"+" withString:@"*"];
    result = [result stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    return [result stringByReplacingOccurrencesOfString:@"=" withString:@"_"];
}

static NSMutableDictionary *PCAuthClaims(void) {
    return [@{@"TLS.ver":@"2.0", @"TLS.identifier":PCAuthUser, @"TLS.sdkappid":@1234,
        @"TLS.time":@(PCAuthNow - 10), @"TLS.expire":@3600, @"TLS.sig":@"SYNTHETIC_NOT_A_SIGNATURE",
        @"unrecognized":@"UNRECOGNIZED_PRIVATE_FIELD_SENTINEL"} mutableCopy];
}

static NSString *PCAuthTicket(NSDictionary *claims) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:claims options:NSJSONWritingSortedKeys error:NULL];
    PCAuthRequire(json != nil, "synthetic JSON serialization");
    return PCAuthCustomBase64(PCAuthDeflate(json));
}

static void PCAuthAppend16(NSMutableData *data, uint16_t value) {
    uint8_t bytes[] = {(uint8_t)(value >> 8), (uint8_t)value}; [data appendBytes:bytes length:sizeof(bytes)];
}
static void PCAuthAppend32(NSMutableData *data, uint32_t value) {
    uint8_t bytes[] = {(uint8_t)(value >> 24), (uint8_t)(value >> 16), (uint8_t)(value >> 8), (uint8_t)value};
    [data appendBytes:bytes length:sizeof(bytes)];
}
static NSMutableData *PCAuthUserbuf(uint8_t version, NSData *user, uint32_t app, uint32_t room,
                                    uint32_t expiry, uint32_t permissions, NSData *stringRoom) {
    NSMutableData *data = [NSMutableData dataWithBytes:&version length:1];
    PCAuthAppend16(data, (uint16_t)user.length); [data appendData:user];
    PCAuthAppend32(data, app); PCAuthAppend32(data, room); PCAuthAppend32(data, expiry);
    PCAuthAppend32(data, permissions); PCAuthAppend32(data, 0);
    if (version == 1) { PCAuthAppend16(data, (uint16_t)stringRoom.length); [data appendData:stringRoom]; }
    return data;
}
static NSString *PCAuthPrivateTicket(NSData *userbuf) {
    NSMutableDictionary *claims = PCAuthClaims(); claims[@"TLS.userbuf"] = [userbuf base64EncodedStringWithOptions:0];
    return PCAuthTicket(claims);
}
static NSDictionary *PCAuthDefault(NSString *ticket, BOOL privateMap) {
    return PCAuthInspect(ticket, 1234, PCAuthUser, 77, nil, 21, 1, PCAuthNow, privateMap);
}
static void PCAuthNotParsed(NSString *ticket, const char *label) {
    NSDictionary *summary = PCAuthDefault(ticket, NO);
    PCAuthRequire(![summary[@"parseStatus"] isEqual:@"parsed"], label);
    PCAuthRequire(![summary[@"identityKnown"] boolValue] && ![summary[@"timeKnown"] boolValue], "failed parse has no claims");
}

static void PCAuthTestOuter(void) {
    NSString *valid = PCAuthTicket(PCAuthClaims());
    NSDictionary *s = PCAuthDefault(valid, NO);
    PCAuthRequire([s[@"format"] isEqual:@"tls2"] && [s[@"parseStatus"] isEqual:@"parsed"], "TLS2 parsed");
    PCAuthRequire([s[@"identityKnown"] boolValue] && [s[@"sdkAppIdMatch"] boolValue] && [s[@"userMatch"] boolValue], "TLS identity parity");
    PCAuthRequire([s[@"timeKnown"] boolValue] && [s[@"remainingSeconds"] longLongValue] == 3590 && ![s[@"expired"] boolValue], "outer expiry duration");
    PCAuthRequire([s[@"role"] isEqual:@"audience"] && [s[@"scene"] isEqual:@"live"], "audience live enums");
    PCAuthRequire([s[@"privateMapStatus"] isEqual:@"not_requested"], "user signature does not request userbuf");
    s = PCAuthInspect(valid, 4321, @"DIFFERENT_USER", 77, nil, 20, 0, PCAuthNow, NO);
    PCAuthRequire([s[@"identityKnown"] boolValue] && ![s[@"sdkAppIdMatch"] boolValue] && ![s[@"userMatch"] boolValue], "identity mismatch explicit");
    PCAuthRequire([s[@"role"] isEqual:@"anchor"] && [s[@"scene"] isEqual:@"video_call"], "anchor scene enums");
    s = PCAuthInspect(valid, 1234, PCAuthUser, 77, nil, -1, 2, PCAuthNow, NO);
    PCAuthRequire([s[@"role"] isEqual:@"other"] && [s[@"scene"] isEqual:@"audio_call"], "other role audio call");
    s = PCAuthInspect(valid, 1234, PCAuthUser, 77, nil, 21, 3, PCAuthNow, NO);
    PCAuthRequire([s[@"scene"] isEqual:@"voice_chat"], "voice chat enum");
    s = PCAuthInspect(valid, 1234, PCAuthUser, 77, nil, 21, 99, PCAuthNow, NO);
    PCAuthRequire([s[@"scene"] isEqual:@"other"], "unknown scene enum");
    s = PCAuthDefault(nil, NO); PCAuthRequire([s[@"parseStatus"] isEqual:@"empty"], "nil ticket");
    s = PCAuthDefault(@"", NO); PCAuthRequire([s[@"parseStatus"] isEqual:@"empty"], "empty ticket");
    PCAuthNotParsed(@"OPAQUE_NOT_A_TICKET", "opaque token not authenticated");
    PCAuthNotParsed(@"!!!!", "invalid alphabet rejected");
    NSMutableDictionary *claims = PCAuthClaims(); claims[@"TLS.ver"] = @"9.0";
    PCAuthNotParsed(PCAuthTicket(claims), "unknown version not parsed");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @(PCAuthNow - 100); claims[@"TLS.expire"] = @10;
    s = PCAuthDefault(PCAuthTicket(claims), NO);
    PCAuthRequire([s[@"expired"] boolValue] && [s[@"remainingSeconds"] longLongValue] == -90, "expired ticket");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @(PCAuthNow + 3600);
    s = PCAuthDefault(PCAuthTicket(claims), NO); PCAuthRequire([s[@"futureIssued"] boolValue], "future issued ticket");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @0; claims[@"TLS.expire"] = @1;
    s = PCAuthDefault(PCAuthTicket(claims), NO);
    PCAuthRequire([s[@"remainingClamped"] boolValue] && [s[@"remainingSeconds"] longLongValue] == -31536000, "past year clamp");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @(PCAuthNow + 2 * 31536000.0);
    s = PCAuthDefault(PCAuthTicket(claims), NO);
    PCAuthRequire([s[@"remainingClamped"] boolValue] && [s[@"remainingSeconds"] longLongValue] == 31536000, "future year clamp");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @((unsigned long long)UINT64_MAX); claims[@"TLS.expire"] = @2;
    s = PCAuthDefault(PCAuthTicket(claims), NO); PCAuthRequire(![s[@"timeKnown"] boolValue], "expiry overflow unknown");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @((long long)INT64_MAX - 10); claims[@"TLS.expire"] = @20;
    s = PCAuthDefault(PCAuthTicket(claims), NO); PCAuthRequire(![s[@"timeKnown"] boolValue], "expiry addition overflow unknown");
    claims = PCAuthClaims(); claims[@"TLS.time"] = @YES;
    s = PCAuthDefault(PCAuthTicket(claims), NO); PCAuthRequire(![s[@"timeKnown"] boolValue], "boolean is not timestamp");
    claims = PCAuthClaims(); claims[@"TLS.sdkappid"] = @YES;
    s = PCAuthInspect(PCAuthTicket(claims), 1, PCAuthUser, 77, nil, 21, 1, PCAuthNow, NO);
    PCAuthRequire(![s[@"identityKnown"] boolValue], "boolean is not sdk app id");
    s = PCAuthInspect(valid, 1234, PCAuthUser, 77, nil, 21, 1, NAN, NO);
    PCAuthRequire(![s[@"timeKnown"] boolValue], "nonfinite clock rejected");
    NSMutableString *ticket = [valid mutableCopy], *user = [PCAuthUser mutableCopy], *room = [PCAuthRoom mutableCopy];
    NSString *ticketBefore = [ticket copy], *userBefore = [user copy], *roomBefore = [room copy];
    (void)PCAuthInspect(ticket, 1234, user, 0, room, 21, 1, PCAuthNow, NO);
    PCAuthRequire([ticket isEqual:ticketBefore] && [user isEqual:userBefore] && [room isEqual:roomBefore], "input arguments unchanged");
}

static void PCAuthTestPrivate(void) {
    NSData *user = [PCAuthUser dataUsingEncoding:NSUTF8StringEncoding], *room = [PCAuthRoom dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *buf = PCAuthUserbuf(0, user, 1234, 77, (uint32_t)PCAuthNow + 120, 42, nil);
    NSString *ticket = PCAuthPrivateTicket(buf);
    NSDictionary *s = PCAuthDefault(ticket, YES);
    PCAuthRequire([s[@"privateMapStatus"] isEqual:@"parsed"] && [s[@"privateIdentityKnown"] boolValue], "numeric userbuf parsed");
    PCAuthRequire([s[@"privateSdkAppIdMatch"] boolValue] && [s[@"privateUserMatch"] boolValue], "private identity parity");
    PCAuthRequire([s[@"roomInputMode"] isEqual:@"numeric"] && [s[@"roomClaimMode"] isEqual:@"numeric"] && [s[@"roomMatchKnown"] boolValue] && [s[@"roomMatch"] boolValue], "numeric room parity");
    PCAuthRequire([s[@"privateTimeKnown"] boolValue] && [s[@"privateRemainingSeconds"] longLongValue] == 120, "userbuf absolute expiry");
    PCAuthRequire([s[@"privilegesKnown"] boolValue] && [s[@"canEnter"] boolValue] && [s[@"canReceiveAudio"] boolValue] && [s[@"canReceiveVideo"] boolValue] && ![s[@"canSendAudio"] boolValue] && ![s[@"canSendVideo"] boolValue], "audience permission bits");
    const uint32_t permissionBits[] = {2, 8, 32, 4, 16};
    NSArray *permissionKeys = @[@"canEnter", @"canReceiveAudio", @"canReceiveVideo", @"canSendAudio", @"canSendVideo"];
    for (NSUInteger bit = 0; bit < 5; bit++) {
        NSData *oneBit = PCAuthUserbuf(0, user, 1234, 77, (uint32_t)PCAuthNow + 120, permissionBits[bit], nil);
        NSDictionary *oneSummary = PCAuthDefault(PCAuthPrivateTicket(oneBit), YES);
        PCAuthRequire([oneSummary[@"privilegesKnown"] boolValue], "individual permission parsed");
        for (NSUInteger key = 0; key < 5; key++)
            PCAuthRequire([oneSummary[permissionKeys[key]] boolValue] == (key == bit), "individual permission bit isolated");
    }
    s = PCAuthInspect(ticket, 1234, PCAuthUser, 78, nil, 21, 1, PCAuthNow, YES);
    PCAuthRequire([s[@"roomMatchKnown"] boolValue] && ![s[@"roomMatch"] boolValue], "numeric room mismatch");
    s = PCAuthInspect(ticket, 1234, PCAuthUser, 0, @"77", 21, 1, PCAuthNow, YES);
    PCAuthRequire(![s[@"roomMatch"] boolValue], "numeric and string rooms distinct");
    s = PCAuthInspect(ticket, 1234, PCAuthUser, 77, PCAuthRoom, 21, 1, PCAuthNow, YES);
    PCAuthRequire([s[@"roomInputMode"] isEqual:@"ambiguous"] && ![s[@"roomMatchKnown"] boolValue], "both SDK room modes ambiguous");
    s = PCAuthInspect(ticket, 1234, PCAuthUser, 0, nil, 21, 1, PCAuthNow, YES);
    PCAuthRequire([s[@"roomInputMode"] isEqual:@"missing"] && ![s[@"roomMatchKnown"] boolValue], "missing SDK room unknown");
    buf = PCAuthUserbuf(1, user, 1234, 0, (uint32_t)PCAuthNow - 5, 255, room);
    ticket = PCAuthPrivateTicket(buf);
    s = PCAuthInspect(ticket, 1234, PCAuthUser, 0, PCAuthRoom, 20, 1, PCAuthNow, YES);
    PCAuthRequire([s[@"privateMapStatus"] isEqual:@"parsed"] && [s[@"roomClaimMode"] isEqual:@"string"] && [s[@"roomMatch"] boolValue], "string room parity");
    PCAuthRequire([s[@"privateExpired"] boolValue] && [s[@"privateRemainingSeconds"] longLongValue] == -5, "private expiry independent of outer");
    PCAuthRequire([s[@"canSendAudio"] boolValue] && [s[@"canSendVideo"] boolValue], "publish permission bits");
    buf = PCAuthUserbuf(0, [@"OTHER_USER" dataUsingEncoding:NSUTF8StringEncoding], 4321, 77, (uint32_t)PCAuthNow + 1, 0, nil);
    s = PCAuthDefault(PCAuthPrivateTicket(buf), YES);
    PCAuthRequire([s[@"privateIdentityKnown"] boolValue] && ![s[@"privateUserMatch"] boolValue] && ![s[@"privateSdkAppIdMatch"] boolValue], "private identity mismatch");
    PCAuthRequire([s[@"privilegesKnown"] boolValue] && ![s[@"canEnter"] boolValue] && ![s[@"canReceiveAudio"] boolValue] && ![s[@"canReceiveVideo"] boolValue], "zero privileges explicit");
    buf = PCAuthUserbuf(0, user, 1234, 77, 0, 42, nil);
    s = PCAuthDefault(PCAuthPrivateTicket(buf), YES);
    PCAuthRequire([s[@"privateRemainingClamped"] boolValue] && [s[@"privateRemainingSeconds"] longLongValue] == -31536000, "private past year clamp");
    buf = PCAuthUserbuf(0, user, 1234, 77, UINT32_MAX, 42, nil);
    s = PCAuthDefault(PCAuthPrivateTicket(buf), YES);
    PCAuthRequire([s[@"privateRemainingClamped"] boolValue] && [s[@"privateRemainingSeconds"] longLongValue] == 31536000, "private future year clamp");
    s = PCAuthDefault(PCAuthTicket(PCAuthClaims()), YES); PCAuthRequire([s[@"privateMapStatus"] isEqual:@"absent"], "missing userbuf explicit");
    s = PCAuthDefault(ticket, NO); PCAuthRequire([s[@"privateMapStatus"] isEqual:@"not_requested"] && ![s[@"privateIdentityKnown"] boolValue], "private parse opt out");
    NSMutableArray<NSData *> *bad = [NSMutableArray new];
    buf = PCAuthUserbuf(0, user, 1234, 77, (uint32_t)PCAuthNow, 42, nil);
    [bad addObject:[buf subdataWithRange:NSMakeRange(0, buf.length - 1)]];
    NSMutableData *trailing = [buf mutableCopy]; uint8_t byte = 0; [trailing appendBytes:&byte length:1]; [bad addObject:trailing];
    NSMutableData *badLength = [buf mutableCopy]; uint8_t *bytes = badLength.mutableBytes; bytes[1] = 0xff; bytes[2] = 0xff; [bad addObject:badLength];
    uint8_t invalidUTF8 = 0xff; [bad addObject:PCAuthUserbuf(0, [NSData dataWithBytes:&invalidUTF8 length:1], 1234, 77, (uint32_t)PCAuthNow, 42, nil)];
    [bad addObject:PCAuthUserbuf(1, user, 1234, 0, (uint32_t)PCAuthNow, 42, [NSData dataWithBytes:&invalidUTF8 length:1])];
    buf = PCAuthUserbuf(1, user, 1234, 0, (uint32_t)PCAuthNow, 42, room);
    [bad addObject:[buf subdataWithRange:NSMakeRange(0, buf.length - 1)]];
    for (NSData *malformed in bad) {
        s = PCAuthDefault(PCAuthPrivateTicket(malformed), YES);
        PCAuthRequire([s[@"privateMapStatus"] isEqual:@"malformed"] && ![s[@"privateIdentityKnown"] boolValue] && ![s[@"privilegesKnown"] boolValue], "malformed userbuf fully rejected");
    }
}

static void PCAuthTestBoundaries(void) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:PCAuthClaims() options:0 error:NULL];
    NSData *compressed = PCAuthDeflate(json);
    NSMutableData *trailing = [compressed mutableCopy]; uint8_t byte = 0; [trailing appendBytes:&byte length:1];
    PCAuthNotParsed(PCAuthCustomBase64(trailing), "zlib trailing bytes rejected");
    PCAuthNotParsed(PCAuthCustomBase64([compressed subdataWithRange:NSMakeRange(0, compressed.length - 1)]), "truncated zlib rejected");
    [trailing setData:compressed]; [trailing appendData:compressed];
    PCAuthNotParsed(PCAuthCustomBase64(trailing), "concatenated zlib streams rejected");
    uint8_t invalidUTF8[] = {0xff,0xfe,0xff};
    PCAuthNotParsed(PCAuthCustomBase64(PCAuthDeflate([NSData dataWithBytes:invalidUTF8 length:sizeof(invalidUTF8)])), "invalid JSON UTF8 rejected");
    NSMutableData *expanded = [NSMutableData dataWithLength:256 * 1024 + 1]; memset(expanded.mutableBytes, ' ', expanded.length);
    NSDictionary *s = PCAuthDefault(PCAuthCustomBase64(PCAuthDeflate(expanded)), NO);
    PCAuthRequire([s[@"parseStatus"] isEqual:@"over_limit"], "decoded output cap");
    NSMutableData *noise = [NSMutableData dataWithLength:80 * 1024]; uint8_t *bytes = noise.mutableBytes; uint32_t random = 0x8d12ab79;
    for (NSUInteger i = 0; i < noise.length; i++) { random ^= random << 13; random ^= random >> 17; random ^= random << 5; bytes[i] = (uint8_t)random; }
    NSData *overCompressed = PCAuthDeflate(noise); PCAuthRequire(overCompressed.length > 64 * 1024, "incompressible fixture cap premise");
    s = PCAuthDefault(PCAuthCustomBase64(overCompressed), NO);
    PCAuthRequire([s[@"parseStatus"] isEqual:@"over_limit"], "compressed input cap");
}

int main(void) {
    @autoreleasepool {
        @try { PCAuthTestOuter(); PCAuthTestPrivate(); PCAuthTestBoundaries(); }
        @catch (__unused NSException *exception) { fprintf(stderr, "FAIL: unexpected exception\n"); return 1; }
        printf("AuthTicketInspectorTests PASS (%lu checks)\n", (unsigned long)PCAuthChecks);
    }
    return 0;
}
