import CoreGraphics
import ISEmojiView
import KeyboardKit
@testable import TaigiKeyboard
import UIKit
import XCTest

/// Real fingers in the search for an emoji. Whatever they do there, the text gets the emoji that is tapped and nothing
/// else.
@MainActor
final class EmojiSearchOnScreenTests: KeyboardOnScreenTestCase {
    /// Where the emoji keyboard keeps the recent emoji.
    private static let recentKeys = ["ISEmojiView.recent", "ISEmojiView.recent-freq"]

    private var search: EmojiSearch!
    private var storedRecents: [String: Any] = [:]

    override func setUp() async throws {
        try await super.setUp()
        search = try XCTUnwrap(controller.actionHandler).emojiSearch
        for key in Self.recentKeys {
            storedRecents[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        // The app has no `emoji.json`; only the keyboard extension does. None of these is one that a test looks for.
        let emoji = ["😀", "🍎", "🚗"].map { ISEmojiView.Emoji(emojis: [$0]) }
        let service = EmojiService(categories: [ISEmojiView.EmojiCategory(category: .smileysAndPeople, emojis: emoji)])
        service.delegate = controller
        controller.emojiServiceStorage = service
    }

    override func tearDown() async throws {
        for key in Self.recentKeys {
            UserDefaults.standard.set(storedRecents[key], forKey: key)
        }
        search = nil
        try await super.tearDown()
    }

    // MARK: - Where things are

    private func views<Wanted: UIView>(_: Wanted.Type) -> [Wanted] {
        func all(below view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap(all)
        }
        return all(below: window).compactMap { $0 as? Wanted }
    }

    private func frame(of view: UIView) -> CGRect {
        view.convert(view.bounds, to: window)
    }

    private func keyboard() throws -> CGRect {
        try frame(of: XCTUnwrap(surface.anchorView))
    }

    /// The candidate bar of a theme that comes with the app.
    private var barHeight: CGFloat {
        CandidateTheme.resolved(candidateTextSizeScale: 1, colorSettings: .default).height
    }

    /// The emoji keyboard, without the key above it, once it has settled.
    private func emojiKeyboard() throws -> CGRect {
        func found() -> CGRect? {
            views(EmojiView.self).map(frame).first { $0.height > 100 }
        }
        wait { found() != nil }
        fingers.wait(0.3)
        return try XCTUnwrap(found(), "the emoji keyboard is not there")
    }

    private func searchKey() throws -> CGPoint {
        let emoji = try emojiKeyboard()
        return CGPoint(x: emoji.midX, y: emoji.minY - barHeight / 2)
    }

    /// `emoji` in the strip of the search or in the emoji keyboard, once it is drawn there. The letters before the last one
    /// have found it too, in another place.
    private func place(of emoji: String) throws -> CGPoint {
        func drawn() -> UIView? {
            views(EmojiDrawingView.self).first { $0.emoji == emoji }
        }
        wait { !search.isLooking }
        fingers.wait(0.1)
        wait { drawn() != nil }
        let frame = try frame(of: XCTUnwrap(drawn(), "\(emoji) is not there"))
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// At the end of the strip.
    private func cross() throws -> CGPoint {
        let keyboard = try keyboard()
        return CGPoint(x: keyboard.maxX - 21, y: keyboard.minY + barHeight / 2)
    }

    // MARK: - What the fingers do

    private func type(_ text: String) throws {
        for character in text {
            try fingers.tap(place(of: character == " " ? .space : .character(String(character))))
        }
    }

    /// From the letters or from the emoji keyboard.
    private func openSearch() throws {
        if controller.state.keyboardContext.keyboardType != .emojis {
            try fingers.tap(place(of: .keyboardType(.emojis)))
        }
        try fingers.tap(searchKey())
        assertSoon(search.isOpen, true)
        try waitForTheLetters()
    }

    private func waitForTheLetters() throws {
        _ = try place(of: .character("d"))
        fingers.wait(0.3)
    }

    /// What `ABC` below the emoji does.
    private func leaveTheEmojiKeyboard() throws {
        controller.emojiKeyboardShouldSwitchToAlphabetic()
        try waitForTheLetters()
    }

    // MARK: - Writing

    func testEmojiOfTheStrip_isWritten_andNotOneLetterOfTheQuery() throws {
        try type("so")
        assertText("so")
        try openSearch()
        try type("dog")
        assertSoon(search.query, "dog")
        _ = try place(of: "🐕")
        XCTAssertEqual(proxy.fullDocument, "so")
        try fingers.tap(place(of: "🐕"))
        assertText("so🐕")
        try fingers.tap(place(of: "🐶"))
        assertText("so🐕🐶", "the search goes on")

        try fingers.tap(cross())
        assertSoon(search.isOpen, false)
        assertSoon(controller.state.keyboardContext.keyboardType, .emojis)
        XCTAssertEqual(proxy.fullDocument, "so🐕🐶")
        // Both are among the recent ones now, and the keyboard below the key writes as ever.
        _ = try emojiKeyboard()
        XCTAssertEqual(
            Set(RecentEmojisManager.sharedInstance.recentEmojis().compactMap(\.selectedEmoji)), ["🐕", "🐶"],
        )
        try fingers.tap(place(of: "🐕"))
        assertText("so🐕🐶🐕")
    }

    /// A word in Taigi, typed without its tone while another one is being composed in the text.
    func testEmojiForATaigiWord_endsTheCompositionInTheText_andTheCrossDoesNot() throws {
        write(in: .tl)
        try type("gua")
        assertText("gua")
        let manager = try XCTUnwrap(controller.actionHandler).composingManager
        XCTAssertTrue(manager.isComposing)
        try openSearch()
        try type("kau")
        _ = try place(of: "🐕")
        XCTAssertEqual(proxy.fullDocument, "gua")
        try fingers.tap(cross())
        try leaveTheEmojiKeyboard()
        XCTAssertTrue(manager.isComposing, "the composition waits")
        try type("n")
        assertText("guan")

        try openSearch()
        try type("kau")
        try fingers.tap(place(of: "🐕"))
        assertText("guan🐕")
        XCTAssertFalse(manager.isComposing)
    }

    func testSwipe_writesItsWordIntoTheQuery() throws {
        XCTAssertTrue(TouchReadingData.loadNow(for: StubEngineSettings(inputMode: .english)))
        controller.syncSettings()
        try openSearch()
        let way = try "hello".map { try place(of: .character(String($0))) }
        try fingers.down(at: way[0])
        for point in way.dropFirst() {
            try fingers.slide(to: point, in: 0.16)
        }
        try fingers.up()
        assertSoon(search.query, "hello")
        try fingers.tap(place(of: "👋"))
        assertText("👋")
        try fingers.tap(place(of: .backspace))
        assertSoon(search.query, "", "one press takes the word of the swipe back")
        XCTAssertEqual(proxy.fullDocument, "👋")
    }

    func testEmojiThatIsHeld_offersItsSkinTones() throws {
        try openSearch()
        try type("hello")
        for isPicked in [false, true] {
            try fingers.down(at: place(of: "👋"))
            assertSoon(search.toned?.emoji, "👋")
            try fingers.up()
            let tone = try place(of: "👋🏽")
            XCTAssertEqual(proxy.fullDocument, "", "holding it writes nothing")
            _ = try picture("emoji-search-skin-tones")
            try fingers.tap(isPicked ? tone : cross())
            assertSoon(search.toned, nil)
            XCTAssertTrue(search.isOpen)
            XCTAssertEqual(search.query, "hello")
        }
        assertText("👋🏽")
    }

    // MARK: - Keys that write no letter

    func testOtherKeys_doNothingToTheText() throws {
        try type("hello you")
        assertText("hello you")
        try openSearch()
        let (backspace, space) = try (place(of: .backspace), place(of: KeyboardAction.space))
        // Without a query there is nothing for them.
        for key in try [backspace, space, backspace, place(of: .primary(.return))] {
            try fingers.tap(key)
        }
        try type("dog cat")
        assertSoon(search.query, "dog cat")
        // A slide over the letters takes words.
        try fingers.down(at: backspace)
        try fingers.slide(to: CGPoint(x: backspace.x - 40, y: backspace.y), in: 0.25)
        assertSoon(search.query, "dog ")
        try fingers.up()
        // A finger that stays on the space bar takes hold of no caret.
        try fingers.down(at: space)
        fingers.wait(0.8)
        try fingers.slide(to: CGPoint(x: space.x - 60, y: space.y), in: 0.4)
        XCTAssertFalse(controller.state.keyboardContext.isSpacebarDragGestureActive)
        try fingers.up()
        // Held, Backspace goes on until the query is empty, and not a step further.
        try fingers.down(at: backspace)
        wait { search.query.isEmpty }
        fingers.wait(0.6)
        try fingers.up()
        XCTAssertEqual(search.query, "")
        XCTAssertEqual(proxy.fullDocument, "hello you")
        XCTAssertEqual(proxy.documentContextAfterInput ?? "", "", "the caret is where it was")
    }

    /// One thumb is still on a key when the other one ends the search.
    func testKeysThatAreDownAsTheSearchEnds_doNothingToTheText() throws {
        try type("so")
        assertText("so")
        for key in [KeyboardAction.character("g"), .space, .backspace] {
            for hold in [0, 0.7] {
                try openSearch()
                try type("dog")
                try fingers.down(1, at: place(of: key))
                fingers.wait(hold)
                try fingers.down(2, at: cross())
                try fingers.up(2)
                assertSoon(search.isOpen, false)
                fingers.wait(0.6)
                try fingers.up(1)
                fingers.wait(0.2)
                XCTAssertEqual(proxy.fullDocument, "so", "\(key) held for \(hold) s. \(diary.summary)")
                try leaveTheEmojiKeyboard()
            }
        }
        try type("g")
        assertText("sog", "the keys write into the text again")
    }

    // MARK: - The end of a search

    func testEmojiKey_goesBackToTheEmojiKeyboard() throws {
        try openSearch()
        try type("dog")
        try fingers.tap(place(of: .keyboardType(.emojis)))
        assertSoon(search.isOpen, false)
        assertSoon(controller.state.keyboardContext.keyboardType, .emojis)
        try openSearch()
        XCTAssertEqual(search.query, "", "a new search")
        XCTAssertEqual(proxy.fullDocument, "")
    }

    func testAnotherField_endsTheSearch() throws {
        let field = UITextField()
        controller.textWillChange(field)
        try openSearch()
        try type("dog")
        controller.textWillChange(field)
        XCTAssertTrue(search.isOpen, "the same field")
        controller.textWillChange(UITextField())
        XCTAssertFalse(search.isOpen)
        try type("dog")
        assertText("dog", "the letters are for the new field")
    }

    func testKeyboardThatGoesAway_endsTheSearch() throws {
        try openSearch()
        try type("dog")
        window.rootViewController = UIViewController()
        assertSoon(search.isOpen, false)
        XCTAssertEqual(proxy.fullDocument, "")
    }

    // MARK: - What it looks like

    func testEmojiKeyboard_hasTheKeyAboveIt_andIsAsHighAsTheLetters() throws {
        let letters = try keyboard()
        try fingers.tap(place(of: .keyboardType(.emojis)))
        let emoji = try emojiKeyboard()
        let page = try keyboard()
        _ = try picture("emoji-search-key")
        XCTAssertEqual(page.height, letters.height, accuracy: 1, "the page is as high as that of the letters")
        XCTAssertEqual(emoji.maxY, page.maxY, accuracy: 1, "the emoji reach down to the end")
        // KeyboardKit makes the page 5 points lower than what is in it (its edge insets): the letters go beyond the end by
        // that, the emoji into the bar. What is drawn of the key ends 10 points above the end of the bar.
        XCTAssertGreaterThanOrEqual(emoji.minY - page.minY, barHeight - 6, "there is room for the key above them")
        // An emoji at the top of them is not under the key.
        try fingers.tap(place(of: "😀"))
        assertText("😀")
    }

    /// What a key of the top row shows above itself lies over the strip.
    func testPopUpOfTheTopRow_isOverTheStrip() throws {
        try openSearch()
        try type("dog")
        _ = try place(of: "🐕")
        fingers.wait(0.3)
        let before = try picture("emoji-search")
        try fingers.down(at: place(of: .character("t")))
        fingers.wait(0.2)
        let changes = try XCTUnwrap(picture("emoji-search-pop-up").changes(since: before), "no pop-up")
        try fingers.up()
        let strip = try keyboard().minY + barHeight
        XCTAssertLessThan(changes.minY / Self.pictureScale, strip - 10)
    }

    /// The letters stay small at the start of a sentence, and the text has its capital again after the search.
    func testLetters_staySmallAtTheStartOfASentence() throws {
        let context = controller.state.keyboardContext
        context.settings.isAutocapitalizationEnabled = true
        try openSearch()
        fingers.wait(0.3)
        XCTAssertEqual(context.keyboardCase, .lowercased)
        try type("dog")
        fingers.wait(0.3)
        XCTAssertEqual(context.keyboardCase, .lowercased)
        try fingers.tap(cross())
        assertSoon(search.isOpen, false)
        controller.emojiKeyboardShouldSwitchToAlphabetic()
        assertSoon(context.keyboardCase, .uppercased)
    }

    func testSearch_onAKeyboardForOneHand() throws {
        for shape in [nil, ErgonomicShapeChoice.leftArc, .rightArc] {
            for hand in shape == nil ? [OneHandedMode.left, .right] : [.off] {
                let name = shape.map { "\($0)" } ?? "\(hand)"
                diary.begin(name)
                let (keys, bend) = (surface.keys, surface.bend)
                if let shape {
                    controller.selectErgonomicShape(shape)
                } else {
                    SharedSettings.shared.oneHandedMode = hand
                }
                controller.syncSettings()
                controller.state.keyboardContext.notifyDisplayChange()
                wait { surface.keys.count == 26 && (surface.keys != keys || surface.bend != bend) }
                XCTAssertTrue(surface.keys != keys || surface.bend != bend, name)
                try waitForTheLetters()
                proxy.reset()

                let height = try keyboard().height
                try openSearch()
                XCTAssertEqual(try keyboard().height, height, accuracy: 0.5, "\(name): the strip is as high as the bar")
                try type("dog")
                _ = try place(of: "🐕")
                _ = try picture("emoji-search-\(name)")
                try fingers.tap(place(of: "🐕"))
                assertText("🐕", name)
                try fingers.tap(place(of: .keyboardType(.emojis)))
                assertSoon(search.isOpen, false, name)
                _ = try emojiKeyboard()
                XCTAssertEqual(try keyboard().height, height, accuracy: 0.5, "\(name): and so is the key")
                try leaveTheEmojiKeyboard()
            }
        }
    }

    /// The GoodTaigi grid writes into the text, so the letters stand in its place during a search.
    func testSearch_fromTheGoodTaigiGrid_hasLetters() throws {
        SharedSettings.shared.selectGoodTaigi(.tl)
        write(in: .tl)
        wait { surface.keys.isEmpty }
        XCTAssertTrue(surface.keys.isEmpty, "the grid is there")
        controller.state.keyboardContext.keyboardType = .emojis
        try openSearch()
        try type("kau")
        assertSoon(search.query, "kau")
        try fingers.tap(place(of: "🐕"))
        assertText("🐕")
        try fingers.tap(cross())
        assertSoon(search.isOpen, false)
        controller.emojiKeyboardShouldSwitchToAlphabetic()
        wait { surface.keys.isEmpty }
        XCTAssertTrue(surface.keys.isEmpty, "the grid is there again")
    }

    // MARK: - Memory

    /// A search gives back the words of the emoji that it read, and the strip the emoji that it drew.
    func testSearchingOnAndOn_keepsNoMemory() throws {
        try openSearch()
        func look(for word: String) {
            search.type(word)
            wait { search.best != nil }
            XCTAssertNotNil(search.best, word)
            // They are drawn.
            fingers.wait(0.1)
            while !search.query.isEmpty {
                search.deleteBackward()
            }
        }
        look(for: "dog")
        let before = EmojiKeyboardMemoryTests.footprintMegabytes()
        let words = [
            "cat", "bird", "fish", "fruit", "drink", "car", "boat", "ball", "music", "book", "clock", "sun", "rain", "tree",
            "flower", "house", "hand", "heart", "face", "hat", "shoe", "food", "flag", "arrow", "moon", "animal", "baby",
            "money", "phone", "tool",
        ]
        for word in words {
            autoreleasepool { look(for: word) }
        }
        XCTAssertLessThan(EmojiKeyboardMemoryTests.footprintMegabytes() - before, 15)
    }
}
