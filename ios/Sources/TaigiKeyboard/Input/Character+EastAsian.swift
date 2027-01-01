// Tells text written without spaces between words (Hanji and what is set with it) from the rest.

import Foundation

extension Character {
    /// Hanji, Kana, Bopomofo, and the full-width marks and forms set with them. By Unicode block:
    /// CJK Radicals Supplement through CJK Unified Ideographs, the CJK compatibility and
    /// full-width blocks, and the supplementary ideographic planes.
    var isEastAsian: Bool {
        switch unicodeScalars.first?.value ?? 0 {
        case 0x2E80 ... 0x9FFF, 0xF900 ... 0xFAFF, 0xFE30 ... 0xFE4F, 0xFF00 ... 0xFFEF, 0x20000 ... 0x3FFFF:
            true
        default:
            false
        }
    }
}
