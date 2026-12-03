// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperAuthTicketInspector.h"
#import <CoreFoundation/CoreFoundation.h>
#import <zlib.h>
#import <math.h>
#import <limits.h>
#import <string.h>

typedef NS_ENUM(uint8_t, PCAuthDecodeResult) { PCAuthDecodeOK, PCAuthDecodeUnknown, PCAuthDecodeOverLimit };
static const NSUInteger PCAuthCompressedLimit = 64 * 1024;
static const NSUInteger PCAuthDecodedLimit = 256 * 1024;
static const int64_t PCAuthMaximumRemaining = 365 * 24 * 60 * 60;

static void PCAuthClear(NSMutableData *data) {
    volatile uint8_t *bytes = data.mutableBytes;
    for (NSUInteger index = 0; index < data.length; index++) bytes[index] = 0;
}

static int PCAuthBase64Digit(unichar character, BOOL custom) {
    if (character >= 'A' && character <= 'Z') return character - 'A';
    if (character >= 'a' && character <= 'z') return character - 'a' + 26;
    if (character >= '0' && character <= '9') return character - '0' + 52;
    if (character == (custom ? '*' : '+')) return 62;
    if (character == (custom ? '-' : '/')) return 63;
    return -1;
}

// Tencent's outer alphabet is * - _ rather than RFC 4648 base64url. Padding
// must be final and canonical; TLS.userbuf instead uses normal padded Base64.
static PCAuthDecodeResult PCAuthDecodeBase64(NSString *string, BOOL custom, NSUInteger maximum,
                                             NSMutableData **result) {
    if (![string isKindOfClass:NSString.class] || string.length == 0 || string.length % 4 != 0)
        return PCAuthDecodeUnknown;
    NSUInteger length = string.length;
    if (length / 4 > (maximum + 2) / 3) return PCAuthDecodeOverLimit;
    NSMutableData *output = [NSMutableData dataWithLength:(length / 4) * 3];
    uint8_t *bytes = output.mutableBytes;
    NSUInteger written = 0;
    unichar padding = custom ? '_' : '=';
    for (NSUInteger index = 0; index < length; index += 4) {
        unichar third = [string characterAtIndex:index + 2], fourth = [string characterAtIndex:index + 3];
        int a = PCAuthBase64Digit([string characterAtIndex:index], custom);
        int b = PCAuthBase64Digit([string characterAtIndex:index + 1], custom);
        int c = third == padding ? 0 : PCAuthBase64Digit(third, custom);
        int d = fourth == padding ? 0 : PCAuthBase64Digit(fourth, custom);
        BOOL twoPadding = third == padding, onePadding = fourth == padding;
        if (a < 0 || b < 0 || c < 0 || d < 0 || (twoPadding && !onePadding) ||
            ((twoPadding || onePadding) && index + 4 != length) ||
            (twoPadding && (b & 15) != 0) || (!twoPadding && onePadding && (c & 3) != 0)) {
            PCAuthClear(output);
            return PCAuthDecodeUnknown;
        }
        bytes[written++] = (uint8_t)((a << 2) | (b >> 4));
        if (!twoPadding) bytes[written++] = (uint8_t)((b << 4) | (c >> 2));
        if (!onePadding) bytes[written++] = (uint8_t)((c << 6) | d);
    }
    if (written > maximum) { PCAuthClear(output); return PCAuthDecodeOverLimit; }
    [output setLength:written];
    *result = output;
    return PCAuthDecodeOK;
}

static NSString *PCAuthInflate(NSMutableData *compressed, NSMutableData **result) {
    NSMutableData *output = [NSMutableData dataWithLength:PCAuthDecodedLimit + 1];
    z_stream stream = {0};
    stream.next_in = compressed.mutableBytes;
    stream.avail_in = (uInt)compressed.length;
    stream.next_out = output.mutableBytes;
    stream.avail_out = (uInt)output.length;
    if (inflateInit(&stream) != Z_OK) { PCAuthClear(output); return @"unknown"; }
    int status = inflate(&stream, Z_FINISH);
    BOOL overLimit = stream.total_out > PCAuthDecodedLimit;
    BOOL complete = status == Z_STREAM_END && stream.avail_in == 0;
    NSUInteger length = stream.total_out;
    inflateEnd(&stream);
    if (overLimit || !complete) {
        PCAuthClear(output);
        return overLimit ? @"over_limit" : @"unknown";
    }
    [output setLength:length];
    *result = output;
    return @"parsed";
}

// The JSON decoder supplies Foundation numbers. Parse their exact decimal
// representation instead of rounding large integer claims through double.
static BOOL PCAuthUnsigned(id value, uint64_t *result) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return NO;
    NSString *decimal = [(NSNumber *)value stringValue];
    if (decimal.length == 0 || decimal.length > 20) return NO;
    uint64_t parsed = 0;
    for (NSUInteger index = 0; index < decimal.length; index++) {
        unichar digit = [decimal characterAtIndex:index];
        if (digit < '0' || digit > '9' || parsed > (UINT64_MAX - (digit - '0')) / 10) return NO;
        parsed = parsed * 10 + (digit - '0');
    }
    *result = parsed;
    return YES;
}

static void PCAuthSetRemaining(NSMutableDictionary *summary, uint64_t deadline, NSTimeInterval now, BOOL privateMap) {
    if (!isfinite(now)) return;
    long double remaining = (long double)deadline - (long double)now;
    BOOL clamped = remaining > PCAuthMaximumRemaining || remaining < -PCAuthMaximumRemaining;
    remaining = fmaxl(-PCAuthMaximumRemaining, fminl(PCAuthMaximumRemaining, remaining));
    summary[privateMap ? @"privateTimeKnown" : @"timeKnown"] = @YES;
    summary[privateMap ? @"privateExpired" : @"expired"] = @((long double)now >= (long double)deadline);
    summary[privateMap ? @"privateRemainingClamped" : @"remainingClamped"] = @(clamped);
    summary[privateMap ? @"privateRemainingSeconds" : @"remainingSeconds"] = @((int64_t)floorl(remaining));
}

typedef struct { const uint8_t *bytes; NSUInteger length, offset; } PCAuthBytes;
static BOOL PCAuthRead(PCAuthBytes *reader, NSUInteger length, const uint8_t **bytes) {
    if (reader->offset > reader->length || length > reader->length - reader->offset) return NO;
    *bytes = reader->bytes + reader->offset;
    reader->offset += length;
    return YES;
}
static BOOL PCAuthRead32(PCAuthBytes *reader, uint32_t *value) {
    const uint8_t *bytes;
    if (!PCAuthRead(reader, 4, &bytes)) return NO;
    *value = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | bytes[3];
    return YES;
}
static NSString *PCAuthReadString(PCAuthBytes *reader) {
    const uint8_t *lengthBytes, *bytes;
    if (!PCAuthRead(reader, 2, &lengthBytes)) return nil;
    NSUInteger length = ((NSUInteger)lengthBytes[0] << 8) | lengthBytes[1];
    if (length == 0 || !PCAuthRead(reader, length, &bytes)) return nil;
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

static BOOL PCAuthReadPrivate(NSMutableData *data, NSMutableDictionary *summary, uint32_t sdkAppId,
                              NSString *user, uint32_t numericRoom, NSString *stringRoom, NSTimeInterval now) {
    PCAuthBytes reader = {data.bytes, data.length, 0};
    const uint8_t *version;
    if (!PCAuthRead(&reader, 1, &version) || version[0] > 1) return NO;
    BOOL stringMode = version[0] == 1;
    NSString *claimUser = PCAuthReadString(&reader);
    uint32_t claimSdk, claimRoom, deadline, privileges, accountType;
    if (claimUser == nil || !PCAuthRead32(&reader, &claimSdk) || !PCAuthRead32(&reader, &claimRoom) ||
        !PCAuthRead32(&reader, &deadline) || !PCAuthRead32(&reader, &privileges) || !PCAuthRead32(&reader, &accountType)) return NO;
    // Account type is structurally consumed but is neither interpreted nor emitted.
    (void)accountType;
    NSString *claimStringRoom = stringMode ? PCAuthReadString(&reader) : nil;
    if ((stringMode && (claimRoom != 0 || claimStringRoom == nil)) || reader.offset != reader.length) return NO;
    summary[@"privateIdentityKnown"] = @([user isKindOfClass:NSString.class]);
    summary[@"privateSdkAppIdMatch"] = @(claimSdk == sdkAppId);
    summary[@"privateUserMatch"] = @([user isKindOfClass:NSString.class] && [claimUser isEqualToString:user]);
    summary[@"roomClaimMode"] = stringMode ? @"string" : @"numeric";
    NSString *inputMode = summary[@"roomInputMode"];
    if ([inputMode isEqualToString:@"numeric"] || [inputMode isEqualToString:@"string"]) {
        summary[@"roomMatchKnown"] = @YES;
        summary[@"roomMatch"] = @(stringMode ? ([inputMode isEqualToString:@"string"] && [claimStringRoom isEqualToString:stringRoom]) :
            ([inputMode isEqualToString:@"numeric"] && claimRoom == numericRoom));
    }
    PCAuthSetRemaining(summary, deadline, now, YES);
    summary[@"privilegesKnown"] = @YES;
    summary[@"canEnter"] = @((privileges & 2U) != 0);
    summary[@"canReceiveAudio"] = @((privileges & 8U) != 0);
    summary[@"canReceiveVideo"] = @((privileges & 32U) != 0);
    summary[@"canSendAudio"] = @((privileges & 4U) != 0);
    summary[@"canSendVideo"] = @((privileges & 16U) != 0);
    return YES;
}

NSDictionary<NSString *, id> *PCAuthTicketSummary(NSString *ticket, uint32_t sdkAppId, NSString *user,
    uint32_t numericRoom, NSString *stringRoom, NSInteger role, NSInteger scene, NSTimeInterval now, BOOL privateMap) {
    @autoreleasepool {
        BOOL hasStringRoom = [stringRoom isKindOfClass:NSString.class] && stringRoom.length != 0;
        NSMutableDictionary *summary = [@{
            @"format":@"unknown", @"parseStatus":@"unknown", @"signatureCheck":@"not_performed", @"privateMapRequested":@(privateMap),
            @"role":role == 20 ? @"anchor" : role == 21 ? @"audience" : @"other",
            @"scene":scene == 0 ? @"video_call" : scene == 1 ? @"live" : scene == 2 ? @"audio_call" : scene == 3 ? @"voice_chat" : @"other",
            @"identityKnown":@NO, @"sdkAppIdMatch":@NO, @"userMatch":@NO,
            @"timeKnown":@NO, @"expired":@NO, @"futureIssued":@NO, @"remainingClamped":@NO, @"remainingSeconds":@0,
            @"privateMapStatus":privateMap ? @"unknown" : @"not_requested",
            @"privateIdentityKnown":@NO, @"privateSdkAppIdMatch":@NO, @"privateUserMatch":@NO,
            @"roomInputMode":numericRoom != 0 ? (hasStringRoom ? @"ambiguous" : @"numeric") : (hasStringRoom ? @"string" : @"missing"),
            @"roomClaimMode":@"unknown", @"roomMatchKnown":@NO, @"roomMatch":@NO,
            @"privateTimeKnown":@NO, @"privateExpired":@NO, @"privateRemainingClamped":@NO, @"privateRemainingSeconds":@0,
            @"privilegesKnown":@NO, @"canEnter":@NO, @"canReceiveAudio":@NO, @"canReceiveVideo":@NO, @"canSendAudio":@NO, @"canSendVideo":@NO
        } mutableCopy];
        if (ticket == nil || ([ticket isKindOfClass:NSString.class] && ticket.length == 0)) {
            summary[@"parseStatus"] = @"empty";
            return [summary copy];
        }
        NSMutableData *compressed = nil, *decoded = nil, *userbuf = nil;
        @try {
            PCAuthDecodeResult base64 = PCAuthDecodeBase64(ticket, YES, PCAuthCompressedLimit, &compressed);
            if (base64 != PCAuthDecodeOK) {
                summary[@"parseStatus"] = base64 == PCAuthDecodeOverLimit ? @"over_limit" : @"unknown";
                return [summary copy];
            }
            NSString *inflated = PCAuthInflate(compressed, &decoded);
            if (![inflated isEqualToString:@"parsed"]) { summary[@"parseStatus"] = inflated; return [summary copy]; }
            id object = [NSJSONSerialization JSONObjectWithData:decoded options:0 error:NULL];
            if (![object isKindOfClass:NSDictionary.class]) { summary[@"parseStatus"] = @"malformed"; return [summary copy]; }
            NSDictionary *claims = object;
            if (![claims[@"TLS.ver"] isKindOfClass:NSString.class] || ![claims[@"TLS.ver"] isEqualToString:@"2.0"]) return [summary copy];
            summary[@"format"] = @"tls2";
            uint64_t claimSdk, issued, duration;
            id claimUser = claims[@"TLS.identifier"];
            if (!PCAuthUnsigned(claims[@"TLS.sdkappid"], &claimSdk) || claimSdk > UINT32_MAX ||
                ![claimUser isKindOfClass:NSString.class]) { summary[@"parseStatus"] = @"malformed"; return [summary copy]; }
            summary[@"parseStatus"] = @"parsed";
            if (privateMap) summary[@"privateMapStatus"] = @"absent";
            summary[@"identityKnown"] = @([user isKindOfClass:NSString.class]);
            summary[@"sdkAppIdMatch"] = @(claimSdk == sdkAppId);
            summary[@"userMatch"] = @([user isKindOfClass:NSString.class] && [claimUser isEqualToString:user]);
            if (PCAuthUnsigned(claims[@"TLS.time"], &issued) && PCAuthUnsigned(claims[@"TLS.expire"], &duration) &&
                issued <= INT64_MAX && duration <= INT64_MAX && issued <= (uint64_t)INT64_MAX - duration && isfinite(now)) {
                PCAuthSetRemaining(summary, issued + duration, now, NO);
                summary[@"futureIssued"] = @((long double)issued > (long double)now);
            }
            if (privateMap && claims[@"TLS.userbuf"] != nil) {
                PCAuthDecodeResult inner = PCAuthDecodeBase64(claims[@"TLS.userbuf"], NO, PCAuthDecodedLimit, &userbuf);
                if (inner != PCAuthDecodeOK) summary[@"privateMapStatus"] = inner == PCAuthDecodeOverLimit ? @"over_limit" : @"unknown";
                else summary[@"privateMapStatus"] = PCAuthReadPrivate(userbuf, summary, sdkAppId, user, numericRoom, stringRoom, now) ? @"parsed" : @"malformed";
            }
            return [summary copy];
        } @catch (__unused NSException *exception) {
            // Do not expose exception descriptions or opaque ticket contents.
            summary[@"parseStatus"] = @"malformed";
            return [summary copy];
        } @finally {
            PCAuthClear(compressed);
            PCAuthClear(decoded);
            PCAuthClear(userbuf);
        }
    }
}
