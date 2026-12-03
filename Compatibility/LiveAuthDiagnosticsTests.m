// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <os/log.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <stdio.h>
#import <stdarg.h>
#import <zlib.h>

static struct { struct mach_header_64 header; struct uuid_command uuid; struct build_version_command build; } PCAuthTestImage;
static const struct mach_header *PCAuthTestHeader(uint32_t index) { return index == 0 ? (const void *)&PCAuthTestImage : NULL; }
static NSMutableArray<NSDictionary *> *PCAuthTestLogs;
static NSMutableArray<NSNumber *> *PCAuthTestLogBytes;
static BOOL PCAuthTestThrowLog;
static void PCAuthTestLog(os_log_t log, const char *format, ...) {
    (void)log;
    if (strstr(format, "summary=") == NULL) return;
    if (PCAuthTestThrowLog) { PCAuthTestThrowLog = NO; @throw [NSException exceptionWithName:@"SyntheticLog" reason:nil userInfo:nil]; }
    va_list arguments; va_start(arguments, format);
    (void)va_arg(arguments, const char *); (void)va_arg(arguments, unsigned int);
    NSString *json = va_arg(arguments, id); va_end(arguments);
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *summary = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (summary != nil) { [PCAuthTestLogs addObject:summary]; [PCAuthTestLogBytes addObject:@(data.length)]; }
}

#define PC_LIVE_AUTH_DIAGNOSTICS_TEST 1
#define _dyld_get_image_header PCAuthTestHeader
#undef os_log
#define os_log(...) PCAuthTestLog(__VA_ARGS__)
#import "ClapperLiveAuthDiagnostics.m"
#undef _dyld_get_image_header

static NSUInteger PCAuthTestChecks, PCAuthTestGetterCalls, PCAuthTestReflectionCalls;
static BOOL PCAuthTestThrowGetter, PCAuthTestThrowNative;
static id PCAuthTestManager, PCAuthTestToken;
static NSString *const PCAuthTestSecret = @"FIXTURE_CREDENTIAL_PRIVATE_SENTINEL";
static NSString *const PCAuthTestUser = @"FIXTURE_IDENTITY_PRIVATE_SENTINEL";
static NSString *const PCAuthTestRoom = @"FIXTURE_ROOM_PRIVATE_SENTINEL";
static NSString *PCAuthTestSignatureOverride;
static void PCAuthTestRequire(BOOL condition, const char *label) {
    PCAuthTestChecks++; if (!condition) { fprintf(stderr,"FAIL: %s\n",label); exit(1); }
}
typedef struct { __unsafe_unretained id receiver, argument; SEL selector; NSInteger number; NSUInteger calls; } PCAuthTestCall;
static PCAuthTestCall PCAuthTestCalls[3];
static void PCAuthTestRecord(unsigned index, id receiver, SEL selector, id argument, NSInteger number) {
    PCAuthTestCall *call = &PCAuthTestCalls[index]; call->receiver=receiver; call->selector=selector; call->argument=argument;
    call->number=number; call->calls++;
    if (PCAuthTestThrowNative) @throw [NSException exceptionWithName:@"SyntheticNative" reason:nil userInfo:nil];
}
@interface IRTCCloud : NSObject
- (void)enterRoom:(id)params appScene:(NSInteger)scene;
- (void)switchRole:(NSInteger)role;
- (void)switchRole:(NSInteger)role privateMapKey:(id)key;
- (id)delegate;
@end
@implementation IRTCCloud
- (void)enterRoom:(id)params appScene:(NSInteger)scene { PCAuthTestRecord(0,self,_cmd,params,scene); }
- (void)switchRole:(NSInteger)role { PCAuthTestRecord(1,self,_cmd,nil,role); }
- (void)switchRole:(NSInteger)role privateMapKey:(id)key { PCAuthTestRecord(2,self,_cmd,key,role); }
- (id)delegate { return PCAuthTestManager; }
@end
@interface PCAuthTestOpaque : NSObject @end
@implementation PCAuthTestOpaque
- (NSString *)description { PCAuthTestRequire(NO,"opaque description inspected"); return nil; }
- (NSString *)debugDescription { PCAuthTestRequire(NO,"opaque debug description inspected"); return nil; }
- (BOOL)isKindOfClass:(Class)cls { (void)cls; PCAuthTestRequire(NO,"opaque object messaged"); return NO; }
@end
@interface PCClapperLiveAuthReflection : NSObject
+ (NSDictionary *)summaryForTokenInfo:(id)token sdkUserId:(id)user userSig:(id)signature privateMapKey:(id)key;
@end
@implementation PCClapperLiveAuthReflection
+ (NSDictionary *)summaryForTokenInfo:(id)token sdkUserId:(id)user userSig:(id)signature privateMapKey:(id)key {
    PCAuthTestReflectionCalls++;
    PCAuthTestRequire(token==PCAuthTestToken && user==PCAuthTestUser && signature==(PCAuthTestSignatureOverride ?: PCAuthTestSecret) && key==PCAuthTestSecret,"reflection receives exact opaque arguments");
    return @{@"modelKnown":@YES,@"uidMatches":@YES,@"platform":@1,@"latency":@2,@"ttlSeconds":@30,
        @"privateMapMatches":PCAuthTestSecret,@"rawCredential":PCAuthTestSecret,@"rawUser":PCAuthTestUser};
}
@end

static uint32_t PCAuthTestApp(id object, SEL selector) { (void)object;(void)selector;PCAuthTestGetterCalls++;return 1234; }
static uint32_t PCAuthTestRoomNumber(id object, SEL selector) { (void)object;(void)selector;PCAuthTestGetterCalls++;return 0; }
static NSInteger PCAuthTestRole(id object, SEL selector) { (void)object;(void)selector;PCAuthTestGetterCalls++;return 21; }
static int32_t PCAuthTestWrongRole(id object, SEL selector) { (void)object;(void)selector;PCAuthTestGetterCalls++;return 21; }
static id PCAuthTestObjectGetter(id object, SEL selector) {
    (void)object;PCAuthTestGetterCalls++;
    if (PCAuthTestThrowGetter) @throw [NSException exceptionWithName:@"SyntheticGetter" reason:nil userInfo:nil];
    const char *name=sel_getName(selector);
    if (!strcmp(name,"strRoomId")) return PCAuthTestRoom;
    if (!strcmp(name,"userId")) return PCAuthTestUser;
    if (!strcmp(name,"userSig")) return PCAuthTestSignatureOverride ?: PCAuthTestSecret;
    if (!strcmp(name,"privateMapKey")) return PCAuthTestSecret;
    return @"";
}
static Class PCAuthTestParamsClass(BOOL wrongGetter) {
    Class cls=objc_allocateClassPair(NSObject.class,"IRTCParams",0);
    PCAuthTestRequire(cls!=Nil,"params fixture registration");
    class_addMethod(cls,sel_registerName("sdkAppId"),(IMP)PCAuthTestApp,"I16@0:8");
    class_addMethod(cls,sel_registerName("roomId"),(IMP)PCAuthTestRoomNumber,"I16@0:8");
    class_addMethod(cls,sel_registerName("role"),wrongGetter?(IMP)PCAuthTestWrongRole:(IMP)PCAuthTestRole,wrongGetter?"i16@0:8":"q16@0:8");
    const char *objects[]={"strRoomId","userId","userSig","privateMapKey","bussInfo","streamId","userDefineRecordId"};
    for (unsigned i=0;i<7;i++) class_addMethod(cls,sel_registerName(objects[i]),(IMP)PCAuthTestObjectGetter,"@16@0:8");
    objc_registerClassPair(cls);return cls;
}
static void PCAuthTestManagerFixture(void) {
    Class cls=objc_allocateClassPair(NSObject.class,"_TtC7Clapper14TRTCRtcManager",0);
    class_addIvar(cls,"prefix",4,0,"[4C]");class_addIvar(cls,"clientRole",1,0,"C");
    class_addIvar(cls,"paddingBeforeCloud",19,0,"[19C]");class_addIvar(cls,"trtcCloud",8,3,"@");
    for (unsigned i=0;i<38;i++) { char name[32];snprintf(name,sizeof(name),"fixture%u",i);class_addIvar(cls,name,1,0,"C"); }
    class_addIvar(cls,"paddingA",107,0,"[107C]");class_addIvar(cls,"userRole",1,0,"C");
    class_addIvar(cls,"paddingB",30,0,"[30C]");class_addIvar(cls,"tokenInfo",8,3,"@");class_addIvar(cls,"tail",240,0,"[240C]");
    objc_registerClassPair(cls);PCAuthTestRequire(class_getInstanceSize(cls)==464,"manager fixture exact layout");
    PCAuthTestManager=[cls new];PCAuthTestToken=[PCAuthTestOpaque new];
    uint8_t *storage=(__bridge void *)PCAuthTestManager;storage[12]=1;storage[185]=1;
    __unsafe_unretained id token=PCAuthTestToken;memcpy(storage+216,&token,sizeof(token));
}
static void PCAuthTestSetMainCloud(id cloud) {
    PCAuthTestRequire(ivar_getOffset(class_getInstanceVariable(object_getClass(PCAuthTestManager),"trtcCloud"))==32,"manager main cloud fixture offset");
    __unsafe_unretained id mainCloud=cloud;
    memcpy((uint8_t *)(__bridge void *)PCAuthTestManager+32,&mainCloud,sizeof(mainCloud));
}
static void PCAuthTestImageFixture(void) {
    memset(&PCAuthTestImage,0,sizeof(PCAuthTestImage));PCAuthTestImage.header.magic=MH_MAGIC_64;
    PCAuthTestImage.header.cputype=CPU_TYPE_ARM64;PCAuthTestImage.header.filetype=MH_EXECUTE;
    PCAuthTestImage.header.ncmds=2;PCAuthTestImage.header.sizeofcmds=sizeof(PCAuthTestImage.uuid)+sizeof(PCAuthTestImage.build);
    PCAuthTestImage.uuid.cmd=LC_UUID;PCAuthTestImage.uuid.cmdsize=sizeof(PCAuthTestImage.uuid);
    const uint8_t uuid[]={0x41,0x54,0x7d,0x17,0x52,0x0b,0x3b,0x33,0x87,0x72,0xc8,0x21,0xe0,0x60,0x8f,0x6e};
    memcpy(PCAuthTestImage.uuid.uuid,uuid,sizeof(uuid));PCAuthTestImage.build.cmd=LC_BUILD_VERSION;
    PCAuthTestImage.build.cmdsize=sizeof(PCAuthTestImage.build);PCAuthTestImage.build.platform=PLATFORM_MACCATALYST;
}
static void PCAuthTestRedacted(NSDictionary *summary) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:summary options:0 error:NULL];
    NSString *json=[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];
    for (NSString *s in @[PCAuthTestSecret,PCAuthTestUser,PCAuthTestRoom,@"rawCredential",@"rawUser"])
        PCAuthTestRequire([json rangeOfString:s].location==NSNotFound,"observer redacts credentials and identities");
}

// Independent enumeration without production depth, leaf or chunk limits.
static void PCAuthTestExpectedLeaves(id value, NSString *path, NSMutableDictionary *leaves) {
    if ([value isKindOfClass:NSDictionary.class]) {
        for (NSString *key in value) {
            NSString *next=path.length ? [path stringByAppendingFormat:@".%@",key] : key;
            PCAuthTestExpectedLeaves(value[key],next,leaves);
        }
    } else {
        PCAuthTestRequire([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class],"fixture has scalar leaves");
        leaves[path]=value;
    }
}

static NSString *PCAuthTestUnsignedTicket(uint64_t issued,uint64_t duration) {
    // This compressed JSON is deliberately unsigned and cannot authenticate.
    NSDictionary *claims=@{@"TLS.ver":@"2.0",@"TLS.identifier":PCAuthTestUser,@"TLS.sdkappid":@1234,
        @"TLS.time":@(issued),@"TLS.expire":@(duration),@"TLS.sig":@"SYNTHETIC_NOT_A_SIGNATURE"};
    NSData *json=[NSJSONSerialization dataWithJSONObject:claims options:NSJSONWritingSortedKeys error:NULL];
    uLongf length=compressBound((uLong)json.length);NSMutableData *compressed=[NSMutableData dataWithLength:length];
    PCAuthTestRequire(compress2(compressed.mutableBytes,&length,json.bytes,(uLong)json.length,Z_BEST_SPEED)==Z_OK,"unsigned fixture compression");
    compressed.length=length;
    NSString *encoded=[compressed base64EncodedStringWithOptions:0];
    encoded=[encoded stringByReplacingOccurrencesOfString:@"+" withString:@"*"];
    encoded=[encoded stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    return [encoded stringByReplacingOccurrencesOfString:@"=" withString:@"_"];
}

static void PCAuthTestChunks(IRTCCloud *cloud,id params) {
    PCAuthTestSignatureOverride=PCAuthTestUnsignedTicket(1699999990,120);
    NSDictionary *summary=PCAuthParamsSummary(cloud,params,1,1700000000);
    PCAuthTestRequire([summary[@"paramsKnown"] boolValue] && [summary[@"userSig"][@"parseStatus"] isEqual:@"parsed"],"complete params fixture has decoded claims");
    PCAuthTestRequire([summary[@"userSig"][@"remainingSeconds"] isEqual:@110] &&
        [summary[@"source"][@"dto"][@"ttlSeconds"] isEqual:@30],"fixture carries distinct ticket and DTO expiry");
    PCAuthTestRequire([summary[@"source"][@"sourceIsMainCloud"] boolValue] &&
        [summary[@"source"][@"dtoComparisonApplicable"] boolValue],"main cloud DTO comparison applies");
    NSUInteger reflections=PCAuthTestReflectionCalls;
    NSString *primarySignature=PCAuthTestSignatureOverride;
    PCAuthTestSignatureOverride=PCAuthTestUnsignedTicket(1699999980,240);
    IRTCCloud *secondary=[IRTCCloud new];
    NSDictionary *secondarySummary=PCAuthParamsSummary(secondary,params,1,1700000000);
    NSDictionary *source=secondarySummary[@"source"];
    PCAuthTestRequire([source[@"managerKnown"] boolValue] && ![source[@"sourceIsMainCloud"] boolValue] &&
        ![source[@"dtoComparisonApplicable"] boolValue],"secondary cloud shares manager without primary comparison");
    PCAuthTestRequire(source[@"dto"]==nil && ![source[@"roleMappingKnown"] boolValue] &&
        ![source[@"roleMappingMatches"] boolValue] && PCAuthTestReflectionCalls==reflections,"secondary cloud never invokes primary DTO reflection");
    PCAuthTestRequire([secondarySummary[@"userSig"][@"parseStatus"] isEqual:@"parsed"] &&
        [secondarySummary[@"userSig"][@"remainingSeconds"] isEqual:@220] &&
        [secondarySummary[@"userSig"][@"userMatch"] boolValue] &&
        [secondarySummary[@"userSig"][@"sdkAppIdMatch"] boolValue],"secondary cloud inspects its own distinct current ticket");
    PCAuthTestRedacted(secondarySummary);
    PCAuthTestSignatureOverride=primarySignature;
    NSData *large=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingSortedKeys error:NULL];
    PCAuthTestRequire(large.length>1024,"fixture exercises unified log truncation size");
    NSMutableDictionary *expected=[NSMutableDictionary new];PCAuthTestExpectedLeaves(summary,@"",expected);
    NSUInteger start=PCAuthTestLogs.count;PCAuthEmit("chunk_fixture",777,summary);
    NSUInteger count=PCAuthTestLogs.count-start;
    PCAuthTestRequire(count>1 && count==(expected.count+7)/8,"every expected chunk was emitted");
    NSMutableDictionary *rebuilt=[NSMutableDictionary new];
    for(NSUInteger index=0;index<count;index++) {
        NSDictionary *part=PCAuthTestLogs[start+index];
        PCAuthTestRequire([PCAuthTestLogBytes[start+index] unsignedIntegerValue]<=768,"each emitted JSON fits byte limit");
        PCAuthTestRequire([part[@"chunk"] unsignedIntegerValue]==index+1 && [part[@"chunks"] unsignedIntegerValue]==count,"chunk sequence is complete and ordered");
        PCAuthTestRequire(part.count>=3 && part.count<=10,"chunk contains at most eight data leaves");
        for(NSString *path in part) {
            if([path isEqual:@"chunk"] || [path isEqual:@"chunks"])continue;
            PCAuthTestRequire(expected[path]!=nil && rebuilt[path]==nil,"chunk leaf is expected and unique");
            rebuilt[path]=part[path];
        }
        PCAuthTestRedacted(part);
    }
    PCAuthTestRequire([rebuilt isEqual:expected],"reassembly preserves every source leaf and value");
    PCAuthTestRequire([rebuilt[@"userSig.remainingSeconds"] isEqual:@110] &&
        [rebuilt[@"source.dto.ttlSeconds"] isEqual:@30] && [rebuilt[@"userSig.timeKnown"] boolValue] &&
        [rebuilt[@"userSig.userMatch"] boolValue] && [rebuilt[@"userSig.sdkAppIdMatch"] boolValue] &&
        [rebuilt[@"userSig.signatureCheck"] isEqual:@"not_performed"],"identity and expiry fields survive chunking");
    [PCAuthTestLogs removeObjectsInRange:NSMakeRange(start,count)];
    [PCAuthTestLogBytes removeObjectsInRange:NSMakeRange(start,count)];PCAuthTestSignatureOverride=nil;
}
static void (*PCAuthTestOuterOriginal)(id,SEL,id,NSInteger);
static NSUInteger PCAuthTestOuterCalls;
static void PCAuthTestOuter(id cloud,SEL selector,id params,NSInteger scene) { PCAuthTestOuterCalls++;PCAuthTestOuterOriginal(cloud,selector,params,scene); }

int main(int argc,const char **argv) {
    @autoreleasepool {
        PCAuthTestRequire(argc==2,"test mode supplied");NSString *mode=[NSString stringWithUTF8String:argv[1]];
        BOOL wrongGetter=[mode isEqual:@"wrong-getter"],enabled=[mode isEqual:@"enabled"]||wrongGetter;
        PCAuthTestLogs=[NSMutableArray new];PCAuthTestLogBytes=[NSMutableArray new];PCAuthTestImageFixture();
        PCAuthTestRequire(PCAuthKnownImage(&PCAuthTestImage.header),"known executable accepted");
        PCAuthTestImage.uuid.uuid[0]^=1;PCAuthTestRequire(!PCAuthKnownImage(&PCAuthTestImage.header),"wrong UUID rejected");PCAuthTestImage.uuid.uuid[0]^=1;
        PCAuthTestImage.build.platform=PLATFORM_IOS;PCAuthTestRequire(!PCAuthKnownImage(&PCAuthTestImage.header),"wrong platform rejected");PCAuthTestImage.build.platform=PLATFORM_MACCATALYST;
        PCAuthTestImage.uuid.cmdsize=9;PCAuthTestRequire(!PCAuthKnownImage(&PCAuthTestImage.header),"unaligned load command rejected");PCAuthTestImage.uuid.cmdsize=sizeof(PCAuthTestImage.uuid);
        PCAuthTestRequire(!PCAuthKnownImage(NULL),"missing executable rejected");
        if ([mode isEqual:@"wrong-image"])PCAuthTestImage.uuid.uuid[0]^=1;
        Class paramsClass=PCAuthTestParamsClass(wrongGetter);PCAuthTestManagerFixture();IRTCCloud *cloud=[IRTCCloud new];PCAuthTestSetMainCloud(cloud);id params=[paramsClass new];id opaque=[PCAuthTestOpaque new];
        Class subclass=objc_allocateClassPair(paramsClass,"PCAuthTestParamsSubclass",0);objc_registerClassPair(subclass);
        NSUInteger before=PCAuthTestGetterCalls;
        PCAuthTestRequire(![PCAuthParamsSummary(cloud,[subclass new],1,1700000000)[@"paramsKnown"]boolValue]&&PCAuthTestGetterCalls==before,"params subclass rejected without getters");
        NSDictionary *summary=PCAuthParamsSummary(cloud,params,1,1700000000);PCAuthTestRedacted(summary);
        PCAuthTestRequire([summary[@"paramsKnown"]boolValue]==!wrongGetter,"getter ABI gates parameter reading");
        if (wrongGetter)PCAuthTestRequire(PCAuthTestGetterCalls==before,"all getter metadata validated before invocation");
        else {
            PCAuthTestRequire([summary[@"source"][@"managerKnown"]boolValue],"known manager layout read");
            PCAuthTestRequire([summary[@"source"][@"dto"][@"uidMatches"]boolValue]&&summary[@"source"][@"dto"][@"privateMapMatches"]==nil,"reflection allowlist enforces NSNumber");
        }
        if([mode isEqual:@"enabled"])PCAuthTestChunks(cloud,params);
        SEL selectors[]={@selector(enterRoom:appScene:),@selector(switchRole:),@selector(switchRole:privateMapKey:)};IMP originals[3];
        for(unsigned i=0;i<3;i++)originals[i]=class_getMethodImplementation(IRTCCloud.class,selectors[i]);
        PCAuthTestRequire(PCAuthScope()==(![mode isEqual:@"disabled"]&&![mode isEqual:@"wrong-app"]&&![mode isEqual:@"wrong-version"]&&![mode isEqual:@"wrong-build"]),"opt in and version scope");
        PCAuthInstall();
        for(unsigned i=0;i<3;i++)PCAuthTestRequire((class_getMethodImplementation(IRTCCloud.class,selectors[i])!=originals[i])==enabled,"install scope leaves native methods intact");
        NSInteger wide=(NSInteger)UINT32_MAX+123;
        [cloud enterRoom:opaque appScene:-wide];[cloud switchRole:wide];[cloud switchRole:-wide privateMapKey:opaque];
        PCAuthTestRequire(PCAuthTestCalls[0].calls==1&&PCAuthTestCalls[0].argument==opaque&&PCAuthTestCalls[0].number==-wide,"enter forwards opaque arguments once");
        PCAuthTestRequire(PCAuthTestCalls[1].calls==1&&PCAuthTestCalls[1].number==wide,"role forwards wide integer once");
        PCAuthTestRequire(PCAuthTestCalls[2].calls==1&&PCAuthTestCalls[2].argument==opaque&&PCAuthTestCalls[2].number==-wide,"role key forwards opaque argument once");
        if(enabled) {
            PCAuthTestThrowGetter=YES;[cloud enterRoom:params appScene:1];PCAuthTestThrowGetter=NO;
            PCAuthTestRequire(PCAuthTestCalls[0].calls==2,"inspection exception does not skip enter");
            PCAuthTestThrowLog=YES;[cloud switchRole:21];PCAuthTestRequire(PCAuthTestCalls[1].calls==2,"logging exception does not skip role");
            PCAuthTestThrowLog=YES;[cloud switchRole:20 privateMapKey:PCAuthTestSecret];PCAuthTestRequire(PCAuthTestCalls[2].calls==2,"logging exception does not skip role key");
            PCAuthTestThrowNative=YES;BOOL caught=NO;
            @try{[cloud enterRoom:opaque appScene:1];}@catch(NSException *exception){caught=[exception.name isEqual:@"SyntheticNative"];}
            PCAuthTestThrowNative=NO;PCAuthTestRequire(caught&&PCAuthTestCalls[0].calls==3,"native exception propagates once");
            PCAuthTestOuterOriginal=(void *)class_getMethodImplementation(IRTCCloud.class,selectors[0]);
            Method method=class_getInstanceMethod(IRTCCloud.class,selectors[0]);class_replaceMethod(IRTCCloud.class,selectors[0],(IMP)PCAuthTestOuter,method_getTypeEncoding(method));
            PCAuthInstall();PCAuthTestRequire(class_getMethodImplementation(IRTCCloud.class,selectors[0])==(IMP)PCAuthTestOuter,"reinstall preserves later outer hook");
            [cloud enterRoom:opaque appScene:1];PCAuthTestRequire(PCAuthTestOuterCalls==1&&PCAuthTestCalls[0].calls==4,"reinstall has no recursive cycle");
            for(unsigned i=0;i<70;i++)[cloud enterRoom:opaque appScene:1];
            PCAuthTestRequire(PCAuthTestCalls[0].calls==74,"diagnostic emission cap never suppresses native calls");
        } else PCAuthTestRequire(PCAuthTestLogs.count==0,"disabled mode emits no summaries");
        for(NSDictionary *entry in PCAuthTestLogs)PCAuthTestRedacted(entry);
        printf("LiveAuthDiagnosticsTests PASS %s (%lu checks)\n",argv[1],(unsigned long)PCAuthTestChecks);
    }return 0;
}
