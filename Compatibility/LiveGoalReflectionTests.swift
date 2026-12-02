// SPDX-License-Identifier: GPL-3.0-or-later
// Native Swift objects and typed arrays, compiled with the app's module name.
import Foundation
import ObjectiveC
#if PC_GOAL_FIXTURE_UIKIT
import UIKit
typealias PCGoalPageBase = UIViewController
#else
typealias PCGoalPageBase = NSObject
#endif

#if PC_GOAL_FIXTURE_SWIFT_ROOT
class PCGoalModelBase {}
#else
typealias PCGoalModelBase = NSObject
#endif

class TRLiveDetailModel: PCGoalModelBase {
    var id: Any = UUID().uuidString
    var session_id: Any = UUID().uuidString
    #if !PC_GOAL_FIXTURE_MISSING
    var goal: Any = 0
    #endif
    #if !PC_GOAL_FIXTURE_MISSING_TYPE
    var goal_type: Any = 1
    #endif
    var goal_desc: Any = ""
    var title: Any = ""
    var owner_diamonds = 0
}

class TRLivePageViewController: PCGoalPageBase {
    var models: Any = [TRLiveDetailModel]()
    var selectIndex: Any = 0
}

class OtherGoalModel: NSObject {
    var goal = 999
}

class PCGoalRoomBase: PCGoalPageBase {
    var liveDetailModel: Any?
}

class TRLiveRoomViewController: PCGoalRoomBase {}

class HostileGoalObject: NSObject, CustomReflectable {
    var mirrorCalls = 0
    var customMirror: Mirror {
        mirrorCalls += 1
        return Mirror(reflecting: 0)
    }
}

@main
struct LiveGoalReflectionTests {
    static func main() {
        let scoped = Bundle.main.bundleIdentifier == "com.newsclapper.video"
        let page = TRLivePageViewController()
        #if PC_GOAL_FIXTURE_UIKIT
        precondition(page.viewIfLoaded == nil)
        let pageObject: AnyObject = page
        precondition(!(pageObject is any CustomReflectable))
        #endif
        precondition(String(cString: class_getName(TRLivePageViewController.self)) == "Clapper.TRLivePageViewController")
        precondition(String(cString: class_getName(TRLiveDetailModel.self)) == "Clapper.TRLiveDetailModel")
        precondition(objc_getClass("_TtC7Clapper24TRLivePageViewController") as? AnyClass === TRLivePageViewController.self)
        precondition(objc_getClass("_TtC7Clapper17TRLiveDetailModel") as? AnyClass === TRLiveDetailModel.self)
        precondition(NSClassFromString("PCClapperLiveGoalReflection") === PCClapperLiveGoalReflection.self)
        precondition(class_getClassMethod(PCClapperLiveGoalReflection.self, NSSelectorFromString("snapshotForPage:")) != nil)
        precondition(class_getClassMethod(PCClapperLiveGoalReflection.self, NSSelectorFromString("sourceRowForCandidate:inPage:")) != nil)
        precondition(class_getClassMethod(PCClapperLiveGoalReflection.self, NSSelectorFromString("observeRoom:inPage:")) != nil)
        precondition(class_getClassMethod(PCClapperLiveGoalReflection.self, NSSelectorFromString("sourceEntryForRow:inPage:")) != nil)
        precondition(class_getClassMethod(PCClapperLiveGoalReflection.self, NSSelectorFromString("sourceRowForEntry:inPage:")) != nil)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: NSObject()) == nil)
        if !scoped {
            page.models = [TRLiveDetailModel()]
            precondition(PCClapperLiveGoalReflection.snapshot(forPage: page) == nil)
            #if PC_GOAL_FIXTURE_UIKIT
            precondition(page.viewIfLoaded == nil)
            #endif
            print("PASS: goal reader rejects unrelated bundle")
            return
        }
        guard let empty = PCClapperLiveGoalReflection.snapshot(forPage: page) else { preconditionFailure("missing empty snapshot") }
        precondition(empty.totalCount == 0 && empty.unknownCount == 0 && empty.candidates.count == 0 && empty.selectedIndex == 0)
        page.models = "invalid array"
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page) == nil)
        page.models = [TRLiveDetailModel]()
        page.selectIndex = "invalid index"
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page) == nil)
        page.selectIndex = 0

        #if PC_GOAL_FIXTURE_MISSING || PC_GOAL_FIXTURE_MISSING_TYPE
        page.models = [TRLiveDetailModel()]
        guard let snapshot = PCClapperLiveGoalReflection.snapshot(forPage: page) else { preconditionFailure("missing unknown snapshot") }
        precondition(snapshot.totalCount == 1 && snapshot.unknownCount == 1 && snapshot.candidates.count == 0)
        print("PASS: missing goal or goal_type metadata is unknown")
        #else
        let zero = TRLiveDetailModel()
        let positive = TRLiveDetailModel()
        positive.goal = 100
        positive.goal_type = 1
        positive.owner_diamonds = 1000 // Completed targets remain candidates.
        positive.title = "Con meta A"
        positive.goal_desc = ""
        let negative = TRLiveDetailModel()
        negative.goal = -2
        let wrong = TRLiveDetailModel()
        wrong.goal = "100"
        let boolean = TRLiveDetailModel()
        boolean.goal = true
        let boxed = TRLiveDetailModel()
        boxed.goal = NSNumber(value: 100)
        let fallback = TRLiveDetailModel()
        fallback.goal = 200
        fallback.title = " \n "
        fallback.goal_desc = "Meta pública"
        let typeZero = TRLiveDetailModel()
        typeZero.goal = 100
        typeZero.goal_type = 0
        let wrongType = TRLiveDetailModel()
        wrongType.goal = 100
        wrongType.goal_type = "1"
        let boxedType = TRLiveDetailModel()
        boxedType.goal = 100
        boxedType.goal_type = NSNumber(value: 1)
        let otherType = TRLiveDetailModel()
        otherType.goal = 100
        otherType.goal_type = 2
        page.selectIndex = 1
        // Retain the native Array<TRLiveDetailModel> type inside Any.
        page.models = [zero, positive, negative, wrong, boolean, boxed, fallback, typeZero, wrongType, boxedType, otherType]
        guard let snapshot = PCClapperLiveGoalReflection.snapshot(forPage: page) else { preconditionFailure("missing snapshot") }
        precondition(snapshot.totalCount == 11 && snapshot.unknownCount == 9 && snapshot.selectedIndex == 1)
        precondition(snapshot.candidates.count == 2)
        let first = snapshot.candidates[0] as! PCClapperGoalCandidate
        let second = snapshot.candidates[1] as! PCClapperGoalCandidate
        precondition(first.sourceIndex == 1 && first.title == "Con meta A" && first.target == 100 && first.goalDescription.isEmpty)
        precondition(second.sourceIndex == 6 && second.title == "Live con meta" && second.target == 200 && second.goalDescription == "Meta pública")
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == 1)
        page.models = [fallback, zero, positive]
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == 2)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: second, inPage: page) == 0)
        // A new array can contain the same objects; identity survives reorder.
        page.models = Array([positive, fallback])
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == 0)
        let equalValues = TRLiveDetailModel()
        equalValues.goal = 100
        equalValues.title = "Con meta A"
        page.models = [equalValues, fallback]
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        page.models = [positive, positive]
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        page.models = [positive]
        positive.goal = 0
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        positive.goal = "changed type"
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        positive.goal = 150
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == 0)
        positive.goal_type = 0
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        positive.goal_type = "changed type"
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        positive.goal_type = 1
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == 0)
        page.models = [OtherGoalModel()]
        guard let unknown = PCClapperLiveGoalReflection.snapshot(forPage: page) else { preconditionFailure("missing foreign-class snapshot") }
        precondition(unknown.unknownCount == 1 && unknown.candidates.count == 0)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        page.models = [TRLiveDetailModel]()
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: page) == -1)
        // A snapshot never keeps the source model alive.
        weak var weakModel: TRLiveDetailModel?
        var weakCandidate: PCClapperGoalCandidate?
        autoreleasepool {
            let model = TRLiveDetailModel()
            model.goal = 1
            weakModel = model
            page.models = [model]
            weakCandidate = PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.firstObject as? PCClapperGoalCandidate
            page.models = [TRLiveDetailModel]()
        }
        precondition(weakCandidate != nil && weakModel == nil)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: weakCandidate!, inPage: page) == -1)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: first, inPage: NSObject()) == -1)
        observationTests()
        print("PASS: goal snapshots, exact Int classification, native arrays, weak identity, reorder/removal and readonly scope")
        #endif
        #if PC_GOAL_FIXTURE_UIKIT
        precondition(page.viewIfLoaded == nil)
        print("PASS: real UIViewController reflection with view unloaded; CustomReflectable guard accepts UIKit base")
        #endif
    }

    #if !PC_GOAL_FIXTURE_MISSING && !PC_GOAL_FIXTURE_MISSING_TYPE
    static func observationTests() {
        PCClapperLiveGoalReflection.testUptime = 100
        defer { PCClapperLiveGoalReflection.testUptime = nil }
        let page = TRLivePageViewController()
        let room = TRLiveRoomViewController()
        let partial = TRLiveDetailModel()
        partial.id = "fixture-live"
        partial.session_id = "fixture-session"
        partial.goal_type = 0
        page.models = [partial]
        let full = TRLiveDetailModel()
        full.id = partial.id
        full.session_id = partial.session_id
        full.goal = 100
        full.goal_type = 1
        full.title = "Meta confirmada"
        full.goal_desc = ""
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) == 0)
        room.liveDetailModel = Optional<TRLiveDetailModel>.none as Any
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) == 0)
        let hostile = HostileGoalObject()
        room.liveDetailModel = hostile
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) == 0 && hostile.mirrorCalls == 0)
        room.liveDetailModel = Optional<TRLiveDetailModel>.some(full) as Any
        let flags = PCClapperLiveGoalReflection.observe(room: room, inPage: page)
        precondition(flags & 15 == 15 && flags & 240 == 240)
        guard let snapshot = PCClapperLiveGoalReflection.snapshot(forPage: page),
              let candidate = snapshot.candidates.firstObject as? PCClapperGoalCandidate else {
            preconditionFailure("confirmed optional detail did not enrich partial row")
        }
        precondition(snapshot.totalCount == 1 && snapshot.unknownCount == 0 && candidate.target == 100)
        precondition(partial.goal as? Int == 0 && partial.goal_type as? Int == 0)
        precondition(candidate.title == "Meta confirmada" && candidate.goalDescription.isEmpty)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: candidate, inPage: page) == 0)
        let token = PCClapperLiveGoalReflection.sourceEntry(forRow: 0, inPage: page)!
        precondition(PCClapperLiveGoalReflection.sourceEntry(forRow: -1, inPage: page) == nil)
        precondition(PCClapperLiveGoalReflection.sourceEntry(forRow: 1, inPage: page) == nil)
        full.goal = 0
        full.goal_type = 0
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 15 == 13)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 1)
        PCClapperLiveGoalReflection.testUptime = 161
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 0)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.unknownCount == 1)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: candidate, inPage: page) == -1)
        // An unknown-entry token remains valid without a goal confirmation.
        precondition(PCClapperLiveGoalReflection.sourceRow(forEntry: token, inPage: page) == 0)
        full.goal = 100
        full.goal_type = 1
        let other = TRLiveDetailModel()
        page.models = [other, partial]
        page.selectIndex = 0
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 15 == 7)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 0)
        precondition(PCClapperLiveGoalReflection.sourceRow(forEntry: token, inPage: page) == 1)
        page.selectIndex = 1
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 15 == 15)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 1)
        page.models = [partial, partial]
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 12 == 0)
        precondition(PCClapperLiveGoalReflection.sourceRow(forEntry: token, inPage: page) == -1)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.unknownCount == 2)

        page.models = [partial]
        page.selectIndex = 0
        full.session_id = "new-session"
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 15 == 3)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 0)
        // Missing discovery sessions bind confirmation to the exact object.
        partial.session_id = Optional<String>.none as Any
        partial.id = Optional<String>.some("fixture-live") as Any
        full.session_id = Optional<String>.some("new-session") as Any
        let optionalFlags = PCClapperLiveGoalReflection.observe(room: room, inPage: page)
        precondition(optionalFlags & 15 == 15 && optionalFlags & 128 == 0 && optionalFlags & 112 == 112)
        let boundCandidate = PCClapperLiveGoalReflection.snapshot(forPage: page)!.candidates.firstObject as! PCClapperGoalCandidate
        let replacement = TRLiveDetailModel()
        replacement.id = "fixture-live"
        replacement.session_id = ""
        replacement.goal_type = 0
        page.models = [replacement]
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 0)
        precondition(PCClapperLiveGoalReflection.sourceRow(forCandidate: boundCandidate, inPage: page) == -1)
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 15 == 15)
        full.session_id = ""
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 32 == 0)
        // A nonempty changed detail session invalidates an old confirmation,
        // even if the new session's zero goal fields are not authoritative.
        full.session_id = "another-session"
        full.goal = 0
        full.goal_type = 0
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 15 == 13)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.candidates.count == 0)
        full.id = "different-live"
        full.goal = 100
        full.goal_type = 1
        precondition(PCClapperLiveGoalReflection.observe(room: room, inPage: page) & 12 == 0)
        precondition(PCClapperLiveGoalReflection.snapshot(forPage: page)?.unknownCount == 1)
        replacement.id = hostile
        precondition(PCClapperLiveGoalReflection.sourceEntry(forRow: 0, inPage: page) == nil && hostile.mirrorCalls == 0)

        let pageObject: AnyObject = page
        let roomObject: AnyObject = room
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(PCClapperLiveGoalReflection.snapshot(forPage: pageObject) == nil)
            precondition(PCClapperLiveGoalReflection.observe(room: roomObject, inPage: pageObject) == 0)
            precondition(PCClapperLiveGoalReflection.sourceRow(forEntry: token, inPage: pageObject) == -1)
            finished.signal()
        }
        precondition(finished.wait(timeout: .now() + 5) == .success)
        #if PC_GOAL_FIXTURE_UIKIT
        precondition(page.viewIfLoaded == nil && room.viewIfLoaded == nil)
        #endif
        print("PASS: optional/superclass Room observations, primitive flags, TTL, selected/session identity and unknown-entry tokens")
    }
    #endif
}
