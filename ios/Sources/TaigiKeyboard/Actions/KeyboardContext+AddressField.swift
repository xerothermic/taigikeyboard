import KeyboardKit

extension KeyboardContext {
    /// Whether the text field takes an address, for e-mail or for the web, whose letters mean themselves.
    /// The bottom row has a key for it there (`CustomLayoutService.applyInputTypeKey`).
    var isAddressField: Bool {
        textInputType == .emailAddress || textInputType == .url
    }
}
