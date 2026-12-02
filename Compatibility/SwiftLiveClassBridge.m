// SPDX-License-Identifier: GPL-3.0-or-later
#import "SwiftLiveClassBridge.h"
#import <objc/message.h>
#import "ClapperLiveLayout.m"
#import "ClapperLiveCryptoDiagnostics.m"

BOOL PCSwiftInstallLayout(Class target) { return PCInstallLiveLayout(target); }
NSUInteger PCSwiftInstallCrypto(Class target) { return PCInstallLiveCryptoDiagnostics(target); }
BOOL PCSwiftCallBool(id manager, BOOL aes) {
    SEL selector = sel_registerName(aes ? "ensureAESKeyAvailable" : "ensureKeyMaterialAvailable");
    return ((BOOL (*)(id, SEL))objc_msgSend)(manager, selector);
}
id PCSwiftCallHeader(id manager) {
    return ((id (*)(id, SEL))objc_msgSend)(manager, sel_registerName("dgwPublicKeyHeaderValue"));
}
id PCSwiftCallContainer(id manager, id argument) {
    return ((id (*)(id, SEL, id))objc_msgSend)(manager,
        sel_registerName("liveTokenContainerPayloadFrom:"), argument);
}
