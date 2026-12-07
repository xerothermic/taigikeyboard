// Host app for the UI-simulator harness: one TextField focused on appear, and a
// status line the UI tests read back, because a third-party keyboard's keys are
// not in the accessibility tree:
//   "note=<h> safe=<h> top=<y> width=<w> screenH=<h>"
// note   = visible keyboard height from the keyboard frame notifications,
// safe   = the bottom safe-area inset SwiftUI applies (keyboard + home indicator),
// top    = keyboard top edge in window points (portrait typing taps use it),
// width  = keyboard width, screenH = interface-oriented screen height.

import SwiftUI
import UIKit

@main
struct UISimHostApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class KeyboardObserver: ObservableObject {
    @Published var noteHeight: CGFloat = 0
    @Published var top: CGFloat = 0
    @Published var width: CGFloat = 0
    @Published var screenHeight: CGFloat = 0

    private var tokens: [NSObjectProtocol] = []

    init() {
        let names: [Notification.Name] = [
            UIResponder.keyboardWillShowNotification,
            UIResponder.keyboardDidShowNotification,
            UIResponder.keyboardWillChangeFrameNotification,
            UIResponder.keyboardDidChangeFrameNotification,
            UIResponder.keyboardDidHideNotification,
        ]
        for name in names {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.handle(note)
            })
        }
    }

    private func handle(_ note: Notification) {
        let screen = (note.object as? UIScreen)
            ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        guard let bounds = screen?.bounds else { return }
        screenHeight = bounds.height
        if note.name == UIResponder.keyboardDidHideNotification {
            noteHeight = 0
            return
        }
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        // Visible part of the keyboard frame (screen coordinates are interface-oriented).
        let visible = max(0, min(end.height, bounds.maxY - end.minY))
        noteHeight = visible
        top = end.minY
        width = end.width
    }
}

struct ContentView: View {
    @StateObject private var keyboard = KeyboardObserver()
    @State private var text = ""
    @State private var safeBottom: CGFloat = 0
    @FocusState private var focused: Bool

    private var status: String {
        String(
            format: "note=%.1f safe=%.1f top=%.1f width=%.1f screenH=%.1f",
            keyboard.noteHeight, safeBottom, keyboard.top, keyboard.width, keyboard.screenHeight
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(status)
                .font(.caption.monospaced())
                .accessibilityIdentifier("kbHeight")
                .accessibilityLabel(status)
            TextField("Type here", text: $text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
                .accessibilityIdentifier("field")
            Spacer(minLength: 0)
        }
        .padding()
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { safeBottom = geometry.safeAreaInsets.bottom }
                    .onChange(of: geometry.safeAreaInsets.bottom) { _, value in safeBottom = value }
            }
        )
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { focused = true }
        }
    }
}
