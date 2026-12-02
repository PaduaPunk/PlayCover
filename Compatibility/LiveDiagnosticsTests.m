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

#import "ClapperLiveDiagnostics.m"

@interface PCLiveTestTask : NSObject
@property(nonatomic, strong) NSURLRequest *originalRequest;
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

int main(void) {
    @autoreleasepool {
        PCRequire(PCLiveHooks == nil, "another bundle must not install diagnostics automatically");
        PCLiveHooks = [NSMutableArray new];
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
        PCRequire([PCLiveJSONSummary([secret dataUsingEncoding:NSUTF8StringEncoding], NO)[@"body"] isEqual:@"non_json"], "non JSON bodies are never logged");
        PCRequire([PCLiveJSONSummary(PCJSON(@[]), NO)[@"listCounts"][@"root"] isEqual:@0], "empty root list is distinguished");

        PCLiveTestTask *task = PCTask(@"/v2/live/recommend_live_join/v2/?token=DO_NOT_LOG_PRIVATE_SENTINEL");
        PCRequire([PCLiveEndpoint(task.originalRequest) isEqual:@"RECOMMEND"], "exact recommendation path is recognized without logging its query");
        for (NSString *path in @[@"/v2/live/join/v2/", @"/v2/live/private/on/", @"/v2/live/comment/create/", @"/v1/pay/charge/live_recharge_bonus_action/", @"/v1/live_rec/follow_list/extra"]) {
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
        PCLiveTestTask *ignored = PCTask(@"/v2/live/join/v2/");
        PCReceive(first, ignored, bytes);
        PCComplete(first, ignored, nil);
        PCRequire(objc_getAssociatedObject(ignored, &PCLiveTaskStateKey) == nil, "excluded routes never receive state");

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
