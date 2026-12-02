// SPDX-License-Identifier: GPL-3.0-or-later
// Built as module Clapper to reproduce real Swift dotted class_getName values.
import Foundation
import UIKit
import ObjectiveC
import mars_ios_base

class LiveTestBaseController: UIViewController {
    var loadCalls = 0
    override func loadView() {
        loadCalls += 1
        view = UIView(frame: CGRect(x: 0, y: 0, width: 780, height: 1688))
    }
}

class TRLivePageViewController: LiveTestBaseController {
    var didLoadCalls = 0
    var cachedEmptyCenter = CGPoint.zero
    override func viewDidLoad() {
        super.viewDidLoad()
        didLoadCalls += 1
        cachedEmptyCenter = CGPoint(x: view.frame.midX, y: view.frame.midY)
    }
}

precondition(String(cString: class_getName(TRLivePageViewController.self)) == "Clapper.TRLivePageViewController")
precondition(String(cString: class_getName(TRLiveTokenKeyManager.self)) == "mars_ios_base.TRLiveTokenKeyManager")
precondition(objc_getClass("_TtC7Clapper24TRLivePageViewController") as? AnyClass === TRLivePageViewController.self)
precondition(NSClassFromString("Clapper.TRLivePageViewController") === TRLivePageViewController.self)

let scoped = Bundle.main.bundleIdentifier == "com.newsclapper.video"
if scoped {
    precondition(PCSwiftInstallLayout(TRLivePageViewController.self))
    precondition(PCSwiftInstallLayout(TRLivePageViewController.self))
    precondition(PCSwiftInstallCrypto(TRLiveTokenKeyManager.self) == 4)
    precondition(PCSwiftInstallCrypto(TRLiveTokenKeyManager.self) == 4)
} else {
    precondition(PCSwiftInstallCrypto(TRLiveTokenKeyManager.self) == 0)
}

let controller = TRLivePageViewController()
controller.loadViewIfNeeded()
let originalView = controller.view
precondition(controller.loadCalls == 1 && controller.didLoadCalls == 1)
precondition(controller.cachedEmptyCenter == (scoped ? CGPoint(x: 195, y: 422) : CGPoint(x: 390, y: 844)))
let unrelated = LiveTestBaseController()
unrelated.loadViewIfNeeded()
precondition(unrelated.view.bounds.size == CGSize(width: 780, height: 1688))

let manager = TRLiveTokenKeyManager()
let sentinel = NSObject()
let input = NSObject()
manager.sentinel = sentinel
precondition(!PCSwiftCallBool(manager, false))
precondition(PCSwiftCallBool(manager, true))
precondition(PCSwiftCallHeader(manager) as? NSObject === sentinel)
precondition(PCSwiftCallContainer(manager, input) as? NSObject === sentinel)
precondition(manager.receivedContainer === input)
manager.materialAvailable = true
manager.aesAvailable = false
manager.sentinel = nil
precondition(PCSwiftCallBool(manager, false))
precondition(!PCSwiftCallBool(manager, true))
precondition(PCSwiftCallHeader(manager) == nil)
precondition(PCSwiftCallContainer(manager, nil) == nil)
precondition(manager.receivedContainer == nil)

for notification in [UIApplication.didFinishLaunchingNotification,
                     UIApplication.didBecomeActiveNotification, UIScene.didActivateNotification] {
    NotificationCenter.default.post(name: notification, object: nil)
}
precondition(controller.loadCalls == 1 && controller.didLoadCalls == 1 && controller.view === originalView)
precondition(manager.materialCalls == 2 && manager.aesCalls == 2 && manager.headerCalls == 2 && manager.containerCalls == 2)
print("Swift Live class tests passed scoped=\(scoped ? 1 : 0)")
