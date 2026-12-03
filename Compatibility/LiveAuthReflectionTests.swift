// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import ObjectiveC

final class AuthDescriptionTrap: NSObject, CustomReflectable {
    override var description: String { fatalError("description must not be requested") }
    override var debugDescription: String { fatalError("debugDescription must not be requested") }
    var customMirror: Mirror { fatalError("nested reflection must not occur") }
}

#if PC_AUTH_FIXTURE_MANGLED
@objc(_TtC7Clapper15TRLiveTokenInfo)
#endif
class TRLiveTokenInfo: NSObject {
    var uid: Any = UInt(918273645)
    var token: Any = "AUTH_SIGNATURE_PLACEHOLDER_NEVER_RETURN"
    var private_key: Any = "AUTH_PRIVATE_MAP_PLACEHOLDER_NEVER_RETURN"
    var live_platform: Any = Int(1)
    var audience_latency_level: Any = Int(2)
    var change_broadcast: Any = false
    var expire: Any = Int(600)
    var ignored = AuthDescriptionTrap()
    #if PC_AUTH_FIXTURE_CAP || PC_AUTH_FIXTURE_OVER_CAP
    var ignored2 = AuthDescriptionTrap()
    var ignored3 = AuthDescriptionTrap()
    var ignored4 = AuthDescriptionTrap()
    var ignored5 = AuthDescriptionTrap()
    #endif
    #if PC_AUTH_FIXTURE_OVER_CAP
    var ignored6 = AuthDescriptionTrap()
    #endif
    override var description: String { fatalError("model description must not be requested") }
    override var debugDescription: String { fatalError("model debugDescription must not be requested") }
}

#if PC_AUTH_FIXTURE_CUSTOM
extension TRLiveTokenInfo: CustomReflectable {
    var customMirror: Mirror { fatalError("custom application mirror must not execute") }
}
#endif

final class AuthTokenSubclass: TRLiveTokenInfo {}

@main
struct LiveAuthReflectionTests {
    static let keys: Set<String> = ["modelKnown", "fieldsWithinLimit", "uidKnown", "uidPresent", "sdkUserIdPresent",
        "uidMatchKnown", "uidMatches", "tokenKnown", "tokenPresent", "sdkUserSigPresent", "userSigMatchKnown",
        "userSigMatches", "privateKeyKnown", "privateKeyPresent", "sdkPrivateMapPresent", "privateMapMatchKnown",
        "privateMapMatches", "platformKnown", "platform", "latencyKnown", "latency", "changeBroadcastKnown",
        "changeBroadcast", "ttlKnown", "ttlSeconds", "ttlClamped"]

    static func number(_ result: NSDictionary, _ key: String) -> Int64 {
        guard let value = result[key] as? NSNumber else { fatalError("missing numeric output") }
        return value.int64Value
    }

    static func verifyRedaction(_ result: NSDictionary) {
        precondition(Set(result.allKeys.compactMap { $0 as? String }) == keys)
        precondition(result.allValues.allSatisfy { $0 is NSNumber })
        let data = try! JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        let rendered = String(decoding: data, as: UTF8.self)
        for secret in ["918273645", "18446744073709551615", "AUTH_SIGNATURE_PLACEHOLDER_NEVER_RETURN", "AUTH_PRIVATE_MAP_PLACEHOLDER_NEVER_RETURN"] {
            precondition(!rendered.contains(secret), "private input escaped summary")
        }
    }

    static func summary(_ model: NSObject, uid: NSString? = "918273645", sig: NSString? = "AUTH_SIGNATURE_PLACEHOLDER_NEVER_RETURN",
                        key: NSString? = "AUTH_PRIVATE_MAP_PLACEHOLDER_NEVER_RETURN") -> NSDictionary {
        let result = PCClapperLiveAuthReflection.summary(forTokenInfo: model, sdkUserId: uid,
            userSig: sig, privateMapKey: key)
        verifyRedaction(result)
        return result
    }

    static func main() {
        precondition(NSClassFromString("PCClapperLiveAuthReflection") === PCClapperLiveAuthReflection.self)
        let selector = NSSelectorFromString("summaryForTokenInfo:sdkUserId:userSig:privateMapKey:")
        guard let method = class_getClassMethod(PCClapperLiveAuthReflection.self, selector) else {
            fatalError("missing Objective-C entry point")
        }
        precondition(method_getNumberOfArguments(method) == 6)
        let kindName = String(cString: class_getName(TRLiveTokenInfo.self))
        precondition(["Clapper.TRLiveTokenInfo", "_TtC7Clapper15TRLiveTokenInfo"].contains(kindName))
        let rejected = summary(AuthDescriptionTrap())
        precondition(number(rejected, "modelKnown") == 0)
        precondition(number(summary(AuthTokenSubclass()), "modelKnown") == 0)

        let model = TRLiveTokenInfo()
        #if PC_AUTH_FIXTURE_CUSTOM || PC_AUTH_FIXTURE_OVER_CAP
        let result = summary(model)
        precondition(number(result, "modelKnown") == 0)
        precondition(number(result, "fieldsWithinLimit") == 0)
        precondition(number(result, "uidMatchKnown") == 0)
        print("PASS: auth reflection rejects unsafe or over-limit model")
        #else
        let matched = summary(model)
        for key in ["modelKnown", "fieldsWithinLimit", "uidKnown", "uidPresent", "uidMatchKnown", "uidMatches",
                    "tokenKnown", "tokenPresent", "userSigMatchKnown", "userSigMatches", "privateKeyKnown",
                    "privateKeyPresent", "privateMapMatchKnown", "privateMapMatches", "platformKnown",
                    "latencyKnown", "ttlKnown", "changeBroadcastKnown"] {
            precondition(number(matched, key) == 1, "expected known match")
        }
        precondition(number(matched, "platform") == 1 && number(matched, "latency") == 2)
        precondition(number(matched, "ttlSeconds") == 600 && number(matched, "ttlClamped") == 0)
        let mismatch = summary(model, uid: "different", sig: "different", key: "different")
        for key in ["uidMatches", "userSigMatches", "privateMapMatches"] { precondition(number(mismatch, key) == 0) }
        for key in ["uidMatchKnown", "userSigMatchKnown", "privateMapMatchKnown"] { precondition(number(mismatch, key) == 1) }
        let missingSDK = summary(model, uid: nil, sig: nil, key: nil)
        for key in ["uidMatchKnown", "userSigMatchKnown", "privateMapMatchKnown", "sdkUserIdPresent",
                    "sdkUserSigPresent", "sdkPrivateMapPresent"] { precondition(number(missingSDK, key) == 0) }

        // Exact native scalar types only: no NSNumber/Int64/Optional coercion, no nested
        // reflection, no descriptions even for a known field with wrong type.
        model.uid = NSNumber(value: 918273645)
        model.token = AuthDescriptionTrap()
        model.private_key = Optional<String>.some("nested") as Any
        model.live_platform = Int(4)
        model.audience_latency_level = Int(-1)
        model.change_broadcast = NSNumber(value: true)
        model.expire = Int64(600)
        let unknown = summary(model)
        for key in ["uidKnown", "tokenKnown", "privateKeyKnown", "platformKnown", "latencyKnown",
                    "changeBroadcastKnown", "ttlKnown"] { precondition(number(unknown, key) == 0) }
        precondition(number(unknown, "platform") == 0 && number(unknown, "latency") == 0)

        model.uid = UInt.max
        model.token = ""
        model.private_key = ""
        model.live_platform = Int(0)
        model.audience_latency_level = Int(0)
        model.change_broadcast = true
        model.expire = Int.min
        let negative = summary(model, uid: "18446744073709551615", sig: "", key: "")
        precondition(number(negative, "uidMatches") == 1)
        precondition(number(negative, "tokenPresent") == 0 && number(negative, "userSigMatches") == 1)
        precondition(number(negative, "changeBroadcast") == 1)
        precondition(number(negative, "ttlSeconds") == -31_536_000 && number(negative, "ttlClamped") == 1)
        model.expire = Int.max
        precondition(number(summary(model), "ttlSeconds") == 31_536_000)

        model.uid = Int64(918273645)
        model.live_platform = Int64(1)
        model.audience_latency_level = Int64(2)
        let wrongWidth = summary(model)
        for key in ["uidKnown", "platformKnown", "latencyKnown"] { precondition(number(wrongWidth, key) == 0) }
        model.uid = true
        precondition(number(summary(model), "uidKnown") == 0)
        model.uid = UInt(0)
        let zeroUID = summary(model, uid: "0")
        precondition(number(zeroUID, "uidKnown") == 1 && number(zeroUID, "uidPresent") == 0)
        precondition(number(zeroUID, "uidMatches") == 1)

        let limit = String(repeating: "x", count: 8192)
        model.token = limit
        model.private_key = limit
        let atLimit = summary(model, sig: limit as NSString, key: limit as NSString)
        precondition(number(atLimit, "userSigMatches") == 1 && number(atLimit, "privateMapMatches") == 1)
        model.token = limit + "x"
        precondition(number(summary(model, sig: limit as NSString), "userSigMatchKnown") == 0)
        model.token = limit
        precondition(number(summary(model, sig: (limit + "x") as NSString), "userSigMatchKnown") == 0)
        // UTF-8 cap is checked in addition to NSString's UTF-16 unit cap.
        model.token = String(repeating: "é", count: 4097)
        precondition(number(summary(model, sig: model.token as? NSString), "userSigMatchKnown") == 0)
        print("PASS: auth reflection matches, bounds, types, redaction and Objective-C selector")
        #endif
    }
}
