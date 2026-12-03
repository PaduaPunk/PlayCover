// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSUInteger PCFirstData, PCFirstCompletion, PCSecondData, PCSecondCompletion;
static NSError *PCSeenError;
@interface AFURLSessionManager : NSObject
@end
@implementation AFURLSessionManager
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session; (void)task; (void)data; PCFirstData++;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task; PCFirstCompletion++; PCSeenError = error;
}
@end
@interface _TtC9Alamofire15SessionDelegate : NSObject
@end
@implementation _TtC9Alamofire15SessionDelegate
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)session; (void)task; (void)data; PCSecondData++;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session; (void)task; PCSecondCompletion++; PCSeenError = error;
}
@end

#define PC_LIVE_DIAGNOSTICS_TEST 1
#import "ClapperLiveDiagnostics.m"

@interface PCLiveTestTask : NSObject
@property(nonatomic, strong) NSURLRequest *originalRequest;
@property(nonatomic, strong) NSURLRequest *currentRequest;
@property(nonatomic, strong) NSURLResponse *response;
@end
@implementation PCLiveTestTask
@end

static void PCRequire(BOOL value, const char *message) {
    if (!value) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static NSData *PCJSON(id object) {
    return [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingFragmentsAllowed error:NULL];
}
static PCLiveTestTask *PCTask(NSString *path) {
    PCLiveTestTask *task = [PCLiveTestTask new];
    NSURL *url = [NSURL URLWithString:[@"https://example.invalid" stringByAppendingString:path]];
    task.originalRequest = [NSURLRequest requestWithURL:url];
    task.response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:nil];
    return task;
}
static void PCReceive(id delegate, PCLiveTestTask *task, NSData *data) {
    NSURLSession *session = (NSURLSession *)[NSObject new];
    [delegate URLSession:session dataTask:(NSURLSessionDataTask *)task didReceiveData:data];
}
static void PCComplete(id delegate, PCLiveTestTask *task, NSError *error) {
    NSURLSession *session = (NSURLSession *)[NSObject new];
    [delegate URLSession:session task:(NSURLSessionTask *)task didCompleteWithError:error];
}

@interface PCLiveDispatchBaseTask : PCLiveTestTask
@property(nonatomic) NSUInteger baseCalls, localCalls;
@property(nonatomic) SEL nativeSelector;
@property(nonatomic, strong) PCLiveDispatchBaseTask *nestedTask;
@property(nonatomic, strong) NSException *nativeException;
- (void)resume;
@end
@implementation PCLiveDispatchBaseTask
- (void)resume {
    self.baseCalls++;
    self.nativeSelector = _cmd;
    if (self.nativeException != nil) @throw self.nativeException;
    [self.nestedTask resume];
}
@end
@interface PCLiveDispatchLocalTask : PCLiveDispatchBaseTask @end
@implementation PCLiveDispatchLocalTask
- (void)resume { self.localCalls++; [super resume]; }
@end
@interface PCLiveDispatchInheritedTask : PCLiveDispatchBaseTask @end
@implementation PCLiveDispatchInheritedTask @end
@interface PCLiveDispatchWrongTask : NSObject
- (NSInteger)resume;
@end
@implementation PCLiveDispatchWrongTask
- (NSInteger)resume { return 17; }
@end
@interface PCLiveDispatchBadRequest : NSObject
- (NSURL *)URL;
@end
@implementation PCLiveDispatchBadRequest
- (NSURL *)URL { @throw [NSException exceptionWithName:@"PRIVATE_SENTINEL" reason:nil userInfo:nil]; }
@end

static NSUInteger PCDispatchEvents;
static uint64_t PCDispatchLastSequence;
static __weak id PCDispatchLastTask;
static NSString *PCDispatchLastEndpoint;
static NSDictionary *PCDispatchLastSummary;
static void PCDispatchObserve(id object, uint64_t sequence, NSString *endpoint, NSDictionary *summary) {
    PCLiveDispatchBaseTask *task = object;
    PCRequire(task.baseCalls == 0 && task.localCalls == 0, "dispatch observation must precede the outer native resume");
    PCRequire(sequence > PCDispatchLastSequence && [summary.description rangeOfString:@"DO_NOT_LOG_PRIVATE_SENTINEL"].location == NSNotFound &&
        [endpoint rangeOfString:@"DO_NOT_LOG_PRIVATE_SENTINEL"].location == NSNotFound, "dispatch sequence or redaction differs");
    PCDispatchEvents++;
    PCDispatchLastTask = object; PCDispatchLastSequence = sequence;
    PCDispatchLastEndpoint = endpoint; PCDispatchLastSummary = summary;
}
static PCLiveDispatchLocalTask *PCDispatchTask(NSString *path) {
    PCLiveDispatchLocalTask *task = [PCLiveDispatchLocalTask new];
    task.originalRequest = PCTask(path).originalRequest;
    task.currentRequest = task.originalRequest;
    return task;
}
static void (*PCDispatchOuterOriginal)(id, SEL);
static NSUInteger PCDispatchOuterCalls;
static void PCDispatchOuter(id task, SEL selector) { PCDispatchOuterCalls++; PCDispatchOuterOriginal(task, selector); }

static void PCTestDispatch(void) {
    BOOL enabled = PCLiveCaptureAPIDiagnosticsEnabled();
    PCLiveDispatchTestObserver = PCDispatchObserve;
    PCRequire(PCLiveDispatchSignature(class_getInstanceMethod(NSURLSessionTask.class, @selector(resume))) &&
        !PCLiveDispatchSignature(NULL) && !PCLiveDispatchSignature(class_getInstanceMethod(PCLiveDispatchWrongTask.class, @selector(resume))),
        "runtime Foundation or invalid resume ABI differs");
    IMP baseOriginal = class_getMethodImplementation(PCLiveDispatchBaseTask.class, @selector(resume));
    IMP localOriginal = class_getMethodImplementation(PCLiveDispatchLocalTask.class, @selector(resume));
    PCLiveInstallDispatchTargets(PCLiveDispatchWrongTask.class, Nil);
    PCRequire(!PCLiveDispatchHooks[0].installed && !PCLiveDispatchHooks[1].installed, "wrong resume ABI installed");
    PCLiveInstallDispatchTargets(PCLiveDispatchBaseTask.class, PCLiveDispatchInheritedTask.class);
    PCRequire(PCLiveDispatchHooks[0].installed == enabled && !PCLiveDispatchHooks[1].installed,
        "partial install must cover inherited resume through its base only");
    PCLiveInstallDispatchTargets(PCLiveDispatchBaseTask.class, PCLiveDispatchWrongTask.class);
    PCRequire(!PCLiveDispatchHooks[1].installed, "invalid local resume installed");
    PCLiveInstallDispatchTargets(PCLiveDispatchBaseTask.class, PCLiveDispatchLocalTask.class);
    PCLiveInstallDispatchTargets(PCLiveDispatchBaseTask.class, PCLiveDispatchLocalTask.class);
    PCRequire(PCLiveDispatchHooks[0].installed == enabled && PCLiveDispatchHooks[1].installed == enabled &&
        (!enabled || (PCLiveDispatchHooks[0].original == baseOriginal && PCLiveDispatchHooks[1].original == localOriginal)),
        "late concrete install lost its separately saved original");
    NSString *secret = @"DO_NOT_LOG_PRIVATE_SENTINEL";
    PCLiveDispatchLocalTask *task = PCDispatchTask(@"/api/v2/live/screenshot/?token=DO_NOT_LOG_PRIVATE_SENTINEL");
    NSMutableURLRequest *request = [task.originalRequest mutableCopy];
    request.HTTPMethod = @"POST";
    request.HTTPBody = PCJSON(@{@"type": @1, @"intercepted": @1, @"screen_recording_state": @2, @"token": secret, @"room_id": secret});
    [request setValue:secret forHTTPHeaderField:@"Authorization"];
    [request setValue:@"1" forHTTPHeaderField:@"X-Screen-Recording"];
    task.originalRequest = request; task.currentRequest = request;
    NSData *body = request.HTTPBody; NSDictionary *headers = request.allHTTPHeaderFields;
    [task resume];
    PCRequire(task.baseCalls == 1 && task.localCalls == 1 && sel_isEqual(task.nativeSelector, @selector(resume)) &&
        PCDispatchEvents == (enabled ? 1u : 0u), "super/nested wrappers duplicate or lose native resume/dispatch");
    PCRequire(task.originalRequest == request && [request.HTTPBody isEqual:body] && [request.allHTTPHeaderFields isEqual:headers],
        "resume observation changed request identity, bytes or headers");
    if (enabled) PCRequire(PCDispatchLastTask == task && [PCDispatchLastEndpoint isEqual:@"CAPTURE_SCREENSHOT"] &&
        [PCDispatchLastSummary[@"intercepted"] isEqual:@1] && [PCDispatchLastSummary[@"captureHeaderTrueFlags"] isEqual:@1],
        "dispatch summary differs before response");
    [task resume];
    PCRequire(task.baseCalls == 2 && task.localCalls == 2 && PCDispatchEvents == (enabled ? 1u : 0u),
        "repeated resume should forward again without claiming another request");

    NSUInteger before = PCDispatchEvents;
    PCLiveDispatchLocalTask *join = PCDispatchTask(@"/api/v2/live/join/v2/?room_id=DO_NOT_LOG_PRIVATE_SENTINEL");
    [join resume];
    PCRequire(PCDispatchEvents == before + (enabled ? 1u : 0u) && (!enabled || [PCDispatchLastEndpoint isEqual:@"SESSION_JOIN"]),
        "API-only mode must dispatch-label session routes independently of session response mode");
    PCLiveDispatchLocalTask *other = PCDispatchTask(@"/api/v2/live/DO_NOT_LOG_PRIVATE_SENTINEL/?token=DO_NOT_LOG_PRIVATE_SENTINEL");
    NSMutableURLRequest *streamRequest = [other.originalRequest mutableCopy];
    streamRequest.HTTPMethod = @"POST";
    NSInputStream *stream = [NSInputStream inputStreamWithData:[secret dataUsingEncoding:NSUTF8StringEncoding]];
    streamRequest.HTTPBodyStream = stream;
    other.originalRequest = streamRequest;
    [other resume];
    PCRequire(stream.streamStatus == NSStreamStatusNotOpen && streamRequest.HTTPBodyStream == stream &&
        (!enabled || ([PCDispatchLastEndpoint isEqual:@"OTHER_LIVE"] && [PCDispatchLastSummary[@"format"] isEqual:@"stream"])),
        "stream bodies must remain unread and opaque under the fixed Live label");
    PCLiveDispatchLocalTask *analytics = PCDispatchTask(@"/api/v2/bff/system/report/?token=DO_NOT_LOG_PRIVATE_SENTINEL");
    NSMutableURLRequest *opaque = [analytics.originalRequest mutableCopy];
    opaque.HTTPBody = [secret dataUsingEncoding:NSUTF8StringEncoding];
    analytics.originalRequest = opaque;
    [analytics resume];
    if (enabled) PCRequire([PCDispatchLastEndpoint isEqual:@"ANALYTICS_SYSTEM_REPORT"] && [PCDispatchLastSummary[@"format"] isEqual:@"opaque"],
        "verified analytics dispatch must use a fixed label with opaque-body classification");
    for (NSString *path in @[@"/api/v2/lively/", @"/not-api/v2/live/x/", @"/v1/pay/charge/", @"/api/v2/bff/system/report/extra/"]) {
        NSUInteger count = PCDispatchEvents;
        PCLiveDispatchLocalTask *excluded = PCDispatchTask(path);
        [excluded resume];
        PCRequire(excluded.baseCalls == 1 && excluded.localCalls == 1 && PCDispatchEvents == count &&
            objc_getAssociatedObject(excluded, &PCLiveDispatchSeenKey) == nil, "unknown prefix or non-Live route observed");
    }
    PCLiveDispatchLocalTask *outer = PCDispatchTask(@"/v1/live/unknown/");
    outer.nestedTask = PCDispatchTask(@"/v2/live/another/");
    before = PCDispatchEvents;
    [outer resume];
    PCRequire(outer.baseCalls == 1 && outer.localCalls == 1 && outer.nestedTask.baseCalls == 1 && outer.nestedTask.localCalls == 1 &&
        PCDispatchEvents == before + (enabled ? 2u : 0u) && PCLiveDispatchActive == NULL,
        "same-task super guard must preserve a distinct nested task and restore its frame");
    PCLiveDispatchLocalTask *throwing = PCDispatchTask(@"/v2/live/throw/");
    NSException *failure = [NSException exceptionWithName:@"SYNTHETIC_NATIVE_EXCEPTION" reason:nil userInfo:nil];
    throwing.nativeException = failure;
    BOOL caught = NO;
    @try { [throwing resume]; } @catch (NSException *exception) { caught = exception == failure; }
    PCRequire(caught && throwing.baseCalls == 1 && throwing.localCalls == 1 && PCLiveDispatchActive == NULL,
        "native exceptions or forwarding frame changed");
    PCLiveDispatchLocalTask *badRequest = [PCLiveDispatchLocalTask new];
    badRequest.originalRequest = (id)[PCLiveDispatchBadRequest new];
    before = PCDispatchEvents;
    [badRequest resume];
    PCRequire(badRequest.baseCalls == 1 && badRequest.localCalls == 1 && PCDispatchEvents == before,
        "a diagnostic getter exception blocked native resume");
    if (enabled) {
        Class target = PCLiveDispatchLocalTask.class;
        Method method = class_getInstanceMethod(target, @selector(resume));
        PCDispatchOuterOriginal = (void *)method_getImplementation(method);
        class_replaceMethod(target, @selector(resume), (IMP)PCDispatchOuter, method_getTypeEncoding(method));
        PCLiveInstallDispatchTargets(PCLiveDispatchBaseTask.class, target);
        PCLiveInstallDispatchTargets(PCLiveDispatchBaseTask.class, target);
        PCRequire(class_getMethodImplementation(target, @selector(resume)) == (IMP)PCDispatchOuter &&
            PCLiveDispatchHooks[1].original == localOriginal, "reinstall recaptured an outer resume wrapper");
        PCLiveDispatchLocalTask *wrapped = PCDispatchTask(@"/v2/live/wrapped/");
        before = PCDispatchEvents;
        [wrapped resume];
        PCRequire(PCDispatchOuterCalls == 1 && wrapped.localCalls == 1 && wrapped.baseCalls == 1 && PCDispatchEvents == before + 1,
            "outer wrapper introduced duplicate resume/dispatch");
    }
}

int main(void) {
    @autoreleasepool {
        BOOL scopedApp = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
        BOOL sessionMode = PCLiveSessionDiagnosticsEnabled();
        PCTestDispatch();
        PCRequire(scopedApp ? PCLiveHooks.count == 2 : PCLiveHooks == nil, "automatic installation respects bundle scope");
        if (PCLiveHooks == nil) PCLiveHooks = [NSMutableArray new];
        PCLiveInstall();
        PCLiveInstall();
        PCRequire(PCLiveHooks.count == 2, "both delegate classes install once");
        NSString *secret = @"DO_NOT_LOG_PRIVATE_SENTINEL";
        NSDictionary *fixture = @{@"code": @0, @"status": @200, @"unknown": secret,
            @"data": @{@"lives": @[@{@"room_id": secret, @"user_id": secret, @"token": secret}],
                       @"has_more": @NO, @"total": @1, @"token": secret}};
        NSDictionary *summary = PCLiveJSONSummary(PCJSON(fixture), NO);
        PCRequire([summary[@"code"] isEqual:@0] && [summary[@"status"] isEqual:@200], "numeric response status survives");
        PCRequire([summary[@"listCounts"][@"data.lives"] isEqual:@1], "known list count is recorded");
        PCRequire([summary[@"hasMore"] isEqual:@NO] && [summary[@"total"] isEqual:@1], "known pagination is recorded");
        PCRequire([summary.description rangeOfString:secret].location == NSNotFound, "no response values or unknown keys survive");
        PCRequire(summary[@"unknown"] == nil && summary[@"data"] == nil, "raw dictionaries never survive");
        NSDictionary *tokenSummary = PCLiveJSONSummary(PCJSON(@{@"data": secret, @"result": secret}), NO);
        PCRequire([tokenSummary[@"dataType"] isEqual:@"string"] && [tokenSummary[@"resultType"] isEqual:@"string"], "opaque strings are classified only");
        PCRequire([tokenSummary.description rangeOfString:secret].location == NSNotFound, "opaque token strings are never logged");
        NSDictionary *sessionSummary = PCLiveSessionSummary(PCJSON(@{@"code": @6219, @"status": @200,
            @"data": @{@"session_id": secret, @"token": secret}, @"message": secret, @"total": @123}), NO);
        PCRequire([sessionSummary[@"code"] isEqual:@6219] && [sessionSummary[@"status"] isEqual:@200], "session business and HTTP-like numeric statuses survive");
        PCRequire(sessionSummary.count == 4 && sessionSummary[@"data"] == nil && sessionSummary[@"total"] == nil &&
            [sessionSummary.description rangeOfString:secret].location == NSNotFound, "session summary contains only allowlisted scalar metadata");
        PCRequire([PCLiveSessionSummary([secret dataUsingEncoding:NSUTF8StringEncoding], NO)[@"body"] isEqual:@"non_json"], "opaque session payload is never decoded or printed");
        PCRequire([PCLiveSessionSummary(nil, YES)[@"body"] isEqual:@"over_limit"], "session response respects size cap");
        NSDictionary *errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"error_code": @6219,
            @"msg": [@"capture disabled; token invalid; " stringByAppendingString:secret],
            @"error": @{@"detail": [@"signature expired; " stringByAppendingString:secret]}, @"token": secret}), NO);
        PCRequire([errorMetadata[@"error_code"] isEqual:@6219] && [errorMetadata[@"captureMention"] isEqual:@YES] &&
            [errorMetadata[@"permissionMention"] isEqual:@YES] && [errorMetadata[@"signatureMention"] isEqual:@YES] &&
            [errorMetadata[@"expiredMention"] isEqual:@YES], "HTTP error metadata classifies fixed topics and known numeric codes");
        PCRequire([errorMetadata.description rangeOfString:secret].location == NSNotFound && errorMetadata[@"msg"] == nil &&
            errorMetadata[@"token"] == nil, "HTTP error messages and private data never survive classification");
        PCRequire(PCLiveErrorMetadata(nil, YES).count == 0 &&
            PCLiveErrorMetadata([secret dataUsingEncoding:NSUTF8StringEncoding], NO).count == 0,
            "opaque and over-limit error bodies stay unreported");
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"errors":@{@"non_field_errors":@[
            [@"Invalid parameter: required device id; unsupported device model MacCatalyst emulator; session missing; DG-TOKEN DGW encryption decrypt; " stringByAppendingString:secret]]},
            @"encrypted":secret, secret:@[@"signature expired"]}), NO);
        PCRequire([errorMetadata[@"parameterMention"] boolValue] && [errorMetadata[@"deviceMention"] boolValue] &&
            [errorMetadata[@"sessionMention"] boolValue] && [errorMetadata[@"requestIntegrityMention"] boolValue],
            "DRF nested error arrays classify fixed request topics");
        PCRequire([errorMetadata[@"errorsPresent"] boolValue] && [errorMetadata[@"nonFieldErrorsPresent"] boolValue] &&
            [errorMetadata[@"encryptedPresent"] boolValue] && [errorMetadata[@"encryptedType"] isEqual:@"string"] &&
            [errorMetadata[@"rootType"] isEqual:@"object"], "known wrapper presence and encrypted value type are metadata only");
        PCRequire(errorMetadata[@"signatureMention"] == nil && errorMetadata[@"expiredMention"] == nil &&
            [errorMetadata.description rangeOfString:secret].location == NSNotFound,
            "unknown field names and encrypted strings never become classified messages");
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"error":@{@"data":@{@"message":@"missing parameter",@"status_code":@400}}}), NO);
        PCRequire([errorMetadata[@"parameterMention"] boolValue] && [errorMetadata[@"status_code"] isEqual:@400],
            "depth two dictionaries retain known numeric codes and string leaves");
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"error":@{@"data":@{@"error":@{@"message":@"unsupported device"}}}}), NO);
        PCRequire(errorMetadata[@"deviceMention"] == nil, "error metadata stops beyond depth two containers");
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"message":@[@[@"device id session"]]}), NO);
        PCRequire([errorMetadata[@"sessionMention"] boolValue], "nested message arrays within depth cap are recognized");
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"message":@[@[@[@"unsupported device"]]]}), NO);
        PCRequire(errorMetadata[@"deviceMention"] == nil, "nested array depth is capped");
        NSMutableArray *boundedErrors = [NSMutableArray new];
        for (NSUInteger index=0;index<16;index++) [boundedErrors addObject:secret];
        [boundedErrors addObject:@"parameter required"];
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"non_field_errors":boundedErrors}), NO);
        PCRequire([errorMetadata[@"nonFieldErrorsPresent"] boolValue] && errorMetadata[@"parameterMention"] == nil,
            "array element seventeen is not inspected");
        boundedErrors[15]=@"parameter required";
        PCRequire([PCLiveErrorMetadata(PCJSON(@{@"non_field_errors":boundedErrors}),NO)[@"parameterMention"] boolValue],
            "array element sixteen is included");
        NSString *boundaryMessage = [@"required" stringByPaddingToLength:2048 withString:@"x" startingAtIndex:0];
        PCRequire([PCLiveErrorMetadata(PCJSON(@{@"msg":@[boundaryMessage]}),NO)[@"parameterMention"] boolValue],
            "known messages at string limit are inspected");
        PCRequire(PCLiveErrorMetadata(PCJSON(@{@"msg":@[[boundaryMessage stringByAppendingString:@"x"]]}),NO)[@"parameterMention"] == nil,
            "over-limit strings are not partially classified");
        errorMetadata = PCLiveErrorMetadata(PCJSON(@{@"data":[@"DGW encryption signature expired; " stringByAppendingString:secret],
            @"encrypted":@YES,@"errors":NSNull.null}),NO);
        PCRequire([errorMetadata[@"dataPresent"] boolValue] && [errorMetadata[@"errorsPresent"] boolValue] &&
            [errorMetadata[@"encryptedType"] isEqual:@"number"] && errorMetadata[@"requestIntegrityMention"] == nil &&
            errorMetadata[@"signatureMention"] == nil && errorMetadata[@"expiredMention"] == nil &&
            [errorMetadata.description rangeOfString:secret].location == NSNotFound,
            "opaque encrypted envelope does not imply an integrity failure");
        PCRequire([PCLiveJSONSummary([secret dataUsingEncoding:NSUTF8StringEncoding], NO)[@"body"] isEqual:@"non_json"], "non JSON bodies are never logged");
        PCRequire([PCLiveJSONSummary(PCJSON(@[]), NO)[@"listCounts"][@"root"] isEqual:@0], "empty root list is distinguished");

        NSURL *clockURL = [NSURL URLWithString:@"https://example.invalid/"];
        NSDate *clockNow = [NSDate dateWithTimeIntervalSince1970:0];
        NSHTTPURLResponse *clockResponse = [[NSHTTPURLResponse alloc] initWithURL:clockURL statusCode:200 HTTPVersion:@"HTTP/1.1"
            headerFields:@{@"Date":@"Thu, 01 Jan 1970 00:01:00 GMT"}];
        NSDictionary *clockSummary = PCLiveHTTPClockSummary(clockResponse, clockNow);
        PCRequire([clockSummary[@"known"] boolValue] && [clockSummary[@"serverMinusClientSeconds"] isEqual:@60] &&
            [clockSummary[@"withinFiveMinutes"] boolValue], "HTTP clock compares server and client without retaining absolute timestamps");
        clockSummary = PCLiveHTTPClockSummary(clockResponse, [NSDate dateWithTimeIntervalSince1970:63072000]);
        PCRequire([clockSummary[@"clamped"] boolValue] && [clockSummary[@"serverMinusClientSeconds"] isEqual:@(-31536000)],
            "large HTTP clock skew remains bounded");
        clockResponse = [[NSHTTPURLResponse alloc] initWithURL:clockURL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Date":secret}];
        clockSummary = PCLiveHTTPClockSummary(clockResponse, clockNow);
        PCRequire(![clockSummary[@"known"] boolValue] && [clockSummary.description rangeOfString:secret].location == NSNotFound,
            "malformed date headers remain private and unknown");

        PCLiveTestTask *task = PCTask(@"/v2/live/recommend_live_join/v2/?token=DO_NOT_LOG_PRIVATE_SENTINEL");
        PCRequire([PCLiveEndpoint(task.originalRequest) isEqual:@"RECOMMEND"], "exact recommendation path is recognized without logging its query");
        NSURLRequest *joinRequest = PCTask(@"/v2/live/join/v2/?session_id=DO_NOT_LOG_PRIVATE_SENTINEL").originalRequest;
        PCRequire([PCLiveEndpointWithSessionMode(joinRequest, YES) isEqual:@"SESSION_JOIN"] &&
            PCLiveEndpointWithSessionMode(joinRequest, NO) == nil, "session routes require explicit opt-in and ignore query values");
        PCRequire(sessionMode ? [PCLiveEndpoint(joinRequest) isEqual:@"SESSION_JOIN"] : PCLiveEndpoint(joinRequest) == nil,
            "real session opt-in follows signed bundle metadata");
        PCRequire([PCLiveEndpointWithSessionMode(PCTask(@"/v2/live/join_check/").originalRequest, YES) isEqual:@"SESSION_JOIN_CHECK"], "known session check is classified");
        PCRequire([PCLiveEndpointWithSessionMode(PCTask(@"/v2/live/join/").originalRequest, YES) isEqual:@"SESSION_JOIN_LEGACY"], "native legacy join route is classified");
        PCRequire([PCLiveEndpointWithSessionMode(PCTask(@"/api/v2/live/join/?token=DO_NOT_LOG_PRIVATE_SENTINEL").originalRequest, YES)
            isEqual:@"SESSION_JOIN_LEGACY"], "verified native API base prefix is normalized without query leakage");
        PCRequire([PCLiveEndpointWithSessionMode(PCTask(@"/api/v2/live/join_check").originalRequest, YES)
            isEqual:@"SESSION_JOIN_CHECK"], "native prefixed check route supports trailing slash normalization");
        PCRequire(PCLiveEndpointWithSessionMode(PCTask(@"/not-api/v2/live/join/").originalRequest, YES) == nil &&
            PCLiveEndpointWithSessionMode(PCTask(@"/api/v2/live/join/extra").originalRequest, YES) == nil,
            "unknown prefixes and endpoint extensions stay excluded");
        NSURLRequest *captureRequest = PCTask(@"/api/v2/live/screenshot/?token=DO_NOT_LOG_PRIVATE_SENTINEL").originalRequest;
        PCRequire([PCLiveEndpointWithModes(captureRequest, NO, YES) isEqual:@"CAPTURE_SCREENSHOT"] &&
            PCLiveEndpointWithModes(captureRequest, YES, NO) == nil, "capture report requires its own opt-in");
        PCRequire([PCLiveEndpointWithModes(PCTask(@"/api/v2/live/update_screen_recording_state/").originalRequest, NO, YES)
            isEqual:@"CAPTURE_POLICY_UPDATE"], "capture policy route is distinguished from detection");
        PCRequire(PCLiveEndpointWithModes(PCTask(@"/api/v2/live/screenshot/extra").originalRequest, YES, YES) == nil &&
            PCLiveEndpointWithModes([NSURLRequest requestWithURL:[NSURL URLWithString:@"file:///v2/live/screenshot/"]], YES, YES) == nil,
            "unknown capture suffixes and local screenshot paths are excluded");
        NSMutableURLRequest *captureJSON = [captureRequest mutableCopy];
        captureJSON.HTTPMethod = @"POST";
        captureJSON.HTTPBody = PCJSON(@{@"type": @1, @"intercepted": @0, @"screen_recording_state": @2,
            @"role": @2, @"screenshot_way": @0, @"token": secret, @"session_id": secret, @"room_id": secret});
        [captureJSON setValue:secret forHTTPHeaderField:@"Authorization"];
        [captureJSON setValue:secret forHTTPHeaderField:@"X-Capture-Token"];
        [captureJSON setValue:@"1" forHTTPHeaderField:@"X-Screen-Recording"];
        NSData *originalBody = captureJSON.HTTPBody;
        NSDictionary *originalHeaders = captureJSON.allHTTPHeaderFields;
        NSDictionary *requestSummary = PCLiveCaptureRequestSummary(captureJSON);
        PCRequire([requestSummary[@"type"] isEqual:@1] && [requestSummary[@"intercepted"] isEqual:@0] &&
            [requestSummary[@"screen_recording_state"] isEqual:@2], "known capture request scalars are observed");
        PCRequire([requestSummary[@"captureHeaderCandidates"] isEqual:@2] && [requestSummary[@"captureHeaderTrueFlags"] isEqual:@1] &&
            [requestSummary[@"captureHeaderUnknown"] isEqual:@1], "header values and names are replaced with fixed aggregate metadata");
        PCRequire([requestSummary.description rangeOfString:secret].location == NSNotFound && requestSummary[@"token"] == nil &&
            requestSummary[@"session_id"] == nil && requestSummary[@"room_id"] == nil, "capture request identifiers and credentials never survive");
        PCRequire([captureJSON.HTTPBody isEqual:originalBody] && [captureJSON.allHTTPHeaderFields isEqual:originalHeaders],
            "request observation preserves exact bytes and headers");
        NSMutableURLRequest *signedQuery = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
            @"https://example.invalid/api/v2/live/screenshot/?token=eyJ.DO_NOT_LOG_PRIVATE_SENTINEL.signature&type=1&intercepted=1&screen_recording_state=2&state=1&screenshot_way=0&role=21&live_type=32&sign_type=live_slice"]];
        [signedQuery setValue:secret forHTTPHeaderField:@"Authorization"];
        NSURL *queryURL = signedQuery.URL;
        NSDictionary *queryHeaders = signedQuery.allHTTPHeaderFields;
        NSDictionary *signedSummary = PCLiveCaptureRequestSummary(signedQuery);
        NSDictionary *query = signedSummary[@"query"];
        PCRequire([signedSummary[@"method"] isEqual:@"GET"] && [signedSummary[@"format"] isEqual:@"empty"] &&
            [signedSummary[@"queryFormat"] isEqual:@"parsed"] && [query[@"type"] isEqual:@1] &&
            [query[@"intercepted"] isEqual:@1] && [query[@"screen_recording_state"] isEqual:@2] &&
            [query[@"state"] isEqual:@1] && [query[@"screenshot_way"] isEqual:@0] && [query[@"role"] isEqual:@21] &&
            [query[@"live_type"] isEqual:@32] && [query[@"knownLiveSlice"] isEqual:@YES] && query.count == 8,
            "signed GET query must retain only bounded fixed capture scalars");
        PCRequire([signedSummary.description rangeOfString:secret].location == NSNotFound && query[@"token"] == nil &&
            signedQuery.URL == queryURL && signedQuery.HTTPBody == nil && [signedQuery.HTTPMethod isEqual:@"GET"] &&
            [signedQuery.allHTTPHeaderFields isEqual:queryHeaders], "query observation changed a request or leaked signed values");
        signedQuery.HTTPMethod = @"POST";
        PCRequire([PCLiveCaptureRequestSummary(signedQuery)[@"method"] isEqual:@"POST"], "POST method enum differs");
        signedQuery.HTTPMethod = @"DO_NOT_LOG_PRIVATE_SENTINEL";
        PCRequire([PCLiveCaptureRequestSummary(signedQuery)[@"method"] isEqual:@"OTHER"] &&
            [PCLiveCaptureRequestSummary(signedQuery).description rangeOfString:secret].location == NSNotFound,
            "arbitrary method strings must map to a fixed enum");
        signedQuery.URL = [NSURL URLWithString:@"https://example.invalid/v2/live/x/?type=eyJ.DO_NOT_LOG_PRIVATE_SENTINEL.sig&intercepted=2&state=-1&role=22&live_type=33&screen_recording_state=1secret&sign_type=DO_NOT_LOG_PRIVATE_SENTINEL"];
        PCRequire([PCLiveCaptureRequestSummary(signedQuery)[@"query"] count] == 0,
            "query JWT and out-of-domain fixed values must remain opaque");
        NSString *longQueryURL = [@"https://example.invalid/v2/live/x/?token=" stringByAppendingString:
            [@"DO_NOT_LOG_PRIVATE_SENTINEL" stringByPaddingToLength:70 * 1024 withString:@"x" startingAtIndex:0]];
        signedQuery.URL = [NSURL URLWithString:longQueryURL];
        signedQuery.HTTPBody = PCJSON(@{@"intercepted": @1});
        NSDictionary *longQuerySummary = PCLiveCaptureRequestSummary(signedQuery);
        PCRequire([longQuerySummary[@"queryFormat"] isEqual:@"over_limit"] && [longQuerySummary[@"query"] count] == 0 &&
            [longQuerySummary[@"format"] isEqual:@"json"] && [longQuerySummary[@"intercepted"] isEqual:@1] &&
            [longQuerySummary.description rangeOfString:secret].location == NSNotFound && [signedQuery.URL.absoluteString isEqual:longQueryURL],
            "query URL cap must preserve independent body parsing and original URL");
        NSMutableArray *queryItems = [NSMutableArray arrayWithObject:@"intercepted=1"];
        for (NSUInteger index = 0; index < 127; index++) [queryItems addObject:@"token=DO_NOT_LOG_PRIVATE_SENTINEL"];
        signedQuery.URL = [NSURL URLWithString:[@"https://example.invalid/v2/live/x/?" stringByAppendingString:[queryItems componentsJoinedByString:@"&"]]];
        PCRequire([PCLiveCaptureRequestSummary(signedQuery)[@"query"][@"intercepted"] isEqual:@1], "query permits exactly 128 items");
        [queryItems addObject:@"state=1"];
        signedQuery.URL = [NSURL URLWithString:[@"https://example.invalid/v2/live/x/?" stringByAppendingString:[queryItems componentsJoinedByString:@"&"]]];
        NSDictionary *manyQuerySummary = PCLiveCaptureRequestSummary(signedQuery);
        PCRequire([manyQuerySummary[@"queryFormat"] isEqual:@"over_limit"] && [manyQuerySummary[@"query"] count] == 0,
            "query item count cap must reject 129 items before extracting values");
        [captureJSON setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        captureJSON.HTTPBody = [@"type=2&intercepted=1&screen_recording_state=1&role=2&token=DO_NOT_LOG_PRIVATE_SENTINEL" dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *formSummary = PCLiveCaptureRequestSummary(captureJSON);
        PCRequire([formSummary[@"format"] isEqual:@"form"] && [formSummary[@"type"] isEqual:@2] &&
            [formSummary[@"intercepted"] isEqual:@1] && [formSummary.description rangeOfString:secret].location == NSNotFound,
            "form decoding observes only allowlisted scalar values");
        captureJSON.HTTPBody = [NSMutableData dataWithLength:64 * 1024 + 1];
        PCRequire([PCLiveCaptureRequestSummary(captureJSON)[@"format"] isEqual:@"over_limit"], "request body inspection has a strict cap");
        PCRequire(PCLiveCaptureSmallInteger(@"1secret", 2) == nil && PCLiveCaptureSmallInteger(@(-1), 2) == nil &&
            PCLiveCaptureSmallInteger(@(NAN), 2) == nil && PCLiveCaptureSmallInteger(@(1.5), 2) == nil,
            "capture scalars reject nonnumeric or out-of-domain input");
        PCRequire([PCLiveRecordingPolicy(@{@"data": @{@"room": @{@"screen_recording_state": @2, @"token": secret}}}, 0) isEqual:@2] &&
            PCLiveRecordingPolicy(@{@"data": @{@"screen_recording_state": secret}}, 0) == nil &&
            PCLiveRecordingPolicy(@{@"screen_recording_state": @3}, 0) == nil,
            "only the known recording-policy enum survives response inspection");
        captureJSON.HTTPBody = PCJSON(@{@"sign_type": @"live_slice", @"filename": secret, @"session_id": secret});
        NSDictionary *slice = PCLiveCaptureRequestSummary(captureJSON);
        PCRequire([slice[@"knownLiveSlice"] isEqual:@YES] && [slice.description rangeOfString:secret].location == NSNotFound &&
            slice[@"filename"] == nil && slice[@"session_id"] == nil, "automatic snapshot presign is classified without filenames or session values");
        PCRequire(PCLiveEndpointWithSessionMode(PCTask(@"/v2/live/join/v2/extra").originalRequest, YES) == nil &&
            PCLiveEndpointWithSessionMode(PCTask(@"/v2/live/private/on/").originalRequest, YES) == nil, "session mode excludes unknown and private mutations");
        for (NSString *path in @[@"/v2/live/private/on/", @"/v2/live/comment/create/", @"/v1/pay/charge/live_recharge_bonus_action/", @"/v1/live_rec/follow_list/extra"]) {
            PCRequire(PCLiveEndpoint(PCTask(path).originalRequest) == nil, "room, private, chat, payment and unknown routes are excluded");
        }
        NSMutableURLRequest *mutation = [task.originalRequest mutableCopy];
        mutation.HTTPMethod = @"DELETE";
        PCRequire(PCLiveEndpoint(mutation) == nil, "mutation methods are excluded");

        AFURLSessionManager *first = [AFURLSessionManager new];
        _TtC9Alamofire15SessionDelegate *second = [_TtC9Alamofire15SessionDelegate new];
        NSData *bytes = PCJSON(fixture);
        PCReceive(first, task, [bytes subdataWithRange:NSMakeRange(0, bytes.length / 2)]);
        PCReceive(first, task, [bytes subdataWithRange:NSMakeRange(bytes.length / 2, bytes.length - bytes.length / 2)]);
        PCRequire(PCLiveState((NSURLSessionTask *)task, NO).buffer.length == bytes.length, "response chunks are buffered once");
        NSError *failure = [NSError errorWithDomain:@"NSURLErrorDomain" code:-1009 userInfo:@{@"secret": secret}];
        PCComplete(first, task, failure);
        PCRequire(PCFirstData == 2 && PCFirstCompletion == 1 && PCSeenError == failure, "first delegate original IMP and error are preserved");
        PCRequire(objc_getAssociatedObject(task, &PCLiveTaskStateKey) == nil, "completion releases task buffer");
        PCLiveTestTask *other = PCTask(@"/v1/live_rec/follow_list/");
        PCReceive(second, other, PCJSON(@{@"code": @0, @"data": @[]}));
        PCComplete(second, other, nil);
        PCRequire(PCSecondData == 1 && PCSecondCompletion == 1 && PCFirstData == 2, "second delegate uses its own original IMP");
        PCLiveTestTask *ignored = PCTask(@"/v2/live/private/on/");
        PCReceive(first, ignored, bytes);
        PCComplete(first, ignored, nil);
        PCRequire(objc_getAssociatedObject(ignored, &PCLiveTaskStateKey) == nil, "excluded routes never receive state");
        PCLiveTestTask *captureTask = PCTask(@"/api/v2/live/screenshot/");
        captureJSON.HTTPBody = PCJSON(@{@"type": @1, @"intercepted": @0, @"screen_recording_state": @1, @"token": secret});
        captureTask.originalRequest = [captureJSON copy];
        PCReceive(first, captureTask, PCJSON(@{@"code": @0, @"data": secret}));
        PCLiveDiagnosticState *captureState = PCLiveState((NSURLSessionTask *)captureTask, NO);
        PCRequire(PCLiveCaptureAPIDiagnosticsEnabled() ?
            ([captureState.captureRequest[@"type"] isEqual:@1] && captureState.captureSequence > 0) : captureState == nil,
            "real capture opt-in observes request metadata only in scope");
        PCComplete(first, captureTask, nil);
        PCRequire(objc_getAssociatedObject(captureTask, &PCLiveTaskStateKey) == nil, "capture task metadata is released after forwarding");
        PCLiveTestTask *join = PCTask(@"/v2/live/join/v2/");
        PCReceive(first, join, PCJSON(@{@"code": @6219, @"data": secret}));
        PCRequire(sessionMode ? PCLiveState((NSURLSessionTask *)join, NO).buffer.length > 0 :
            PCLiveState((NSURLSessionTask *)join, NO) == nil, "only opted-in sessions buffer the bounded response");
        NSUInteger beforeCompletion = PCFirstCompletion;
        PCComplete(first, join, failure);
        PCRequire(PCFirstCompletion == beforeCompletion + 1 && PCSeenError == failure &&
            objc_getAssociatedObject(join, &PCLiveTaskStateKey) == nil, "session forwarding preserves errors and frees state");

        PCLiveTestTask *large = PCTask(@"/v1/live_rec/follow_list/");
        PCReceive(second, large, [NSMutableData dataWithLength:PCLiveMaximumBytes]);
        PCRequire(PCLiveState((NSURLSessionTask *)large, NO).buffer.length == PCLiveMaximumBytes, "buffer permits exactly 512 KiB");
        PCReceive(second, large, [@"x" dataUsingEncoding:NSUTF8StringEncoding]);
        PCRequire(PCLiveState((NSURLSessionTask *)large, NO).tooLarge && PCLiveState((NSURLSessionTask *)large, NO).buffer == nil, "overflow immediately frees the payload");
        PCComplete(second, large, nil);
        PCRequire(objc_getAssociatedObject(large, &PCLiveTaskStateKey) == nil, "overflow state is released on completion");
        PCRequire([PCLiveErrorDomain([NSError errorWithDomain:@"NSURLErrorDomain" code:1 userInfo:nil]) isEqualToString:@"NSURLErrorDomain"], "known domain labels remain available");
        PCRequire([PCLiveErrorDomain([NSError errorWithDomain:secret code:1 userInfo:nil]) isEqualToString:@"other"], "arbitrary domains cannot leak private strings");
        PCRequire([PCLiveErrorDomain([NSError errorWithDomain:@"https://example.invalid/?token=private" code:1 userInfo:nil]) isEqualToString:@"other"], "URL-shaped error domains are redacted");
        puts("PASS: live discovery allowlist, redaction, known counts/types, capped buffers, per-class delegate preservation, no network traffic");
    }
    return 0;
}
