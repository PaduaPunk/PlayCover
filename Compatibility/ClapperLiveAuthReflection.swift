// SPDX-License-Identifier: GPL-3.0-or-later
// Read-only DTO/SDK parity. Never return identifiers, credentials, or strings
// derived from application storage. No application getters or Swift ABI reads.
import Foundation
import ObjectiveC

@objc(PCClapperLiveAuthReflection)
public final class PCClapperLiveAuthReflection: NSObject {
    private static let modelNames = ["Clapper.TRLiveTokenInfo", "_TtC7Clapper15TRLiveTokenInfo"]
    private static let maximumChildren = 12
    private static let maximumStringUnits = 8192
    private static let maximumTTL: Int = 365 * 24 * 60 * 60

    private struct Fields {
        var uid: UInt?
        var token: String?
        var privateKey: String?
        var platform: Int?
        var latency: Int?
        var changeBroadcast: Bool?
        var ttl: Int?
    }

    private static func emptySummary() -> [String: NSNumber] {
        var result: [String: NSNumber] = [:]
        for key in ["modelKnown", "fieldsWithinLimit", "uidKnown", "uidPresent", "sdkUserIdPresent",
                    "uidMatchKnown", "uidMatches", "tokenKnown", "tokenPresent", "sdkUserSigPresent",
                    "userSigMatchKnown", "userSigMatches", "privateKeyKnown", "privateKeyPresent",
                    "sdkPrivateMapPresent", "privateMapMatchKnown", "privateMapMatches", "platformKnown",
                    "latencyKnown", "changeBroadcastKnown", "changeBroadcast", "ttlKnown", "ttlClamped"] {
            result[key] = false
        }
        result["platform"] = 0
        result["latency"] = 0
        result["ttlSeconds"] = 0
        return result
    }

    private static func integer(_ value: Any) -> Int? {
        guard Swift.type(of: value) == Int.self else { return nil }
        return value as? Int
    }

    private static func unsignedInteger(_ value: Any) -> UInt? {
        guard Swift.type(of: value) == UInt.self else { return nil }
        return value as? UInt
    }

    private static func string(_ value: Any) -> String? {
        guard Swift.type(of: value) == String.self else { return nil }
        return value as? String
    }

    private static func fields(in object: NSObject) -> Fields? {
        guard let kind = object_getClass(object),
              modelNames.contains(String(cString: class_getName(kind))),
              !(object is any CustomReflectable) else { return nil }
        let mirror = Mirror(reflecting: object)
        guard mirror.displayStyle == .class else { return nil }
        // Inspect only this class's stored children. Never recurse into a child
        // or superclass and never request a value's textual description.
        let iterator = mirror.children.makeIterator()
        var result = Fields()
        for _ in 0..<maximumChildren {
            guard let child = iterator.next() else { return result }
            switch child.label {
            // Verified Swift field typerefs: uid=Su, scalar enums/expire=Si.
            case "uid": result.uid = unsignedInteger(child.value)
            case "token": result.token = string(child.value)
            case "private_key": result.privateKey = string(child.value)
            case "live_platform": result.platform = integer(child.value)
            case "audience_latency_level": result.latency = integer(child.value)
            case "change_broadcast":
                if Swift.type(of: child.value) == Bool.self { result.changeBroadcast = child.value as? Bool }
            case "expire": result.ttl = integer(child.value)
            default: break
            }
        }
        return iterator.next() == nil ? result : nil
    }

    private static func bounded(_ value: String) -> Bool {
        // Prefix iteration is bounded even for a very large stored string.
        value.utf8.prefix(maximumStringUnits + 1).count <= maximumStringUnits
    }

    private static func sdkString(_ value: NSString?) -> String? {
        guard let value, let kind = object_getClass(value), let image = class_getImageName(kind) else { return nil }
        let path = String(cString: image)
        // An application NSString subclass could execute code in length or
        // bridging primitives. Only system Foundation/Swift implementations
        // may supply these opaque SDK arguments.
        let systemImage = path.hasPrefix("/System/Library/") || path.hasPrefix("/System/iOSSupport/") ||
            path.hasPrefix("/usr/lib/swift/")
        let stringImage = path.contains("/Foundation.framework/") || path.contains("/CoreFoundation.framework/") ||
            path.contains("/libswiftCore.dylib") || path.contains("/libswiftFoundation.dylib")
        guard systemImage, stringImage, value.length <= maximumStringUnits else { return nil }
        let result = value as String
        return bounded(result) ? result : nil
    }

    @objc(summaryForTokenInfo:sdkUserId:userSig:privateMapKey:)
    public static func summary(forTokenInfo tokenInfo: NSObject, sdkUserId: NSString?,
                               userSig: NSString?, privateMapKey: NSString?) -> NSDictionary {
        var result = emptySummary()
        guard let fields = fields(in: tokenInfo) else { return result as NSDictionary }
        result["modelKnown"] = true
        result["fieldsWithinLimit"] = true

        let sdkUID = sdkString(sdkUserId)
        let sdkSignature = sdkString(userSig)
        let sdkPrivateMap = sdkString(privateMapKey)
        result["sdkUserIdPresent"] = NSNumber(value: sdkUID.map { !$0.isEmpty } ?? false)
        result["sdkUserSigPresent"] = NSNumber(value: sdkSignature.map { !$0.isEmpty } ?? false)
        result["sdkPrivateMapPresent"] = NSNumber(value: sdkPrivateMap.map { !$0.isEmpty } ?? false)
        if let uid = fields.uid {
            result["uidKnown"] = true
            result["uidPresent"] = NSNumber(value: uid != 0)
            if let sdkUID {
                result["uidMatchKnown"] = true
                result["uidMatches"] = NSNumber(value: String(uid) == sdkUID)
            }
        }
        if let token = fields.token {
            result["tokenKnown"] = true
            result["tokenPresent"] = NSNumber(value: !token.isEmpty)
            if bounded(token), let sdkSignature {
                result["userSigMatchKnown"] = true
                result["userSigMatches"] = NSNumber(value: token == sdkSignature)
            }
        }
        if let key = fields.privateKey {
            result["privateKeyKnown"] = true
            result["privateKeyPresent"] = NSNumber(value: !key.isEmpty)
            if bounded(key), let sdkPrivateMap {
                result["privateMapMatchKnown"] = true
                result["privateMapMatches"] = NSNumber(value: key == sdkPrivateMap)
            }
        }
        if let platform = fields.platform, (0...3).contains(platform) {
            result["platformKnown"] = true
            result["platform"] = NSNumber(value: platform)
        }
        if let latency = fields.latency, (0...2).contains(latency) {
            result["latencyKnown"] = true
            result["latency"] = NSNumber(value: latency)
        }
        if let change = fields.changeBroadcast {
            result["changeBroadcastKnown"] = true
            result["changeBroadcast"] = NSNumber(value: change)
        }
        if let ttl = fields.ttl {
            let clamped = min(max(ttl, -maximumTTL), maximumTTL)
            result["ttlKnown"] = true
            result["ttlSeconds"] = NSNumber(value: clamped)
            result["ttlClamped"] = NSNumber(value: clamped != ttl)
        }
        return result as NSDictionary
    }
}
