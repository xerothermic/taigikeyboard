import Foundation

// MARK: - Shared-Core Candidate

// Pure logic, Foundation-only. Eligible for cross-platform extraction.

/// The POJ marker options the engine reads when it renders text: the two
/// double-tap folds that compose `o͘` / `ⁿ` (`oo` / `nn`) and Nasal mark in POJ capitals, the
/// case rule of the nasal marker it composed (`SIÂᴺ` after a capital, or
/// always `ⁿ`; `behavioral-invariants.md` §53).
///
/// Carried as an explicit value so `ComposingState` / `ToneConverter` stay
/// Foundation-pure. The wrapper reads the booleans from
/// `EngineSettingsProvider.current` at call time (live read — see
/// `EngineSettingsProvider`), then passes them through.
public struct PojMarkerOptions: Equatable {
    public let isDoubleTapOOEnabled: Bool
    public let isDoubleTapNNEnabled: Bool
    public let isNasalMarkerUppercaseEnabled: Bool

    public init(isDoubleTapOOEnabled: Bool, isDoubleTapNNEnabled: Bool, isNasalMarkerUppercaseEnabled: Bool) {
        self.isDoubleTapOOEnabled = isDoubleTapOOEnabled
        self.isDoubleTapNNEnabled = isDoubleTapNNEnabled
        self.isNasalMarkerUppercaseEnabled = isNasalMarkerUppercaseEnabled
    }

    /// The letters a–z of a word as the composition will show them: `hoo` as `ho͘`, `khoann` as `khoaⁿ`. Once
    /// they are being composed the engine renders them, by the same rules (`phonetics::tone_render`).
    func rendered(_ letters: String) -> String {
        var text = ""
        var previous: Character = "-"
        var rest = Substring(letters)
        while let letter = rest.popFirst() {
            let isDouble = rest.first?.lowercased() == letter.lowercased()
            if isDouble, isDoubleTapOOEnabled, "oO".contains(letter) {
                rest.removeFirst()
                text += "\(letter)\u{0358}"
            } else if isDouble, isDoubleTapNNEnabled, "nN".contains(letter), "aeiouAEIOU".contains(previous) {
                rest.removeFirst()
                text += isNasalMarkerUppercaseEnabled && previous.isUppercase ? "\u{1D3A}" : "\u{207F}"
            } else {
                text.append(letter)
            }
            previous = letter
        }
        return text
    }
}
