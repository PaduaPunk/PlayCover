// SPDX-License-Identifier: GPL-3.0-or-later
// Read-only reflection of the loaded Live list. Never mutate Swift storage or
// invoke application getters, networking, authorization, or payment actions.
import Foundation
import ObjectiveC

fileprivate protocol PCGoalOptionalValue {
    func pcGoalWrappedValue() -> Any?
}

extension Optional: PCGoalOptionalValue {
    fileprivate func pcGoalWrappedValue() -> Any? {
        switch self {
        case .some(let value): return value
        case .none: return nil
        }
    }
}

fileprivate struct PCGoalOpaqueKey: Hashable {
    let liveID: String
    let sessionID: String
}

fileprivate struct PCGoalFacts {
    let title: String
    let description: String
    let target: Int
}

fileprivate final class PCGoalObservation {
    let facts: PCGoalFacts
    let observedAt: TimeInterval
    let confirmedSession: String
    weak var listModel: AnyObject?

    init(facts: PCGoalFacts, observedAt: TimeInterval, confirmedSession: String, listModel: AnyObject) {
        self.facts = facts
        self.observedAt = observedAt
        self.confirmedSession = confirmedSession
        self.listModel = listModel
    }
}

@objc(PCClapperGoalSourceEntry)
public final class PCClapperGoalSourceEntry: NSObject {
    @objc public let sourceIndex: Int
    private weak var sourceModel: AnyObject?
    private let sourceKey: PCGoalOpaqueKey

    fileprivate init(index: Int, key: PCGoalOpaqueKey, model: AnyObject) {
        sourceIndex = index
        sourceKey = key
        sourceModel = model
        super.init()
    }

    fileprivate func represents(_ model: AnyObject, key: PCGoalOpaqueKey) -> Bool {
        guard let source = sourceModel else { return false }
        return source === model && sourceKey == key
    }
}

@objc(PCClapperGoalCandidate)
public final class PCClapperGoalCandidate: NSObject {
    @objc public let sourceIndex: Int
    @objc public let title: String
    @objc public let goalDescription: String
    @objc public let target: Int
    private weak var sourceModel: AnyObject?
    private let sourceKey: PCGoalOpaqueKey

    fileprivate init(index: Int, facts: PCGoalFacts, key: PCGoalOpaqueKey, model: AnyObject) {
        sourceIndex = index
        title = facts.title
        goalDescription = facts.description
        target = facts.target
        sourceModel = model
        sourceKey = key
        super.init()
    }

    fileprivate func represents(_ model: AnyObject, key: PCGoalOpaqueKey) -> Bool {
        guard let source = sourceModel else { return false }
        return source === model && sourceKey == key
    }
}

@objc(PCClapperGoalSnapshot)
public final class PCClapperGoalSnapshot: NSObject {
    @objc public let totalCount: Int
    @objc public let unknownCount: Int
    @objc public let selectedIndex: Int
    @objc public let candidates: NSArray

    fileprivate init(total: Int, unknown: Int, selected: Int, candidates: [PCClapperGoalCandidate]) {
        totalCount = total
        unknownCount = unknown
        selectedIndex = selected
        self.candidates = candidates as NSArray
        super.init()
    }
}

@objc(PCClapperLiveGoalReflection)
public final class PCClapperLiveGoalReflection: NSObject {
    private static let pageNames = ["Clapper.TRLivePageViewController", "_TtC7Clapper24TRLivePageViewController"]
    private static let modelNames = ["Clapper.TRLiveDetailModel", "_TtC7Clapper17TRLiveDetailModel"]
    private static let roomNames = ["Clapper.TRLiveRoomViewController", "_TtC7Clapper24TRLiveRoomViewController"]
    private static let observationLifetime: TimeInterval = 60
    private static var observations: [PCGoalOpaqueKey: PCGoalObservation] = [:]
    #if PC_GOAL_REFLECTION_TEST
    @nonobjc static var testUptime: TimeInterval?
    #endif

    private static var uptime: TimeInterval {
        #if PC_GOAL_REFLECTION_TEST
        if let value = testUptime { return value }
        #endif
        return ProcessInfo.processInfo.systemUptime
    }

    private static func isExactClass(_ object: AnyObject, names: [String]) -> Bool {
        guard let kind = object_getClass(object) else { return false }
        return names.contains(String(cString: class_getName(kind)))
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let value, Swift.type(of: value) == Int.self else { return nil }
        return value as? Int
    }

    private static func field(_ label: String, in object: AnyObject) -> Any? {
        // CustomReflectable can execute application code via customMirror.
        // This reader only accepts stored-field reflection.
        guard !(object is any CustomReflectable) else { return nil }
        var current: Mirror? = Mirror(reflecting: object)
        while let mirror = current {
            if let child = mirror.children.first(where: { $0.label == label }) { return child.value }
            current = mirror.superclassMirror
        }
        return nil
    }

    private static func unwrapped(_ value: Any?) -> Any? {
        guard var value else { return nil }
        for _ in 0..<4 {
            if let optional = value as? any PCGoalOptionalValue {
                guard let wrapped = optional.pcGoalWrappedValue() else { return nil }
                value = wrapped
                continue
            }
            if Swift.type(of: value) == String.self { return value }
            guard !(value is any CustomReflectable) else { return nil }
            return value
        }
        return nil
    }

    private static func publicString(_ label: String, in model: AnyObject) -> String? {
        guard let value = unwrapped(field(label, in: model)), Swift.type(of: value) == String.self else { return nil }
        return value as? String
    }

    private static func key(for model: AnyObject) -> PCGoalOpaqueKey? {
        guard isExactClass(model, names: modelNames),
              let liveID = publicString("id", in: model), !liveID.isEmpty else { return nil }
        let rawSession = unwrapped(field("session_id", in: model))
        if let rawSession, Swift.type(of: rawSession) != String.self { return nil }
        return PCGoalOpaqueKey(liveID: liveID, sessionID: rawSession as? String ?? "")
    }

    private static func facts(for model: AnyObject) -> PCGoalFacts? {
        guard isExactClass(model, names: modelNames),
              let target = integer(field("goal", in: model)), target > 0,
              let goalType = integer(field("goal_type", in: model)), goalType == 1 else { return nil }
        let label = (field("title", in: model) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PCGoalFacts(title: label.flatMap { $0.isEmpty ? nil : $0 } ?? "Live con meta",
            description: field("goal_desc", in: model) as? String ?? "", target: target)
    }

    private static func uniqueEntries(in models: [Any]) -> [PCGoalOpaqueKey: AnyObject] {
        var keys: [PCGoalOpaqueKey: Int] = [:]
        var liveIDs: [String: Int] = [:]
        var entries: [PCGoalOpaqueKey: AnyObject] = [:]
        for value in models {
            let model = value as AnyObject
            guard let key = key(for: model) else { continue }
            keys[key, default: 0] += 1
            liveIDs[key.liveID, default: 0] += 1
            entries[key] = model
        }
        return entries.filter { key, _ in keys[key] == 1 && liveIDs[key.liveID] == 1 }
    }

    private static func prune(using entries: [PCGoalOpaqueKey: AnyObject]) {
        let now = uptime
        observations = observations.filter { key, observation in
            let age = now - observation.observedAt
            guard let current = entries[key], observation.listModel === current else { return false }
            return (key.sessionID.isEmpty || key.sessionID == observation.confirmedSession) &&
                age >= 0 && age < observationLifetime
        }
    }

    private static func pageState(_ page: AnyObject) -> (models: [Any], selected: Int)? {
        // These fields belong to UIKit's main-thread-owned controller. Avoid
        // racing an application update from a background caller.
        guard Thread.isMainThread,
              Bundle.main.bundleIdentifier == "com.newsclapper.video",
              isExactClass(page, names: pageNames),
              let models = field("models", in: page) as? [Any],
              let selected = integer(field("selectIndex", in: page)) else { return nil }
        return (models, selected)
    }

    @objc(snapshotForPage:)
    public static func snapshot(forPage page: AnyObject) -> PCClapperGoalSnapshot? {
        guard let state = pageState(page) else { return nil }
        let eligible = uniqueEntries(in: state.models)
        prune(using: eligible)
        var candidates: [PCClapperGoalCandidate] = []
        var unknown = 0
        for (index, value) in state.models.enumerated() {
            let model = value as AnyObject
            guard let key = key(for: model), eligible[key] != nil,
                  let known = observations[key]?.facts ?? facts(for: model) else {
                unknown += 1
                continue
            }
            // List entries can contain default zero fields even when the
            // joined live has a goal. Unconfirmed entries remain unknown.
            candidates.append(PCClapperGoalCandidate(index: index, facts: known, key: key, model: model))
        }
        return PCClapperGoalSnapshot(total: state.models.count, unknown: unknown,
            selected: state.selected, candidates: candidates)
    }

    @objc(sourceRowForCandidate:inPage:)
    public static func sourceRow(forCandidate candidate: PCClapperGoalCandidate, inPage page: AnyObject) -> Int {
        guard let state = pageState(page) else { return -1 }
        let eligible = uniqueEntries(in: state.models)
        prune(using: eligible)
        var row: Int?
        for (index, value) in state.models.enumerated() {
            let model = value as AnyObject
            guard let key = key(for: model), eligible[key] != nil, candidate.represents(model, key: key) else { continue }
            // Identity must still occur once in the current list, and the
            // model must still describe a positive target at selection time.
            guard row == nil, observations[key]?.facts != nil || facts(for: model) != nil else { return -1 }
            row = index
        }
        return row ?? -1
    }

    @objc(sourceEntryForRow:inPage:)
    public static func sourceEntry(forRow row: Int, inPage page: AnyObject) -> PCClapperGoalSourceEntry? {
        guard let state = pageState(page), state.models.indices.contains(row) else { return nil }
        let entries = uniqueEntries(in: state.models)
        prune(using: entries)
        let model = state.models[row] as AnyObject
        guard let key = key(for: model), entries[key] != nil else { return nil }
        return PCClapperGoalSourceEntry(index: row, key: key, model: model)
    }

    @objc(sourceRowForEntry:inPage:)
    public static func sourceRow(forEntry entry: PCClapperGoalSourceEntry, inPage page: AnyObject) -> Int {
        guard let state = pageState(page) else { return -1 }
        let entries = uniqueEntries(in: state.models)
        prune(using: entries)
        for (index, value) in state.models.enumerated() {
            let model = value as AnyObject
            if let key = key(for: model), entries[key] != nil, entry.represents(model, key: key) { return index }
        }
        return -1
    }

    // Primitive flags: 1=detail read, 2=positive goal, 4=unique matching entry,
    // 8=matching selected entry. Presence flags: 16/32=detail id/session,
    // 64/128=selected list id/session. No identifiers are returned or logged.
    // Zero details never establish absence; only selected positive facts cache.
    @objc(observeRoom:inPage:)
    public static func observe(room: AnyObject, inPage page: AnyObject) -> Int {
        guard let state = pageState(page), isExactClass(room, names: roomNames),
              let value = unwrapped(field("liveDetailModel", in: room)) else { return 0 }
        let eligible = uniqueEntries(in: state.models)
        prune(using: eligible)
        let model = value as AnyObject
        guard isExactClass(model, names: modelNames) else { return 0 }
        var flags = 0
        let detailID = publicString("id", in: model) ?? ""
        let detailSession = publicString("session_id", in: model) ?? ""
        if !detailID.isEmpty { flags |= 16 }
        if !detailSession.isEmpty { flags |= 32 }
        if state.models.indices.contains(state.selected) {
            let selected = state.models[state.selected] as AnyObject
            if isExactClass(selected, names: modelNames) {
                if !(publicString("id", in: selected) ?? "").isEmpty { flags |= 64 }
                if !(publicString("session_id", in: selected) ?? "").isEmpty { flags |= 128 }
            }
        }
        guard integer(field("goal", in: model)) != nil,
              integer(field("goal_type", in: model)) != nil else { return flags }
        flags |= 1
        let positive = facts(for: model)
        if positive != nil { flags |= 2 }
        guard !detailID.isEmpty, !detailSession.isEmpty else { return flags }
        for (key, listModel) in eligible where key.liveID == detailID &&
                (key.sessionID.isEmpty || key.sessionID == detailSession) {
            flags |= 4
            guard state.models.indices.contains(state.selected),
                  state.models[state.selected] as AnyObject === listModel else { continue }
            flags |= 8
            if let previous = observations[key], previous.confirmedSession != detailSession {
                observations.removeValue(forKey: key)
            }
            if let positive {
                observations[key] = PCGoalObservation(facts: positive, observedAt: uptime,
                    confirmedSession: detailSession, listModel: listModel)
            }
        }
        return flags
    }
}
