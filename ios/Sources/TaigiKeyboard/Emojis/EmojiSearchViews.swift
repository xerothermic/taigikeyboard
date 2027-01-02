// Emoji search, on screen: the key above the emoji keyboard that opens it, and the strip above the letters while it is open.

import ISEmojiView
import SwiftUI
import UIKit

/// Puts the key that opens the search above the emoji keyboard. KeyboardKit (11.3.2) leaves its toolbar out there and the
/// keyboard is lower by that, so the key takes the place of the candidate bar and the keyboard keeps its height.
struct EmojiSearchKeyPlace: ViewModifier {
    let isShown: Bool
    let onTap: () -> Void

    @Environment(\.candidateTheme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.top, isShown ? theme.height : 0)
            .overlay(alignment: .top) {
                if isShown {
                    EmojiSearchKey(action: onTap)
                        .frame(height: theme.height)
                }
            }
    }
}

private struct EmojiSearchKey: View {
    let action: () -> Void

    @Environment(\.candidateTheme) private var theme
    @Environment(DisplayLanguageStore.self) private var lang

    var body: some View {
        BarButton(action: action) { isPressed in
            HStack(spacing: 6) {
                Image(latinSystemName: "magnifyingglass")
                Text(verbatim: lang.string(.keyboardSearchEmoji))
            }
            .foregroundColor(theme.secondaryTextColor)
            .modifier(QueryField(theme: theme))
            .padding(.horizontal, QueryField.margin)
            .opacity(isPressed ? 0.5 : 1)
            .frame(height: theme.rowHeight)
        }
        .accessibilityLabel(lang.string(.keyboardSearchEmoji))
        .padding(.top, CandidateTheme.topInset)
    }
}

/// The strip of an open search, in the place of the candidate bar: the query with a caret, the emoji found for it, and a
/// cross that ends the search.
struct EmojiSearchRow: View {
    let search: EmojiSearch
    /// An emoji was tapped: what it writes, and the emoji that was found.
    let onPick: (_ emoji: String, _ found: FoundEmoji) -> Void
    let onClose: () -> Void

    @Environment(\.candidateTheme) private var theme
    @Environment(DisplayLanguageStore.self) private var lang

    /// How much of the strip the query takes, whatever its length, so that the emoji stay where they are.
    private static let queryShare: CGFloat = 0.3
    private static let emojiWidth: CGFloat = 46
    private static let closeWidth: CGFloat = 42
    private static let listID = "emoji_found"

    var body: some View {
        GeometryReader { strip in
            HStack(spacing: 0) {
                query
                    .frame(width: strip.size.width * Self.queryShare)
                if search.hasFoundNothing {
                    Text(verbatim: lang.string(.dictionaryNoResults))
                        .font(KeyboardFonts.globalFont(size: QueryField.fontSize))
                        .foregroundColor(theme.secondaryTextColor)
                        .frame(maxWidth: .infinity)
                } else {
                    emojiFound
                }
                closeButton
            }
            .padding(.top, CandidateTheme.topInset)
        }
        .frame(height: theme.height)
    }

    /// The end of it, should it be too long.
    private var query: some View {
        HStack(spacing: 1) {
            Text(verbatim: search.query)
                .truncationMode(.head)
                .foregroundColor(theme.primaryTextColor)
            Capsule()
                .fill(Color.accentColor)
                .frame(width: 2, height: 22)
            if search.query.isEmpty {
                Text(verbatim: lang.string(.keyboardSearchEmoji))
                    .minimumScaleFactor(0.6)
                    .foregroundColor(theme.secondaryTextColor)
            }
        }
        .lineLimit(1)
        .modifier(QueryField(theme: theme))
        .padding(.leading, QueryField.margin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lang.string(.keyboardSearchEmoji))
        .accessibilityValue(search.query)
    }

    private var emojiFound: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    if let toned = search.toned {
                        ForEach([toned.emoji] + toned.skinTones, id: \.self) { emoji in
                            button(for: emoji, of: toned)
                        }
                    } else {
                        ForEach(search.found, id: \.emoji) { found in
                            button(for: found.emoji, of: found)
                        }
                    }
                }
                .padding(.horizontal, QueryField.margin)
                .id(Self.listID)
            }
            .onChange(of: search.found) { proxy.scrollTo(Self.listID, anchor: .leading) }
            .onChange(of: search.toned) { proxy.scrollTo(Self.listID, anchor: .leading) }
        }
        .frame(maxHeight: .infinity)
    }

    /// Held, an emoji that comes in skin tones shows them, until one is picked or the cross takes them away.
    private func button(for emoji: String, of found: FoundEmoji) -> some View {
        BarButton(
            action: { onPick(emoji, found) },
            onLongPress: search.toned == nil && !found.skinTones.isEmpty ? { search.showSkinTones(of: found) } : nil,
        ) { isPressed in
            DrawnEmoji(emoji: emoji)
                .opacity(isPressed ? 0.5 : 1)
                .frame(width: Self.emojiWidth, height: theme.rowHeight)
        }
        .accessibilityLabel(emoji)
    }

    private var closeButton: some View {
        BarButton(action: onClose) { isPressed in
            Image(latinSystemName: "xmark.circle.fill")
                .font(KeyboardFonts.globalFont(size: 18))
                .foregroundColor(theme.secondaryTextColor)
                .opacity(isPressed ? 0.5 : 1)
                .frame(width: Self.closeWidth, height: theme.rowHeight)
        }
        .accessibilityLabel(lang.string(.commonClose))
    }
}

/// Puts the strip of an open search in the place of the candidate bar, which waits behind it as it was.
struct EmojiSearchCover: ViewModifier {
    /// Nil where nobody types (the theme preview).
    let search: EmojiSearch?
    let onPick: (_ emoji: String, _ found: FoundEmoji) -> Void
    let onClose: () -> Void

    func body(content: Content) -> some View {
        let openSearch = search?.isOpen == true ? search : nil
        content
            .opacity(openSearch == nil ? 1 : 0)
            .allowsHitTesting(openSearch == nil)
            .accessibilityHidden(openSearch != nil)
            .overlay {
                if let openSearch {
                    EmojiSearchRow(search: openSearch, onPick: onPick, onClose: onClose)
                }
            }
    }
}

/// What the key and the query look like: a field with a fill in the color of its text, which fits every theme.
private struct QueryField: ViewModifier {
    static let fontSize: CGFloat = 16
    static let margin: CGFloat = 8

    let theme: CandidateTheme

    func body(content: Content) -> some View {
        content
            .font(KeyboardFonts.globalFont(size: Self.fontSize))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.primaryTextColor.opacity(0.08)))
    }
}

private struct DrawnEmoji: UIViewRepresentable {
    let emoji: String

    func makeUIView(context _: Context) -> EmojiDrawingView {
        EmojiDrawingView()
    }

    func updateUIView(_ view: EmojiDrawingView, context _: Context) {
        if view.emoji != emoji {
            view.emoji = emoji
        }
    }
}
