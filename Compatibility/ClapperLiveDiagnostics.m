// SPDX-License-Identifier: GPL-3.0-or-later
// Observe only known Live discovery responses, plus opt-in session responses.
// Capture API mode extracts only predefined scalar request metadata. Never log
// requests, payloads,
// URLs, headers, identifiers, response text, or individual array elements.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <math.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import "ClapperClientParameterSummary.h"

static const NSUInteger PCLiveMaximumBytes = 512 * 1024;
static char PCLiveTaskStateKey;

@interface PCLiveDiagnosticState : NSObject
@property(nonatomic, copy) NSString *endpoint;
@property(nonatomic, strong) NSMutableData *buffer;
@property(nonatomic) BOOL tooLarge;
@property(nonatomic, strong) NSDictionary *captureRequest;
@property(nonatomic) uint64_t captureSequence;
@end
@implementation PCLiveDiagnosticState
@end

@interface PCLiveDiagnosticHook : NSObject
@property(nonatomic, assign) Class target;
@property(nonatomic, assign) IMP dataOriginal;
@property(nonatomic, assign) IMP completionOriginal;
@end
@implementation PCLiveDiagnosticHook
@end

static NSMutableArray<PCLiveDiagnosticHook *> *PCLiveHooks;
static NSMutableArray *PCLiveObservers;
static NSInteger PCLiveLastLoggedHookCount = -1;
static atomic_uint_fast64_t PCLiveCaptureSequence;
static char PCLiveDispatchSeenKey;

static BOOL PCLiveSessionDiagnosticsEnabled(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverLiveSessionDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}

static BOOL PCLiveCaptureAPIDiagnosticsEnabled(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    id enabled = [bundle objectForInfoDictionaryKey:@"PlayCoverCaptureAPIDiagnostics"];
    return [bundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"] &&
        [@"14.6.1" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] &&
        [@"23404426" isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleVersion"]] &&
        [enabled isKindOfClass:NSNumber.class] && [enabled boolValue];
}

static NSString *PCLiveEndpointWithModes(NSURLRequest *request, BOOL sessionMode, BOOL captureMode) {
    NSString *method = request.HTTPMethod ?: @"GET";
    if (![method isEqualToString:@"GET"] && ![method isEqualToString:@"POST"]) return nil;
    NSString *path = request.URL.path;
    if (path.length == 0) return nil;
    // The verified native base URL ends in /api. Match its fixed prefix without
    // relaxing endpoint suffixes or exposing any host, query or path in logs.
    if ([path hasPrefix:@"/api/"]) path = [path substringFromIndex:4];
    if (![path hasSuffix:@"/"]) path = [path stringByAppendingString:@"/"];
    // These paths were verified in this Clapper binary. Recommendation APIs
    // select discovery entries; this observer never invokes them itself.
    NSDictionary *allowed = @{
        @"/v1/live_rec/follow_list/": @"FOLLOWED",
        @"/v1/appuser/live_follow_users/": @"FOLLOW_USERS",
        @"/v2/live/diamond/ranking/": @"RANKING",
        @"/v2/live/rec_check/": @"REC_CHECK",
        @"/v2/live/recommend_live_join/v2/": @"RECOMMEND",
        @"/v2/live/recommend_live_join/": @"RECOMMEND",
        @"/live/recommend_live_join/": @"RECOMMEND"
    };
    NSString *label = allowed[path];
    if (captureMode && ([request.URL.scheme isEqualToString:@"https"] || [request.URL.scheme isEqualToString:@"http"])) {
        NSDictionary *capture = @{
            @"/v2/live/screenshot/": @"CAPTURE_SCREENSHOT",
            @"/v2/live/update_screen_recording_state/": @"CAPTURE_POLICY_UPDATE",
            @"/v1/media/s3_presign/": @"CAPTURE_MEDIA_PRESIGN"
        };
        if (capture[path] != nil) return capture[path];
    }
    if (!sessionMode) return label;
    // Verified in this binary. Observe only responses of normal app requests;
    // never issue a request, inspect a request body or mutate a session.
    NSDictionary *sessions = @{
        @"/v2/live/join/": @"SESSION_JOIN_LEGACY",
        @"/v2/live/join/v2/": @"SESSION_JOIN",
        @"/v2/live/join_check/": @"SESSION_JOIN_CHECK",
        @"/v2/live/rec_check/": @"SESSION_REC_CHECK"
    };
    return sessions[path] ?: label;
}

static NSString *PCLiveEndpointWithSessionMode(NSURLRequest *request, BOOL sessionMode) {
    return PCLiveEndpointWithModes(request, sessionMode, NO);
}

static NSString *PCLiveEndpoint(NSURLRequest *request) {
    BOOL session = PCLiveSessionDiagnosticsEnabled();
    return PCLiveCaptureAPIDiagnosticsEnabled() ? PCLiveEndpointWithModes(request, session, YES) :
        PCLiveEndpointWithSessionMode(request, session);
}

static NSNumber *PCLiveNumber(id value, BOOL nonnegative) {
    if (![value isKindOfClass:NSNumber.class]) return nil;
    double number = [value doubleValue];
    if (!isfinite(number) || floor(number) != number || fabs(number) > INT32_MAX ||
        (nonnegative && number < 0)) return nil;
    return @((long long)number);
}

static NSString *PCLiveValueType(id value) {
    if (value == nil) return @"absent";
    if (value == NSNull.null) return @"null";
    if ([value isKindOfClass:NSString.class]) return @"string";
    if ([value isKindOfClass:NSArray.class]) return @"array";
    if ([value isKindOfClass:NSDictionary.class]) return @"object";
    if ([value isKindOfClass:NSNumber.class]) return @"number";
    return @"other";
}

static NSNumber *PCLiveRecordingPolicy(id object, NSUInteger depth) {
    if (depth > 3 || ![object isKindOfClass:NSDictionary.class]) return nil;
    NSNumber *value = PCLiveNumber(object[@"screen_recording_state"], YES);
    if (value != nil && value.integerValue <= 2) return value;
    for (NSString *key in @[@"data", @"room", @"live", @"live_info", @"live_detail", @"liveDetail"]) {
        NSNumber *nested = PCLiveRecordingPolicy(object[key], depth + 1);
        if (nested != nil) return nested;
    }
    return nil;
}

static void PCLiveKnownLists(NSDictionary *object, NSString *prefix, NSMutableDictionary *summary) {
    NSMutableDictionary *counts = summary[@"listCounts"];
    for (NSString *key in @[@"list", @"items", @"lives", @"live_list", @"results", @"records", @"users", @"rank_list", @"ranking", @"ranks"]) {
        id value = object[key];
        if ([value isKindOfClass:NSArray.class]) {
            NSString *label = prefix.length == 0 ? key : [prefix stringByAppendingFormat:@".%@", key];
            counts[label] = @([(NSArray *)value count]);
        }
    }
    for (NSString *key in @[@"hasMore", @"has_more", @"more"]) {
        NSNumber *number = PCLiveNumber(object[key], YES);
        if (number != nil && number.longLongValue <= 1) {
            summary[@"hasMore"] = @(number.boolValue);
            break;
        }
    }
    for (NSString *key in @[@"total", @"total_count", @"totalCount"]) {
        NSNumber *number = PCLiveNumber(object[key], YES);
        if (number != nil) {
            summary[@"total"] = number;
            break;
        }
    }
}

// Only this already-redacted dictionary reaches NSLog. Strings from response
// values (including JSON-wrapped JWTs) are classified, never copied or decoded.
static NSDictionary *PCLiveJSONSummary(NSData *data, BOOL tooLarge) {
    if (tooLarge || data.length > PCLiveMaximumBytes) return @{@"body": @"over_limit"};
    if (data.length == 0) return @{@"body": @"empty"};
    id json = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:NULL];
    NSMutableDictionary *summary = [@{@"body": @"json", @"rootType": PCLiveValueType(json),
                                     @"listCounts": [NSMutableDictionary new]} mutableCopy];
    if (json == nil) return @{@"body": @"non_json"};
    if (PCLiveCaptureAPIDiagnosticsEnabled()) {
        NSNumber *policy = PCLiveRecordingPolicy(json, 0);
        if (policy != nil) summary[@"screenRecordingState"] = policy;
    }
    if ([json isKindOfClass:NSArray.class]) {
        summary[@"listCounts"][@"root"] = @([(NSArray *)json count]);
    } else if ([json isKindOfClass:NSDictionary.class]) {
        NSDictionary *object = json;
        for (NSString *key in @[@"code", @"status"]) {
            NSNumber *number = PCLiveNumber(object[key], NO);
            if (number != nil) summary[key] = number;
        }
        PCLiveKnownLists(object, @"", summary);
        for (NSString *key in @[@"data", @"result", @"payload"]) {
            id value = object[key];
            summary[[key stringByAppendingString:@"Type"]] = PCLiveValueType(value);
            if ([value isKindOfClass:NSArray.class]) {
                summary[@"listCounts"][key] = @([(NSArray *)value count]);
            } else if ([value isKindOfClass:NSDictionary.class]) {
                PCLiveKnownLists(value, key, summary);
            }
        }
    }
    return summary;
}

static NSDictionary *PCLiveSessionSummary(NSData *data, BOOL tooLarge) {
    if (tooLarge || data.length > PCLiveMaximumBytes) return @{@"body": @"over_limit"};
    if (data.length == 0) return @{@"body": @"empty"};
    id json = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:NULL];
    if (json == nil) return @{@"body": @"non_json"};
    NSMutableDictionary *summary = [@{@"body": @"json", @"rootType": PCLiveValueType(json)} mutableCopy];
    if ([json isKindOfClass:NSDictionary.class]) {
        for (NSString *key in @[@"code", @"status"]) {
            NSNumber *number = PCLiveNumber(json[key], NO);
            if (number != nil) summary[key] = number;
        }
    }
    return summary;
}

static void PCLiveErrorMetadataString(NSString *value, NSMutableDictionary *summary) {
    if (value.length > 2048) return;
    NSDictionary *categories = @{
        @"captureMention": @[@"screenshot", @"screen record", @"recording", @"capture", @"captura", @"grabaci", @"录屏", @"截图"],
        @"signatureMention": @[@"signature", @"sign mismatch", @"bad sign", @"签名"],
        @"expiredMention": @[@"expired", @"expiration", @"timestamp", @"caduc", @"expir", @"过期"],
        @"authorizationMention": @[@"unauthor", @"authentication", @"token invalid", @"invalid token", @"login", @"登录"],
        @"permissionMention": @[@"forbid", @"denied", @"not allowed", @"disabled", @"permission", @"禁止", @"拒绝"],
        @"rateMention": @[@"too many", @"rate limit", @"throttl", @"频繁"],
        @"roomClosedMention": @[@"ended", @"closed", @"not found", @"finaliz", @"结束", @"不存在"],
        @"parameterMention": @[@"invalid parameter", @"parameter", @"required", @"missing"],
        @"deviceMention": @[@"unsupported device", @"device model", @"maccatalyst", @"emulator"],
        @"sessionMention": @[@"session", @"device id"],
        @"requestIntegrityMention": @[@"dg-token", @"dgw", @"encryption", @"decrypt"]
    };
    NSString *lower = value.lowercaseString;
    for (NSString *category in categories) {
        for (NSString *literal in categories[category]) {
            if ([lower rangeOfString:literal].location != NSNotFound) { summary[category] = @YES; break; }
        }
    }
}

// Root container depth is zero. Containers stop at depth two; their string
// leaves may be one edge further. Each array contributes at most 16 entries.
// Follow only named error fields, never arbitrary response field names.
static void PCLiveErrorMetadataObject(id object, NSUInteger depth, NSMutableDictionary *summary) {
    if ([object isKindOfClass:NSString.class]) {
        if (depth <= 3) PCLiveErrorMetadataString(object, summary);
        return;
    }
    if (depth > 2) return;
    if ([object isKindOfClass:NSArray.class]) {
        NSArray *array = object;
        for (NSUInteger index = 0; index < MIN(array.count, (NSUInteger)16); index++)
            PCLiveErrorMetadataObject(array[index], depth + 1, summary);
        return;
    }
    if (![object isKindOfClass:NSDictionary.class]) return;
    NSDictionary *dictionary = object;
    for (NSString *key in @[@"error_code", @"status_code", @"errcode", @"ret"]) {
        NSNumber *number = PCLiveNumber(dictionary[key], NO);
        if (number != nil) summary[key] = number;
    }
    NSDictionary *presence = @{@"non_field_errors":@"nonFieldErrorsPresent", @"errors":@"errorsPresent",
        @"error":@"errorPresent", @"data":@"dataPresent", @"message":@"messagePresent", @"msg":@"msgPresent"};
    for (NSString *key in presence) if (dictionary[key] != nil) summary[presence[key]] = @YES;
    for (NSString *key in @[@"message", @"msg", @"detail", @"error", @"reason", @"title", @"non_field_errors", @"errors", @"data"]) {
        id value = dictionary[key];
        // A raw data string can be an opaque/encrypted payload, not an error.
        if ([key isEqualToString:@"data"] && ![value isKindOfClass:NSDictionary.class] && ![value isKindOfClass:NSArray.class]) continue;
        PCLiveErrorMetadataObject(value, depth + 1, summary);
    }
}

static NSDictionary *PCLiveErrorMetadata(NSData *data, BOOL tooLarge) {
    if (tooLarge || data.length == 0 || data.length > PCLiveMaximumBytes) return @{};
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (json == nil) return @{};
    NSMutableDictionary *summary = [@{@"rootType":PCLiveValueType(json)} mutableCopy];
    if ([json isKindOfClass:NSDictionary.class] && json[@"encrypted"] != nil) {
        summary[@"encryptedPresent"] = @YES;
        summary[@"encryptedType"] = PCLiveValueType(json[@"encrypted"]);
    }
    PCLiveErrorMetadataObject(json, 0, summary);
    return summary;
}

static NSNumber *PCLiveCaptureSmallInteger(id value, NSUInteger maximum) {
    if ([value isKindOfClass:NSNumber.class]) {
        double number = [value doubleValue];
        return isfinite(number) && number >= 0 && number <= maximum && floor(number) == number ? @((NSUInteger)number) : nil;
    }
    if (![value isKindOfClass:NSString.class] || [value length] == 0 || [value length] > 2) return nil;
    NSUInteger number = 0;
    for (NSUInteger index = 0; index < [value length]; index++) {
        unichar character = [value characterAtIndex:index];
        if (character < '0' || character > '9') return nil;
        number = number * 10 + character - '0';
    }
    return number <= maximum ? @(number) : nil;
}

static NSDictionary *PCLiveCaptureQuerySummary(NSURL *url, NSString **format) {
    *format = @"empty";
    @try {
        NSString *absolute = url.absoluteString;
        if (absolute.length > 64 * 1024 || [absolute lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 64 * 1024) {
            *format = @"over_limit";
            return @{};
        }
        NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
        if (components.percentEncodedQuery.length == 0) return @{};
        NSArray<NSURLQueryItem *> *items = components.queryItems;
        if (items.count > 128) { *format = @"over_limit"; return @{}; }
        NSMutableDictionary *values = [NSMutableDictionary new];
        NSDictionary *limits = @{@"type": @2, @"intercepted": @1, @"screen_recording_state": @2,
            @"state": @2, @"screenshot_way": @1, @"role": @21, @"live_type": @32};
        for (NSURLQueryItem *item in items) {
            NSNumber *limit = limits[item.name];
            if (limit != nil) {
                NSNumber *number = PCLiveCaptureSmallInteger(item.value, limit.unsignedIntegerValue);
                if (number != nil) values[item.name] = number;
            } else if ([item.name isEqualToString:@"sign_type"] && item.value.length == 10 &&
                       [item.value isEqualToString:@"live_slice"]) {
                values[@"knownLiveSlice"] = @YES;
            }
        }
        *format = @"parsed";
        return values;
    } @catch (__unused NSException *exception) {
        *format = @"unavailable";
        return @{};
    }
}

static NSDictionary *PCLiveCaptureRequestSummary(NSURLRequest *request) {
    NSMutableDictionary *summary = [NSMutableDictionary new];
    @try {
        NSString *method = request.HTTPMethod ?: @"GET";
        summary[@"method"] = [method isEqualToString:@"GET"] ? @"GET" :
            ([method isEqualToString:@"POST"] ? @"POST" : @"OTHER");
        summary[@"client"] = PCClientParameterSummary(request,
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]);
        NSString *queryFormat = nil;
        summary[@"query"] = PCLiveCaptureQuerySummary(request.URL, &queryFormat);
        summary[@"queryFormat"] = queryFormat;
        NSDictionary *headers = request.allHTTPHeaderFields;
        NSUInteger candidates = 0, trueFlags = 0, unknown = 0, inspected = 0;
        for (id key in headers) {
            if (++inspected > 128) break;
            if (![key isKindOfClass:NSString.class] || [key length] > 128) continue;
            NSString *lower = [key lowercaseString];
            if ([lower rangeOfString:@"capture"].location == NSNotFound &&
                [lower rangeOfString:@"recording"].location == NSNotFound &&
                [lower rangeOfString:@"screen-record"].location == NSNotFound &&
                [lower rangeOfString:@"screen_record"].location == NSNotFound) continue;
            candidates++;
            NSNumber *flag = PCLiveCaptureSmallInteger(headers[key], 1);
            if (flag == nil) unknown++;
            else if (flag.boolValue) trueFlags++;
        }
        summary[@"captureHeaderCandidates"] = @(candidates);
        summary[@"captureHeaderTrueFlags"] = @(trueFlags);
        summary[@"captureHeaderUnknown"] = @(unknown);
        NSData *body = request.HTTPBody;
        if (body.length == 0) {
            summary[@"format"] = request.HTTPBodyStream != nil ? @"stream" : @"empty";
            return summary;
        }
        if (body.length > 64 * 1024) { summary[@"format"] = @"over_limit"; return summary; }
        id json = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
        NSDictionary *values = [json isKindOfClass:NSDictionary.class] ? json : nil;
        if (values != nil) summary[@"format"] = @"json";
        else {
            NSString *contentType = [request valueForHTTPHeaderField:@"Content-Type"];
            if (contentType != nil && [contentType.lowercaseString rangeOfString:@"application/x-www-form-urlencoded"].location != NSNotFound) {
                NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
                NSURLComponents *components = [NSURLComponents new];
                components.percentEncodedQuery = [text stringByReplacingOccurrencesOfString:@"+" withString:@"%20"];
                NSArray<NSURLQueryItem *> *items = components.queryItems;
                if (text != nil && items.count <= 128) {
                    NSMutableDictionary *form = [NSMutableDictionary new];
                    NSSet *keys = [NSSet setWithArray:@[@"type", @"intercepted", @"screen_recording_state", @"state", @"screenshot_way", @"role", @"live_type", @"sign_type"]];
                    for (NSURLQueryItem *item in items) if ([keys containsObject:item.name] && item.value != nil) form[item.name] = item.value;
                    values = form;
                    summary[@"format"] = @"form";
                }
            }
        }
        if (values == nil) { summary[@"format"] = @"opaque"; return summary; }
        id signType = values[@"sign_type"];
        if ([signType isKindOfClass:NSString.class] && [signType length] == 10 &&
            [signType isEqualToString:@"live_slice"]) summary[@"knownLiveSlice"] = @YES;
        NSDictionary *limits = @{@"type": @2, @"intercepted": @1, @"screen_recording_state": @2,
            @"state": @2, @"screenshot_way": @1, @"role": @21, @"live_type": @32};
        for (NSString *key in limits) {
            NSNumber *number = PCLiveCaptureSmallInteger(values[key], [limits[key] unsignedIntegerValue]);
            if (number != nil) summary[key] = number;
        }
    } @catch (__unused NSException *exception) {
        // Keep native networking intact even for malformed diagnostic inputs.
        return @{@"format": @"unavailable"};
    }
    return summary;
}

// A resume event is an observed dispatch boundary, not proof that a packet has
// left the process. Keep response selection and session-mode behavior separate.
static NSString *PCLiveDispatchEndpoint(NSURLRequest *request) {
    if (!PCLiveCaptureAPIDiagnosticsEnabled()) return nil;
    NSString *scheme = request.URL.scheme;
    if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) return nil;
    NSString *known = PCLiveEndpointWithModes(request, YES, YES);
    if (known != nil) return known;
    NSString *path = request.URL.path;
    if ([path hasPrefix:@"/api/"]) path = [path substringFromIndex:4];
    if ([path isEqualToString:@"/v2/bff/system/report"] || [path isEqualToString:@"/v2/bff/system/report/"])
        return @"ANALYTICS_SYSTEM_REPORT";
    for (NSString *prefix in @[@"/v1/live", @"/v2/live"]) {
        if ([path isEqualToString:prefix] || [path hasPrefix:[prefix stringByAppendingString:@"/"]])
            return @"OTHER_LIVE";
    }
    return nil;
}

typedef struct {
    Class target;
    IMP original, replacement;
    BOOL installed;
} PCLiveDispatchHook;
typedef struct PCLiveDispatchFrame {
    __unsafe_unretained id task;
    struct PCLiveDispatchFrame *previous;
} PCLiveDispatchFrame;
static _Thread_local PCLiveDispatchFrame *PCLiveDispatchActive;
static void PCLiveResumeTask(id, SEL);
static void PCLiveResumeLocalTask(id, SEL);
static PCLiveDispatchHook PCLiveDispatchHooks[2] = {
    {.replacement = (IMP)PCLiveResumeTask}, {.replacement = (IMP)PCLiveResumeLocalTask}
};
static NSInteger PCLiveDispatchLastHookCount = -1;
#if defined(PC_LIVE_DIAGNOSTICS_TEST)
static void (*PCLiveDispatchTestObserver)(id, uint64_t, NSString *, NSDictionary *);
#endif

static void PCLiveObserveDispatch(id object) {
    if (!PCLiveCaptureAPIDiagnosticsEnabled()) return;
    @autoreleasepool {
        @try {
            NSURLSessionTask *task = object;
            NSURLRequest *request = task.originalRequest ?: task.currentRequest;
            NSString *endpoint = PCLiveDispatchEndpoint(request);
            if (endpoint == nil) return;
            @synchronized(object) {
                if (objc_getAssociatedObject(object, &PCLiveDispatchSeenKey) != nil) return;
                NSDictionary *summary = PCLiveCaptureRequestSummary(request);
                uint64_t sequence = atomic_fetch_add_explicit(&PCLiveCaptureSequence, 1, memory_order_relaxed) + 1;
                objc_setAssociatedObject(object, &PCLiveDispatchSeenKey, @(sequence), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
#if defined(PC_LIVE_DIAGNOSTICS_TEST)
                if (PCLiveDispatchTestObserver != NULL) PCLiveDispatchTestObserver(object, sequence, endpoint, summary);
#endif
                NSData *safe = [NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingSortedKeys error:NULL];
                NSString *metadata = [[NSString alloc] initWithData:safe encoding:NSUTF8StringEncoding];
                os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API request-dispatched sequence=%{public}llu endpoint=%{public}@ request=%{public}@",
                    (unsigned long long)sequence, endpoint, metadata ?: @"{}");
            }
        } @catch (__unused NSException *exception) {
            // Diagnostic getters/serialization must never prevent native resume.
        }
    }
}

static void PCLiveForwardResume(NSUInteger index, id object, SEL selector) {
    BOOL nested = NO;
    for (PCLiveDispatchFrame *frame = PCLiveDispatchActive; frame != NULL; frame = frame->previous) {
        if (frame->task == object) { nested = YES; break; }
    }
    PCLiveDispatchFrame frame = {object, PCLiveDispatchActive};
    PCLiveDispatchActive = &frame;
    @try {
        if (!nested) PCLiveObserveDispatch(object);
        ((void (*)(id, SEL))PCLiveDispatchHooks[index].original)(object, selector);
    } @finally {
        PCLiveDispatchActive = frame.previous;
    }
}
static void PCLiveResumeTask(id object, SEL selector) { PCLiveForwardResume(0, object, selector); }
static void PCLiveResumeLocalTask(id object, SEL selector) { PCLiveForwardResume(1, object, selector); }

static Method PCLiveDispatchOwnMethod(Class target, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(target, &count);
    Method result = NULL;
    for (unsigned int index = 0; index < count; index++) {
        if (sel_isEqual(method_getName(methods[index]), selector)) { result = methods[index]; break; }
    }
    free(methods);
    return result;
}

static BOOL PCLiveDispatchSignature(Method method) {
    const char *encoding = method != NULL ? method_getTypeEncoding(method) : NULL;
    return encoding != NULL && method_getNumberOfArguments(method) == 2 && strcmp(encoding, "v16@0:8") == 0;
}

static void PCLiveInstallDispatchTargets(Class base, Class local) {
    if (!NSThread.isMainThread || !PCLiveCaptureAPIDiagnosticsEnabled()) return;
    @synchronized(PCLiveDiagnosticState.class) {
        Class targets[2] = {base, local};
        Method methods[2] = {0};
        SEL selector = @selector(resume);
        for (NSUInteger index = 0; index < 2; index++) {
            PCLiveDispatchHook *hook = &PCLiveDispatchHooks[index];
            if (hook->installed || targets[index] == Nil || (index == 1 && targets[index] == base)) continue;
            // The local Foundation classes inherit resume on this OS. Add no
            // redundant override; if a future runtime supplies its own method,
            // retain that original separately before replacing either class.
            Method method = PCLiveDispatchOwnMethod(targets[index], selector);
            if (!PCLiveDispatchSignature(method)) continue;
            IMP original = method_getImplementation(method);
            if (original == NULL || original == PCLiveDispatchHooks[0].replacement ||
                original == PCLiveDispatchHooks[1].replacement) continue;
            hook->target = targets[index];
            hook->original = original;
            methods[index] = method;
        }
        for (NSUInteger index = 0; index < 2; index++) {
            if (methods[index] == NULL) continue;
            PCLiveDispatchHook *hook = &PCLiveDispatchHooks[index];
            class_replaceMethod(hook->target, selector, hook->replacement, method_getTypeEncoding(methods[index]));
            hook->installed = class_getMethodImplementation(hook->target, selector) == hook->replacement;
        }
        NSInteger installed = (PCLiveDispatchHooks[0].installed ? 1 : 0) + (PCLiveDispatchHooks[1].installed ? 1 : 0);
        if (PCLiveDispatchLastHookCount != installed) {
            PCLiveDispatchLastHookCount = installed;
            os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API dispatch diagnostics installed=%{public}ld", (long)installed);
        }
    }
}

static void PCLiveInstallDispatch(void) {
#if !defined(PC_LIVE_DIAGNOSTICS_TEST)
    PCLiveInstallDispatchTargets(NSURLSessionTask.class, objc_getClass("__NSCFLocalSessionTask"));
#endif
}

static NSString *PCLiveErrorDomain(NSError *error) {
    if (error == nil) return nil;
    NSString *domain = error.domain;
    // Do not trust an arbitrary error-domain string to be metadata: a custom
    // error could put a URL or credential there. Only known domain literals pass.
    NSSet *allowed = [NSSet setWithArray:@[@"NSURLErrorDomain", @"NSCocoaErrorDomain", @"NSPOSIXErrorDomain",
        @"NSOSStatusErrorDomain", @"kCFErrorDomainCFNetwork", @"AFURLResponseSerializationErrorDomain",
        @"Alamofire.AFError", @"com.alamofire.error.serialization.response", @"com.alamofire.error.serialization.request"]];
    return [allowed containsObject:domain] ? domain : @"other";
}

static PCLiveDiagnosticState *PCLiveState(NSURLSessionTask *task, BOOL create) {
    PCLiveDiagnosticState *state = objc_getAssociatedObject(task, &PCLiveTaskStateKey);
    if (state == nil && create) {
        NSString *endpoint = PCLiveEndpoint(task.originalRequest);
        if (endpoint == nil) return nil;
        @synchronized(task) {
            state = objc_getAssociatedObject(task, &PCLiveTaskStateKey);
            if (state == nil) {
                state = [PCLiveDiagnosticState new];
                state.endpoint = endpoint;
                state.buffer = [NSMutableData new];
                if (PCLiveCaptureAPIDiagnosticsEnabled()) {
                    NSNumber *dispatchSequence = objc_getAssociatedObject(task, &PCLiveDispatchSeenKey);
                    state.captureSequence = dispatchSequence != nil ? dispatchSequence.unsignedLongLongValue :
                        atomic_fetch_add_explicit(&PCLiveCaptureSequence, 1, memory_order_relaxed) + 1;
                    state.captureRequest = PCLiveCaptureRequestSummary(task.originalRequest);
                    NSData *safe = [NSJSONSerialization dataWithJSONObject:state.captureRequest options:NSJSONWritingSortedKeys error:NULL];
                    NSString *metadata = [[NSString alloc] initWithData:safe encoding:NSUTF8StringEncoding];
                    os_log(OS_LOG_DEFAULT, "[PlayCover] Capture API response-observed sequence=%{public}llu endpoint=%{public}@ request=%{public}@",
                        (unsigned long long)state.captureSequence, endpoint, metadata);
                }
                objc_setAssociatedObject(task, &PCLiveTaskStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    return state;
}

static void PCLiveObserveData(NSURLSessionTask *task, NSData *data) {
    PCLiveDiagnosticState *state = PCLiveState(task, YES);
    if (state == nil) return;
    @synchronized(state) {
        if (state.tooLarge) return;
        if (data.length > PCLiveMaximumBytes - state.buffer.length) {
            state.tooLarge = YES;
            [state.buffer resetBytesInRange:NSMakeRange(0, state.buffer.length)];
            state.buffer = nil;
        } else {
            [state.buffer appendData:data];
        }
    }
}

static NSDictionary *PCLiveHTTPClockSummary(NSHTTPURLResponse *response, NSDate *observedAt) {
    id header = [response valueForHTTPHeaderField:@"Date"];
    if (![header isKindOfClass:NSString.class] || [header length] > 128) return @{@"known":@NO};
    NSDateFormatter *parser = [NSDateFormatter new];
    parser.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    parser.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    parser.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
    parser.lenient = NO;
    NSDate *server = [parser dateFromString:header];
    if (!server || ![[parser stringFromDate:server] isEqual:header]) return @{@"known":@NO};
    NSTimeInterval skew = [server timeIntervalSinceDate:observedAt];
    if (!isfinite(skew)) return @{@"known":@NO};
    const double limit = 31536000;
    return @{@"known":@YES,@"serverMinusClientSeconds":@((long long)round(fmax(-limit,fmin(limit,skew)))),
        @"clamped":@(fabs(skew) > limit),@"withinFiveMinutes":@(fabs(skew) <= 300)};
}

static void PCLiveObserveCompletion(NSURLSessionTask *task, NSError *error) {
    @autoreleasepool {
        PCLiveDiagnosticState *state = PCLiveState(task, YES);
        if (state == nil) return;
        @synchronized(state) {
            BOOL capture = [state.endpoint hasPrefix:@"CAPTURE_"];
            BOOL session = [state.endpoint hasPrefix:@"SESSION_"] || capture;
            NSMutableDictionary *summary = [(session ? PCLiveSessionSummary(state.buffer, state.tooLarge) :
                PCLiveJSONSummary(state.buffer, state.tooLarge)) mutableCopy];
            summary[@"endpoint"] = state.endpoint;
            if (state.captureRequest != nil) {
                summary[@"captureSequence"] = @(state.captureSequence);
                summary[@"request"] = state.captureRequest ?: @{};
            }
            if ([task.response isKindOfClass:NSHTTPURLResponse.class]) {
                summary[@"httpStatus"] = @(((NSHTTPURLResponse *)task.response).statusCode);
                if (PCLiveCaptureAPIDiagnosticsEnabled())
                    summary[@"httpClock"] = PCLiveHTTPClockSummary((NSHTTPURLResponse *)task.response, NSDate.date);
                if (PCLiveCaptureAPIDiagnosticsEnabled() && ((NSHTTPURLResponse *)task.response).statusCode >= 400)
                    summary[@"errorMetadata"] = PCLiveErrorMetadata(state.buffer, state.tooLarge);
            }
            if (error != nil) {
                summary[@"errorDomain"] = PCLiveErrorDomain(error);
                summary[@"errorCode"] = @(error.code);
            }
            NSData *safeData = [NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingSortedKeys error:NULL];
            NSString *safeText = [[NSString alloc] initWithData:safeData encoding:NSUTF8StringEncoding];
            if (safeText != nil) os_log(OS_LOG_DEFAULT, "[PlayCover] Live %{public}s diagnostic %{public}@",
                session ? "session" : "list", safeText);
            [state.buffer resetBytesInRange:NSMakeRange(0, state.buffer.length)];
            state.buffer = nil;
        }
        objc_setAssociatedObject(task, &PCLiveTaskStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static IMP PCLiveOriginal(id object, BOOL completion) {
    @synchronized(PCLiveHooks) {
        for (Class cls = object_getClass(object); cls != Nil; cls = class_getSuperclass(cls)) {
            for (PCLiveDiagnosticHook *hook in PCLiveHooks) {
                if (hook.target == cls) return completion ? hook.completionOriginal : hook.dataOriginal;
            }
        }
    }
    return NULL;
}

static void PCLiveReceiveData(id object, SEL selector, NSURLSession *session, NSURLSessionDataTask *task, NSData *data) {
    PCLiveObserveData(task, data);
    IMP original = PCLiveOriginal(object, NO);
    if (original != NULL) ((void (*)(id, SEL, NSURLSession *, NSURLSessionDataTask *, NSData *))original)(object, selector, session, task, data);
}

static void PCLiveComplete(id object, SEL selector, NSURLSession *session, NSURLSessionTask *task, NSError *error) {
    IMP original = PCLiveOriginal(object, YES);
    if (original != NULL) ((void (*)(id, SEL, NSURLSession *, NSURLSessionTask *, NSError *))original)(object, selector, session, task, error);
    PCLiveObserveCompletion(task, error);
}

static void PCLiveInstall(void) {
    PCLiveInstallDispatch();
    @synchronized(PCLiveHooks) {
        for (NSString *name in @[@"_TtC9Alamofire15SessionDelegate", @"AFURLSessionManager"]) {
            Class target = NSClassFromString(name);
            if (target == Nil) continue;
            PCLiveDiagnosticHook *entry = nil;
            for (PCLiveDiagnosticHook *hook in PCLiveHooks) if (hook.target == target) entry = hook;
            if (entry != nil) continue;
            SEL receive = NSSelectorFromString(@"URLSession:dataTask:didReceiveData:");
            SEL complete = NSSelectorFromString(@"URLSession:task:didCompleteWithError:");
            Method dataMethod = class_getInstanceMethod(target, receive);
            Method completeMethod = class_getInstanceMethod(target, complete);
            if ((dataMethod != NULL && method_getNumberOfArguments(dataMethod) != 5) ||
                (completeMethod != NULL && method_getNumberOfArguments(completeMethod) != 5)) continue;
            if (dataMethod == NULL && completeMethod == NULL) continue;
            entry = [PCLiveDiagnosticHook new];
            entry.target = target;
            if (dataMethod != NULL) entry.dataOriginal = method_getImplementation(dataMethod);
            if (completeMethod != NULL) entry.completionOriginal = method_getImplementation(completeMethod);
            [PCLiveHooks addObject:entry];
            if (dataMethod != NULL) class_replaceMethod(target, receive, (IMP)PCLiveReceiveData, method_getTypeEncoding(dataMethod));
            if (completeMethod != NULL) class_replaceMethod(target, complete, (IMP)PCLiveComplete, method_getTypeEncoding(completeMethod));
        }
        if (PCLiveLastLoggedHookCount != (NSInteger)PCLiveHooks.count) {
            PCLiveLastLoggedHookCount = (NSInteger)PCLiveHooks.count;
            NSLog(@"[PlayCover] Live list diagnostics ready delegates=%lu", (unsigned long)PCLiveHooks.count);
        }
    }
}

@interface PCClapperLiveDiagnostics : NSObject
@end
@implementation PCClapperLiveDiagnostics
+ (void)load {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"]) return;
        PCLiveHooks = [NSMutableArray new];
        PCLiveObservers = [NSMutableArray new];
        PCLiveInstall();
        for (NSString *name in @[@"UIApplicationDidFinishLaunchingNotification", @"UIApplicationDidBecomeActiveNotification"]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *notification) {
                    (void)notification;
                    dispatch_async(dispatch_get_main_queue(), ^{ PCLiveInstall(); });
                }];
            [PCLiveObservers addObject:observer];
        }
    }
}
@end
