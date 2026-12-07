// PERSONAL TEST BUILD ONLY, NOT FOR UPSTREAM. Shows on the keyboard whether a keyboard extension
// gets the foldable iPhone's fold state: one debug line at the top-left, also sent to NSLog.
// UIHingeInteraction / UIHinge / UIView.ReservedRegion are iOS 27.1 SDK API (Swift 6.4, Xcode
// 27.1); an older SDK or OS shows "hinge: unavailable".

import UIKit

@MainActor
final class HingeProbe {
    private weak var view: UIView?
    private let label = UILabel()
    /// The UIHingeInteraction, held untyped so the stored property builds on older SDKs.
    private var interaction: AnyObject?
    private var hingeText = "hinge: unavailable"
    private var lastLine = ""

    init(view: UIView) {
        self.view = view
        label.font = .monospacedSystemFont(ofSize: 9, weight: .medium)
        label.textColor = .systemRed
        label.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.75)
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.isUserInteractionEnabled = false
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                let interaction = UIHingeInteraction { [weak self] _, update in
                    self?.hingeDidUpdate(update)
                }
                self.interaction = interaction
                view.addInteraction(interaction)
            }
        #endif
        refresh()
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

    /// Re-reads the regions and size, redraws the line on top, logs it when it changed.
    func refresh() {
        guard let view else { return }
        let size = view.bounds.size
        let line = "\(hingeText) div: \(divisionText(in: view)) kb: \(Int(size.width))x\(Int(size.height))"
        label.text = line
        label.frame = CGRect(x: 4, y: 0, width: max(0, size.width - 8), height: 12)
        // KeyboardKit clears the view's subviews when it installs its keyboard view, so re-add.
        if label.superview !== view { view.addSubview(label) }
        view.bringSubviewToFront(label)
        if line != lastLine {
            lastLine = line
            NSLog("[HINGE] %@", line)
        }
    }
}
