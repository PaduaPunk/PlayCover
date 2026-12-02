// SPDX-License-Identifier: GPL-3.0-or-later
// Built as module mars_ios_base so this is an actual Swift runtime class.
import Foundation

public class TRLiveTokenKeyManager: NSObject {
    public var materialAvailable = false
    public var aesAvailable = true
    public var sentinel: NSObject?
    public var receivedContainer: NSObject?
    public var materialCalls = 0
    public var aesCalls = 0
    public var headerCalls = 0
    public var containerCalls = 0

    @objc public func ensureKeyMaterialAvailable() -> Bool {
        materialCalls += 1
        return materialAvailable
    }
    @objc public func ensureAESKeyAvailable() -> Bool {
        aesCalls += 1
        return aesAvailable
    }
    @objc public func dgwPublicKeyHeaderValue() -> NSObject? {
        headerCalls += 1
        return sentinel
    }
    @objc(liveTokenContainerPayloadFrom:)
    public func liveTokenContainerPayload(from argument: NSObject?) -> NSObject? {
        containerCalls += 1
        receivedContainer = argument
        return sentinel
    }
}
