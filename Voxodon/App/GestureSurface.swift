// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import SwiftUI
import UIKit

/// With VoiceOver off, the whole screen takes Voxodon's gestures, so nothing has to be found
/// on screen:
///
/// - swipe up / down: next / previous (post, action or menu item)
/// - swipe right / left: to actions, then the menu / back toward the post
/// - double tap: like, or do the selected action or menu item
/// - touch and hold: reply
/// - single tap: say the selection again
/// - two-finger double tap: start or stop auto reading
/// - two-finger swipe right: go back
struct GestureSurface: UIViewRepresentable {
    let reader: Reader

    func makeCoordinator() -> Coordinator { Coordinator(reader: reader) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let c = context.coordinator

        for (direction, selector) in [(UISwipeGestureRecognizer.Direction.up, #selector(Coordinator.up)),
                                      (.down, #selector(Coordinator.down)),
                                      (.left, #selector(Coordinator.left)),
                                      (.right, #selector(Coordinator.right))] {
            let swipe = UISwipeGestureRecognizer(target: c, action: selector)
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }
        let twoFingerBack = UISwipeGestureRecognizer(target: c, action: #selector(Coordinator.back))
        twoFingerBack.direction = .right
        twoFingerBack.numberOfTouchesRequired = 2
        view.addGestureRecognizer(twoFingerBack)

        let twoFingerDouble = UITapGestureRecognizer(target: c, action: #selector(Coordinator.auto))
        twoFingerDouble.numberOfTapsRequired = 2
        twoFingerDouble.numberOfTouchesRequired = 2
        view.addGestureRecognizer(twoFingerDouble)

        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.activate))
        double.numberOfTapsRequired = 2
        view.addGestureRecognizer(double)

        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.repeatSelection))
        single.require(toFail: double)
        single.require(toFail: twoFingerDouble)
        view.addGestureRecognizer(single)

        let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.6
        view.addGestureRecognizer(hold)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.reader = reader }

    @MainActor
    final class Coordinator: NSObject {
        var reader: Reader
        init(reader: Reader) { self.reader = reader }

        @objc func up() { reader.step(1) }
        @objc func down() { reader.step(-1) }
        @objc func left() { reader.moveZone(-1) }
        @objc func right() { reader.moveZone(1) }
        @objc func back() { reader.back() }
        @objc func auto() { reader.toggleAuto() }
        @objc func activate() { reader.activate() }
        @objc func repeatSelection() {
            switch reader.zone {
            case .post: reader.readCurrent()
            case .actions: Speaker.shared.say(reader.actionValue)
            case .menu: Speaker.shared.say(reader.menuValue)
            }
        }
        @objc func hold(_ g: UILongPressGestureRecognizer) {
            if g.state == .began { reader.reply() }
        }
    }
}
