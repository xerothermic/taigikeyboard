// PERSONAL TEST BUILD ONLY, NOT FOR UPSTREAM. Shows on the keyboard what happens when the
// keyboard rotates on a foldable iPhone: three debug lines at the top-left (lifecycle, layout,
// KeyboardKit context, fold state), also sent to NSLog with the prefix [ROTDBG] when they change.
// UIHingeInteraction / UIHinge / UIView.ReservedRegion are iOS 27.1 SDK API (Swift 6.4, Xcode
// 27.1); an older SDK or OS shows "hinge: unavailable".
//
// Line 1 (the one still readable when the keyboard is only ~10 pt tall):
//   #<ctl id> n<controllers created>/a<alive> kb:<view WxH> L<viewDidLoad> A<willAppear>/<didAppear>
//   D<willDisappear>/<didDisappear> cu:<isCleanedUp> ah:<actionHandler set> tr<transitions>:<target WxH>
//   tc<trait changes> col:<KK collapsed> flt:<KK floating> pl:<KK placement>
// Line 2: window size, scene orientation, size classes (h/v), superview class:height, height
//   constraints on view / superview (e = encapsulated, ~ = priority below required), self sizing,
//   intrinsic size, preferredContentSize, KK layout totalHeight, split state
// Line 3: KK context (orientation, device type for keyboard, Duo flags, screen size), children,
//   subviews, hosting view frame, hinge and division regions

import KeyboardKit
import UIKit

@MainActor
final class HingeProbe {
    /// Process-wide: controllers created / still alive (counted from the controller's stored
    /// property initializer and deinit, so nonisolated).
    nonisolated(unsafe) private static var created = 0
    nonisolated(unsafe) private static var alive = 0

    nonisolated static func controllerCreated() -> Int {
        created += 1
        alive += 1
        return created
    }

    nonisolated static func controllerDied() {
        alive -= 1
    }

    private weak var controller: KeyboardViewController?
    private let label = UILabel()
    /// The UIHingeInteraction, held untyped so the stored property builds on older SDKs.
    private var interaction: AnyObject?
    private var hingeText = "hinge: unavailable"
    private var lastText = ""
    private var counts: [String: Int] = [:]
    private var transitionTarget = CGSize.zero

    init(controller: KeyboardViewController) {
        self.controller = controller
        label.font = .monospacedSystemFont(ofSize: 9, weight: .medium)
        label.textColor = .systemRed
        label.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.75)
        label.numberOfLines = 3
        label.lineBreakMode = .byTruncatingTail
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.4
        label.isUserInteractionEnabled = false
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                let interaction = UIHingeInteraction { [weak self] _, update in
                    self?.hingeDidUpdate(update)
                }
                self.interaction = interaction
                controller.view.addInteraction(interaction)
            }
        #endif
        // Live: some changes (KeyboardKit context) do not come with a layout pass.
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.refresh()
            }
        }
        refresh()
    }

    /// Counts a lifecycle event (`L` `A` `a` `D` `d` `tc`) and redraws.
    func note(_ event: String) {
        counts[event, default: 0] += 1
        refresh()
    }

    func noteTransition(to size: CGSize) {
        transitionTarget = size
        note("tr")
    }

    private func count(_ event: String) -> Int {
        counts[event] ?? 0
    }

    #if compiler(>=6.4)
        @available(iOS 27.1, *)
        private func hingeDidUpdate(_ update: UIHingeInteraction.Update) {
            if let hinge = update.hinge {
                let degrees = Int((hinge.angle * 180 / .pi).rounded())
                hingeText = "hinge: \(Self.name(of: hinge.status)) \(degrees)°"
            } else {
                hingeText = "hinge: nil"
            }
            refresh()
        }

        @available(iOS 27.1, *)
        private static func name(of status: UIHinge.Status) -> String {
            switch status {
            case .closed: "closed"
            case .fullyOpen: "fullyOpen"
            case .partiallyOpen: "partiallyOpen"
            case .unknown: "unknown"
            @unknown default: "raw\(status.rawValue)"
            }
        }
    #endif

    /// Division regions in the keyboard view's own coordinates (the API's frames already are),
    /// inactive ones too, marked "a" (active) or "i" (inactive).
    private func divisionText(in view: UIView) -> String {
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                let regions = view.reservedRegions(kind: .division, options: .includeInactive)
                if regions.isEmpty { return "none" }
                return regions.map { region in
                    let f = region.frame
                    return "\(region.isActive ? "a" : "i")(\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)))"
                }.joined(separator: " ")
            }
        #endif
        return "n/a"
    }

    private static func size(_ size: CGSize?) -> String {
        guard let size else { return "nil" }
        return "\(Int(size.width))x\(Int(size.height))"
    }

    private static func sizeClass(_ value: UIUserInterfaceSizeClass) -> String {
        switch value {
        case .compact: "C"
        case .regular: "R"
        case .unspecified: "U"
        @unknown default: "?"
        }
    }

    private static func orientation(_ value: UIInterfaceOrientation?) -> String {
        guard let value else { return "nil" }
        switch value {
        case .portrait: return "P"
        case .portraitUpsideDown: return "PU"
        case .landscapeLeft: return "LL"
        case .landscapeRight: return "LR"
        case .unknown: return "unk"
        @unknown default: return "raw\(value.rawValue)"
        }
    }

    /// Constants of the height constraints on `item` held by `holder`.
    private static func heights(on item: UIView, in holder: UIView?) -> String {
        guard let holder else { return "-" }
        let values = holder.constraints.filter { constraint in
            constraint.isActive
                && ((constraint.firstItem === item && constraint.firstAttribute == .height)
                    || (constraint.secondItem === item && constraint.secondAttribute == .height))
        }.map { constraint in
            let encapsulated = (constraint.identifier ?? "").contains("Encapsulated") ? "e" : ""
            let optional = constraint.priority < .required ? "~" : ""
            return "\(encapsulated)\(optional)\(Int(constraint.constant))"
        }
        return values.isEmpty ? "-" : values.joined(separator: ",")
    }

    /// Re-reads everything, redraws the lines on top, logs them when they changed.
    func refresh() {
        guard let controller, controller.isViewLoaded else { return }
        let view = controller.view!
        let id = String(format: "%04x", UInt(bitPattern: ObjectIdentifier(controller)) & 0xFFFF)
        let context = controller.state.keyboardContext
        let flag: (Bool) -> String = { $0 ? "1" : "0" }

        let line1 = "#\(id) n\(Self.created)/a\(Self.alive) kb:\(Self.size(view.bounds.size))"
            + " L\(count("L")) A\(count("A"))/\(count("a")) D\(count("D"))/\(count("d"))"
            + " cu:\(flag(controller.isCleanedUp)) ah:\(flag(controller.actionHandler != nil))"
            + " tr\(count("tr")):\(Self.size(transitionTarget)) tc\(count("tc"))"
            + " col:\(flag(context.isKeyboardCollapsed)) flt:\(flag(context.isKeyboardFloating))"
            + " pl:\(context.keyboardPlacement.rawValue)"

        let window = view.window
        let traits = controller.traitCollection
        let superview = view.superview
        let superText = superview.map { "\(type(of: $0)):\(Int($0.bounds.height))" } ?? "nil"
        let selfSizing = (view as? UIInputView).map { flag($0.allowsSelfSizing) } ?? "-"
        let split = controller.lastSplitKeyboardState
        let line2 = "win:\(Self.size(window?.bounds.size)) so:\(Self.orientation(window?.windowScene?.interfaceOrientation))"
            + " sc:\(Self.sizeClass(traits.horizontalSizeClass))/\(Self.sizeClass(traits.verticalSizeClass))"
            + " sv:\(superText) hV:\(Self.heights(on: view, in: view)) hS:\(Self.heights(on: view, in: superview))"
            + " ss:\(selfSizing) ic:\(Self.size(view.intrinsicContentSize)) pcs:\(Self.size(controller.preferredContentSize))"
            + " lay:\(Int(controller.lastLayoutTotalHeight)) sp:e\(flag(split.isEligible))g\(flag(split.geometry != nil))"

        let host = controller.children.first?.view
            ?? view.subviews.first { String(describing: type(of: $0)).contains("Hosting") }
        let hostText = host.map { "\(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Self.size($0.frame.size))" } ?? "nil"
        let line3 = "kk o:\(String(describing: context.interfaceOrientation)) dk:\(context.deviceTypeForKeyboard.rawValue)"
            + " duo:\(flag(context.isDuoDevice))o\(flag(context.isDuoDeviceOpen))l\(flag(context.isDuoDeviceOpenInLandscape))"
            + " scr:\(Self.size(context.screenSize)) ch:\(controller.children.count) sub:\(view.subviews.count)"
            + " host:\(hostText) \(hingeText) div:\(divisionText(in: view))"

        let text = "\(line1)\n\(line2)\n\(line3)"
        if text != lastText {
            lastText = text
            label.text = text
            NSLog("[ROTDBG] %@ | %@ | %@", line1, line2, line3)
        }
        let frame = CGRect(x: 4, y: 0, width: max(0, view.bounds.width - 8), height: 36)
        if label.frame != frame { label.frame = frame }
        // KeyboardKit clears the view's subviews when it installs its keyboard view, so re-add.
        if label.superview !== view { view.addSubview(label) }
        if view.subviews.last !== label { view.bringSubviewToFront(label) }
    }
}
