// SPDX-License-Identifier: GPL-3.0-or-later
// User-initiated recording of received Live media. No screen/microphone capture.
#import "ClapperLiveRecording.h"
#import "ClapperRecordingSave.h"
#import "ClapperRecordingRecovery.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>

static NSString *const PCRecordingMenuID = @"io.playcover.clapper.recording-menu";
static NSString *const PCRecordingDirectoryKey = @"io.playcover.clapper.recording-directory";
static NSString *const PCRecordingModeKey = @"io.playcover.clapper.recording-mode";
static NSMutableArray *PCRecordingObservers;

NSError *PCLiveRecordingError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"io.playcover.clapper.recording" code:code
        userInfo:@{NSLocalizedDescriptionKey:message}];
}
static BOOL PCRecordingScope(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.newsclapper.video"];
}
static UIViewController *PCRecordingPresenter(void) {
    if (!NSThread.isMainThread || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return nil;
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow && !candidate.hidden) {
                if (window != nil && window != candidate) return nil;
                window = candidate;
            }
        }
    }
    UIViewController *controller = window.rootViewController;
    for (NSUInteger depth = 0; controller != nil && depth < 32; depth++) {
        UIViewController *next = controller.presentedViewController;
        if (next == nil && [controller isKindOfClass:UINavigationController.class]) next = ((UINavigationController *)controller).visibleViewController;
        if (next == nil && [controller isKindOfClass:UITabBarController.class]) next = ((UITabBarController *)controller).selectedViewController;
        if (next == nil || next == controller) break;
        controller = next;
    }
    if (controller.viewIfLoaded.window != window || [controller isKindOfClass:UIAlertController.class] ||
        controller.isBeingDismissed || controller.isBeingPresented || controller.transitionCoordinator != nil) return nil;
    return controller;
}

@protocol PCRecordingSavePanel <NSObject>
+ (instancetype)savePanel;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *message;
@property(nonatomic, copy) NSString *nameFieldStringValue;
@property(nonatomic, copy) NSArray<NSString *> *allowedFileTypes;
@property(nonatomic) BOOL canCreateDirectories;
@property(nonatomic) BOOL allowsOtherFileTypes;
@property(nonatomic, copy) NSURL *directoryURL;
@property(nonatomic, readonly, copy) NSURL *URL;
- (void)beginWithCompletionHandler:(void (^)(NSInteger result))handler;
@end
@protocol PCRecordingMenuItem;
@protocol PCRecordingMenu <NSObject>
- (instancetype)initWithTitle:(NSString *)title;
@property(nonatomic, readonly) NSArray<id<PCRecordingMenuItem>> *itemArray;
- (void)addItem:(id<PCRecordingMenuItem>)item;
@end
@protocol PCRecordingMenuItem <NSObject>
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, strong) id target;
@property(nonatomic) SEL action;
@property(nonatomic) NSInteger state;
@property(nonatomic, strong) id<PCRecordingMenu> submenu;
@end

@interface PCLiveRecordingController : NSObject
@property(nonatomic, strong) NSMutableArray<id<PCLiveRecordingBackend>> *backends;
@property(nonatomic, strong) id<PCLiveRecordingBackend> activeBackend;
@property(nonatomic, strong) id<PCRecordingSavePanel> panel;
@property(nonatomic, strong) NSURL *workingDirectory;
@property(nonatomic, strong) NSURL *workingURL;
@property(nonatomic, strong) NSURL *destination;
@property(nonatomic, strong) NSURL *lastSavedURL;
@property(nonatomic, strong) NSDictionary *destinationState;
@property(nonatomic) BOOL recording;
@property(nonatomic) BOOL finishing;
@property(nonatomic) BOOL choosing;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) PCLiveRecordingVideoMode videoMode;
@property(nonatomic, strong) id<PCRecordingMenuItem> primaryItem;
@property(nonatomic, strong) id<PCRecordingMenuItem> allItem;
@property(nonatomic, strong) id<PCRecordingMenuItem> statusItem;
@property(nonatomic, strong) id<PCRecordingMenuItem> pendingItem;
@property(nonatomic, strong) id<PCRecordingMenuItem> topItem;
- (id<PCLiveRecordingBackend>)availableBackend;
- (void)start:(id)sender;
- (void)stop:(id)sender;
- (void)savePending:(id)sender;
- (void)reveal:(id)sender;
- (void)finishGeneration:(NSUInteger)generation error:(NSError *)error;
- (void)installMenu;
- (void)updateStatus;
- (void)saveWorkingToDestination;
- (void)saveWorkingToDestinationContinuingPending:(BOOL)continuePending;
- (void)restorePendingRecording;
- (NSArray<NSURL *> *)pendingRecordings;
- (BOOL)hasRecordingPresenter;
@end
static PCLiveRecordingController *PCRecordingController;
static PCLiveRecordingController *PCRecordingShared(void) {
    if (PCRecordingController == nil) {
        PCRecordingController = [PCLiveRecordingController new];
        PCRecordingController.backends = [NSMutableArray new];
        PCRecordingController.videoMode = [NSUserDefaults.standardUserDefaults integerForKey:PCRecordingModeKey] == 1 ?
            PCLiveRecordingVideoModeAllVisible : PCLiveRecordingVideoModePrimary;
        [PCRecordingController restorePendingRecording];
    }
    return PCRecordingController;
}

void PCRegisterLiveRecordingBackend(id<PCLiveRecordingBackend> backend) {
    if (!PCRecordingScope() || backend == nil) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ PCRegisterLiveRecordingBackend(backend); });
        return;
    }
    PCLiveRecordingController *controller = PCRecordingShared();
    if (![controller.backends containsObject:backend]) [controller.backends addObject:backend];
}
BOOL PCLiveRecordingIsActive(void) {
    return PCRecordingScope() && NSThread.isMainThread &&
        (PCRecordingController.recording || PCRecordingController.finishing);
}
void PCStopLiveRecordingForSourceChange(id<PCLiveRecordingBackend> backend) {
    if (!PCRecordingScope()) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ PCStopLiveRecordingForSourceChange(backend); });
        return;
    }
    if (PCRecordingController.activeBackend == backend && PCRecordingController.recording) [PCRecordingController stop:nil];
}

static NSDictionary *PCRecordingFileState(NSURL *url) {
    return PCRecordingDestinationState(url);
}

@implementation PCLiveRecordingController
- (NSArray<NSURL *> *)pendingRecordings {
    NSArray<NSURL *> *files = PCFindPendingLiveRecordings();
    if (!(self.recording || self.finishing) || self.workingURL == nil) return files;
    return [files filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL *url, __unused NSDictionary *bindings) {
        return ![url isEqual:self.workingURL];
    }]];
}
- (void)restorePendingRecording {
    if (!PCRecordingScope() || self.recording || self.finishing || self.workingURL != nil) return;
    NSURL *pending = PCFindPendingLiveRecording();
    if (pending != nil) {
        self.workingURL = pending;
        self.workingDirectory = pending.URLByDeletingLastPathComponent;
    }
}
- (BOOL)hasRecordingPresenter { return PCRecordingPresenter() != nil; }
- (id<PCLiveRecordingBackend>)availableBackend {
    if (!NSThread.isMainThread) return nil;
    id<PCLiveRecordingBackend> result = nil;
    CGFloat largest = 0;
    for (id<PCLiveRecordingBackend> backend in self.backends) {
        CGFloat area = [backend visibleVideoArea];
        if (isfinite(area) && area > largest) { largest = area; result = backend; }
    }
    return result;
}
- (void)alert:(NSString *)title message:(NSString *)message {
    UIViewController *presenter = PCRecordingPresenter();
    if (presenter == nil) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Entendido" style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}
- (void)chooseDestination:(void (^)(NSURL *url))completion {
    Class<PCRecordingSavePanel> panelClass = NSClassFromString(@"NSSavePanel");
    if (panelClass == Nil || ![(id)panelClass respondsToSelector:@selector(savePanel)]) {
        [self alert:@"Guardar grabación" message:@"No se pudo abrir el selector de archivos de macOS."];
        return;
    }
    self.choosing = YES;
    id<PCRecordingSavePanel> panel = [panelClass savePanel];
    self.panel = panel;
    panel.title = @"Guardar grabación del live";
    panel.message = self.videoMode == PCLiveRecordingVideoModeAllVisible ?
        @"Todos los participantes visibles y el audio, en MP4 sin la interfaz." : @"Vídeo principal y audio, en MP4 sin la interfaz.";
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd-HH-mm-ss";
    panel.nameFieldStringValue = [NSString stringWithFormat:@"Grabacion-%@.mp4", [formatter stringFromDate:NSDate.date]];
    panel.allowedFileTypes = @[@"mp4"];
    panel.allowsOtherFileTypes = NO;
    panel.canCreateDirectories = YES;
    NSString *directory = [NSUserDefaults.standardUserDefaults stringForKey:PCRecordingDirectoryKey];
    if (directory.length > 0) panel.directoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
    [panel beginWithCompletionHandler:^(NSInteger response) {
        NSURL *url = response == 1 ? panel.URL : nil;
        self.panel = nil;
        self.choosing = NO;
        if (url.isFileURL && [url.pathExtension.lowercaseString isEqualToString:@"mp4"]) completion(url);
        [self updateStatus];
    }];
    [self updateStatus];
}
- (void)start:(id)sender {
    (void)sender;
    if (!PCRecordingScope() || !NSThread.isMainThread || self.recording || self.finishing || self.choosing) return;
    id<PCLiveRecordingBackend> backend = [self availableBackend];
    if (backend == nil || ![self hasRecordingPresenter]) return;
    [self chooseDestination:^(NSURL *destination) {
        if ([self availableBackend] != backend || [backend visibleVideoArea] <= 0) {
            [self alert:@"El directo cambió" message:@"Vuelve al live que quieras grabar e inicia de nuevo la grabación."];
            return;
        }
        NSError *error = nil;
        NSURL *directory = PCCreatePendingRecordingDirectory(&error);
        if (directory == nil) {
            [self alert:@"No se pudo iniciar" message:@"No hay espacio o permiso para crear el archivo temporal."];
            return;
        }
        self.workingDirectory = directory;
        self.workingURL = [directory URLByAppendingPathComponent:@"recording.mp4"];
        self.destination = destination;
        self.destinationState = PCRecordingFileState(destination);
        self.activeBackend = backend;
        backend.recordingVideoMode = self.videoMode;
        self.recording = YES;
        NSUInteger generation = ++self.generation;
        BOOL started = [backend startToURL:self.workingURL completion:^(NSError *failure) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self finishGeneration:generation error:failure]; });
        } error:&error];
        if (!started) {
            self.recording = NO;
            self.activeBackend = nil;
            [NSFileManager.defaultManager removeItemAtURL:directory error:NULL];
            self.workingDirectory = nil;
            self.workingURL = nil;
            self.destination = nil;
            self.destinationState = nil;
            self.generation++;
            [self restorePendingRecording];
            [self alert:@"No se pudo iniciar" message:error.localizedDescription ?: @"Este directo no ofrece una fuente de grabación compatible."];
        }
        [self updateStatus];
    }];
}
- (void)stop:(id)sender {
    (void)sender;
    if (!PCRecordingScope() || !NSThread.isMainThread || !self.recording || self.finishing) return;
    self.recording = NO;
    self.finishing = YES;
    [self updateStatus];
    [self.activeBackend stop];
}
- (void)finishGeneration:(NSUInteger)generation error:(NSError *)error {
    if (self.generation != generation || self.activeBackend == nil) return;
    self.recording = NO;
    self.finishing = YES;
    self.activeBackend = nil;
    [self updateStatus];
    if (error != nil) {
        self.finishing = NO;
        NSNumber *size = nil;
        [self.workingURL getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
        if (size.unsignedLongLongValue == 0) {
            // A native SDK can deliver its final file after a close timeout.
            // Keep this private UUID directory so its late callback can still
            // publish into persistent staging. Empty files never join the queue.
            self.workingURL = nil;
            self.workingDirectory = nil;
        }
        [self alert:@"Grabación interrumpida" message:error.localizedDescription ?: @"No se pudo completar la grabación."];
        [self updateStatus];
        return;
    }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:self.workingURL options:nil];
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *video, NSError *videoError) {
        [asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *audio, NSError *audioError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.generation != generation) return;
                self.finishing = NO;
                if (videoError != nil || audioError != nil || video.count == 0 || audio.count == 0) {
                    [self alert:@"Grabación incompleta" message:@"No se recibieron ambas pistas de audio y vídeo. El archivo parcial sigue disponible en Guardar grabación pendiente."];
                    [self updateStatus];
                    return;
                }
                [self saveWorkingToDestination];
            });
        }];
    }];
}
- (void)saveWorkingToDestination {
    [self saveWorkingToDestinationContinuingPending:NO];
}
- (void)saveWorkingToDestinationContinuingPending:(BOOL)continuePending {
    if (self.workingURL == nil || self.destination == nil) return;
    NSURL *destination = self.destination;
    NSURL *source = self.workingURL;
    NSDictionary *expected = self.destinationState;
    self.finishing = YES;
    [self updateStatus];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *failure = nil;
        PCSaveCompletedRecording(source, destination, expected, &failure);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.finishing = NO;
            if (failure != nil) {
                [self alert:@"Guardar grabación" message:failure.localizedDescription];
            } else {
                self.lastSavedURL = destination;
                [NSUserDefaults.standardUserDefaults setObject:destination.URLByDeletingLastPathComponent.path forKey:PCRecordingDirectoryKey];
                [NSFileManager.defaultManager removeItemAtURL:self.workingDirectory error:NULL];
                self.workingURL = nil;
                self.workingDirectory = nil;
                self.destination = nil;
                self.destinationState = nil;
                [self restorePendingRecording];
            }
            [self updateStatus];
            // Each next clip still gets its own user-selected Save dialog.
            // Cancelling or a failed export stops the sequence without removing
            // any remaining staging files.
            if (failure == nil && continuePending && self.workingURL != nil) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self savePending:nil]; });
            }
        });
    });
}
- (void)savePending:(id)sender {
    (void)sender;
    if (!PCRecordingScope() || !NSThread.isMainThread) return;
    if (self.recording || self.finishing || self.choosing) return;
    NSURL *oldest = self.pendingRecordings.firstObject;
    if (oldest == nil) return;
    self.workingURL = oldest;
    self.workingDirectory = oldest.URLByDeletingLastPathComponent;
    self.destination = nil;
    self.destinationState = nil;
    [self chooseDestination:^(NSURL *url) {
        self.destination = url;
        self.destinationState = PCRecordingFileState(url);
        [self saveWorkingToDestinationContinuingPending:YES];
    }];
}
- (void)reveal:(id)sender {
    (void)sender;
    if (!PCRecordingScope() || !NSThread.isMainThread) return;
    if (!self.lastSavedURL.isFileURL) return;
    Class workspaceClass = NSClassFromString(@"NSWorkspace");
    SEL shared = NSSelectorFromString(@"sharedWorkspace");
    SEL reveal = NSSelectorFromString(@"activateFileViewerSelectingURLs:");
    id workspace = [workspaceClass respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(workspaceClass, shared) : nil;
    if ([workspace respondsToSelector:reveal]) ((void (*)(id, SEL, id))objc_msgSend)(workspace, reveal, @[self.lastSavedURL]);
}
- (void)updateStatus {
    NSUInteger pendingCount = self.pendingRecordings.count;
    self.topItem.title = self.recording ? @"Grabación ●" : self.finishing ? @"Grabación …" : @"Grabación";
    NSString *state = self.recording ? @"Grabando audio y vídeo…" : self.finishing ? @"Finalizando archivo…" : @"Sin grabación activa";
    if (pendingCount > 0) {
        NSString *pending = pendingCount == 1 ? @"1 grabación pendiente de guardar" :
            [NSString stringWithFormat:@"%lu grabaciones pendientes de guardar", (unsigned long)pendingCount];
        state = self.recording || self.finishing ? [state stringByAppendingFormat:@" · %@", pending] : pending;
    }
    self.statusItem.title = state;
    self.pendingItem.title = pendingCount > 1 ?
        [NSString stringWithFormat:@"Guardar grabaciones pendientes… (%lu)", (unsigned long)pendingCount] : @"Guardar grabación pendiente…";
    self.primaryItem.state = self.videoMode == PCLiveRecordingVideoModePrimary ? 1 : 0;
    self.allItem.state = self.videoMode == PCLiveRecordingVideoModeAllVisible ? 1 : 0;
}
- (void)choosePrimary:(id)sender {
    (void)sender;
    if (!PCRecordingScope() || !NSThread.isMainThread) return;
    if (self.recording || self.finishing || self.choosing) return;
    self.videoMode = PCLiveRecordingVideoModePrimary;
    [NSUserDefaults.standardUserDefaults setInteger:0 forKey:PCRecordingModeKey];
    [self updateStatus];
}
- (void)chooseAll:(id)sender {
    (void)sender;
    if (!PCRecordingScope() || !NSThread.isMainThread) return;
    if (self.recording || self.finishing || self.choosing) return;
    self.videoMode = PCLiveRecordingVideoModeAllVisible;
    [NSUserDefaults.standardUserDefaults setInteger:1 forKey:PCRecordingModeKey];
    [self updateStatus];
}
- (BOOL)validateMenuItem:(id<PCRecordingMenuItem>)item {
    if (!PCRecordingScope() || !NSThread.isMainThread) return NO;
    if (item.action == @selector(start:)) return !self.recording && !self.finishing && !self.choosing && [self availableBackend] != nil;
    if (item.action == @selector(stop:)) return self.recording && !self.finishing;
    if (item.action == @selector(savePending:)) return !self.recording && !self.finishing && !self.choosing && self.pendingRecordings.count > 0;
    if (item.action == @selector(reveal:)) return self.lastSavedURL != nil;
    if (item.action == @selector(choosePrimary:) || item.action == @selector(chooseAll:)) return !self.recording && !self.finishing && !self.choosing;
    return NO;
}
- (void)installMenu {
    if (!PCRecordingScope() || !NSThread.isMainThread) return;
    id __unsafe_unretained *slot = (id __unsafe_unretained *)dlsym(RTLD_DEFAULT, "NSApp");
    id application = slot != NULL ? *slot : nil;
    id<PCRecordingMenu> main = application != nil ? ((id (*)(id, SEL))objc_msgSend)(application, NSSelectorFromString(@"mainMenu")) : nil;
    if (main == nil) return;
    for (id<PCRecordingMenuItem> item in main.itemArray) if ([item.identifier isEqualToString:PCRecordingMenuID]) return;
    Class itemClass = NSClassFromString(@"NSMenuItem"), menuClass = NSClassFromString(@"NSMenu");
    id<PCRecordingMenu> menu = [(id<PCRecordingMenu>)[menuClass alloc] initWithTitle:@"Grabación"];
    NSArray *titles = @[@"Sin grabación activa", @"Iniciar grabación del live…", @"Detener y guardar", @"Guardar grabación pendiente…", @"Mostrar última grabación"];
    SEL actions[] = {NULL, @selector(start:), @selector(stop:), @selector(savePending:), @selector(reveal:)};
    for (NSUInteger index = 0; index < titles.count; index++) {
        id<PCRecordingMenuItem> item = [(id<PCRecordingMenuItem>)[itemClass alloc] initWithTitle:titles[index] action:actions[index] keyEquivalent:@""];
        item.target = self;
        [menu addItem:item];
        if (index == 0) self.statusItem = item;
        if (index == 3) self.pendingItem = item;
    }
    NSArray *modeTitles = @[@"Vídeo principal", @"Todos los participantes visibles"];
    SEL modeActions[] = {@selector(choosePrimary:), @selector(chooseAll:)};
    for (NSUInteger index = 0; index < modeTitles.count; index++) {
        id<PCRecordingMenuItem> item = [(id<PCRecordingMenuItem>)[itemClass alloc] initWithTitle:modeTitles[index] action:modeActions[index] keyEquivalent:@""];
        item.target = self;
        [menu addItem:item];
        if (index == 0) self.primaryItem = item; else self.allItem = item;
    }
    id<PCRecordingMenuItem> top = [(id<PCRecordingMenuItem>)[itemClass alloc] initWithTitle:@"Grabación" action:NULL keyEquivalent:@""];
    top.identifier = PCRecordingMenuID;
    top.submenu = menu;
    [main addItem:top];
    self.topItem = top;
    [self updateStatus];
}
@end

@interface PCClapperLiveRecording : NSObject @end
@implementation PCClapperLiveRecording
+ (void)load {
#if !defined(PC_RECORDING_MENU_TEST)
    @autoreleasepool {
        if (!PCRecordingScope()) return;
        PCRecordingObservers = [NSMutableArray new];
        for (NSString *name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification,
                UISceneDidActivateNotification, @"NSApplicationDidFinishLaunchingNotification", @"NSApplicationDidBecomeActiveNotification"]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *notification) { [PCRecordingShared() installMenu]; }];
            [PCRecordingObservers addObject:observer];
        }
        id terminate = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillTerminateNotification object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *notification) { [PCRecordingShared() stop:nil]; }];
        [PCRecordingObservers addObject:terminate];
        dispatch_async(dispatch_get_main_queue(), ^{ [PCRecordingShared() installMenu]; });
    }
#endif
}
@end
