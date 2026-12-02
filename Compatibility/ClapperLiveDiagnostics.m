// SPDX-License-Identifier: GPL-3.0-or-later
// Observe only known Live discovery responses. Never log requests, payloads,
// URLs, headers, identifiers, response text, or individual array elements.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <math.h>

static const NSUInteger PCLiveMaximumBytes = 512 * 1024;
static char PCLiveTaskStateKey;

@interface PCLiveDiagnosticState : NSObject
@property(nonatomic, copy) NSString *endpoint;
@property(nonatomic, strong) NSMutableData *buffer;
@property(nonatomic) BOOL tooLarge;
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

static NSString *PCLiveEndpoint(NSURLRequest *request) {
    NSString *method = request.HTTPMethod ?: @"GET";
    if (![method isEqualToString:@"GET"] && ![method isEqualToString:@"POST"]) return nil;
    NSString *path = request.URL.path;
    if (path.length == 0) return nil;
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
    return allowed[path];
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

static void PCLiveObserveCompletion(NSURLSessionTask *task, NSError *error) {
    @autoreleasepool {
        PCLiveDiagnosticState *state = PCLiveState(task, YES);
        if (state == nil) return;
        @synchronized(state) {
            NSMutableDictionary *summary = [PCLiveJSONSummary(state.buffer, state.tooLarge) mutableCopy];
            summary[@"endpoint"] = state.endpoint;
            if ([task.response isKindOfClass:NSHTTPURLResponse.class]) {
                summary[@"httpStatus"] = @(((NSHTTPURLResponse *)task.response).statusCode);
            }
            if (error != nil) {
                summary[@"errorDomain"] = PCLiveErrorDomain(error);
                summary[@"errorCode"] = @(error.code);
            }
            NSData *safeData = [NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingSortedKeys error:NULL];
            NSString *safeText = [[NSString alloc] initWithData:safeData encoding:NSUTF8StringEncoding];
            if (safeText != nil) NSLog(@"[PlayCover] Live list diagnostic %@", safeText);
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
