import LocalAuthentication
import UIKit

/// Device-level capability probes used to pick default settings values.
///
/// Drives the globe-key default and the split-keyboard default
/// (`prefersSplitKeyboardByDefault`). Globe key: on iPad (stacked modal shows no
/// native switcher) and iPhone SE with Touch ID (no system gesture to switch
/// keyboards) the globe key should be visible by default; on modern iPhones
/// with Face ID the system shortcut already exists, so the default is off.
enum DeviceCapabilities {
    /// Whether the current device should show the globe key by default.
    /// `true` for iPad and Touch-ID iPhones, `false` otherwise.
    static var prefersGlobeKeyByDefault: Bool {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return true
        }
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }

        let laContext = LAContext()
        var error: NSError?
        _ = laContext.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        return laContext.biometryType == .touchID
    }

    /// Whether the Split Keyboard setting is on by default. Off on iPad: there the automatic
    /// split (`SplitKeyboardTrigger`) would split every full-screen keyboard, in portrait and in
    /// landscape (a 580 pt gap between 300 pt halves on an 11-inch iPad in landscape), while
    /// Apple's own iPad keyboard stays whole unless the user splits it. On elsewhere, like
    /// Android: no iPhone splits by itself except an unfolded foldable, which Apple splits too.
    static var prefersSplitKeyboardByDefault: Bool {
        UIDevice.current.userInterfaceIdiom != .pad
    }
}
