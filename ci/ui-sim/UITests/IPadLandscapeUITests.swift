// iPad landscape regression (PERSONAL CI, NOT FOR UPSTREAM): with the Split Keyboard setting never
// touched, the TaigiKeyboard rows must span the width in landscape, not two narrow halves pushed to
// the screen edges around an empty gap (11-inch iPad, 1180 pt: 300 pt halves, 580 pt gap).
//
// A third-party keyboard's keys are not in the accessibility tree, so the test reads the keyboard
// frame from the host's "kbHeight" status line and the key layout from the pixels of a screenshot:
// on each horizontal line through the key rows it finds the edges (sharp brightness steps: key caps,
// shadows, glyphs) and the flat stretches between them. A split keyboard has one flat stretch of
// about half the width in the middle of every row; a whole keyboard has key edges every key width.
// Every number it decides on is printed as "UISIM|<device>|landscape|..." (screenshots in CI are
// zip artifacts that cannot be downloaded, so the log has to tell the story).
//
// Environment (TEST_RUNNER_ prefix stripped by xcodebuild):
//   UISIM_DEVICE  label for the log and the screenshot names (default "sim").
//   UISIM_EXPECT  "whole" (default) or "split": the control run builds the app with the old default
//                 (split on) and expects the split, to show that the check can tell the two apart.

import XCTest

final class IPadLandscapeUITests: XCTestCase {
    /// CandidateTheme.standard.height (baseHeight 50 + bottomPadding 6): the toolbar spans the
    /// width either way and is left out of the scan.
    static let toolbarHeight: CGFloat = 56
    /// A whole keyboard's widest flat stretch on a letter row is one key (or the gap between two
    /// keys); the split gap is 49% of 1180 pt and 56% of 1366 pt. The control run's split must
    /// exceed `splitMinimumFraction`, the fixed app's whole rows stay under `wholeMaximumFraction`.
    static let wholeMaximumFraction: CGFloat = 0.20
    static let splitMinimumFraction: CGFloat = 0.35
    /// "A key near the centre": an edge within this share of the width from the centre line.
    static let centreBandFraction: CGFloat = 0.05
    /// Brightness step (0...1) between neighbouring pixels that counts as an edge.
    static let edgeThreshold: CGFloat = 0.035

    let app = XCUIApplication()

    var device: String { ProcessInfo.processInfo.environment["UISIM_DEVICE"] ?? "sim" }
    var expectsSplit: Bool { ProcessInfo.processInfo.environment["UISIM_EXPECT"] == "split" }

    override func setUpWithError() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func test1_LandscapeKeyRowsSpanTheWidth() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            log("skipped: not an iPad")
            throw XCTSkip("iPad only.")
        }
        let ours = ensureOurKeyboard()
        XCTAssertTrue(ours, "TaigiKeyboard did not come up (see the UISIM|switch lines).")
        guard ours else { return }

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2.0)
        var m = readStatus()
        let deadline = Date().addingTimeInterval(4)
        while m.width <= m.note || m.note < 120, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            m = readStatus()
        }
        let window = app.windows.firstMatch.frame
        log("frame keyboard top=\(fmt(m.top)) height=\(fmt(m.note)) width=\(fmt(m.width)) screenH=\(fmt(m.screenH)) window=\(fmt(window.width))x\(fmt(window.height)) expect=\(expectsSplit ? "split" : "whole")")
        XCTAssertGreaterThan(m.width, m.screenH, "Not in landscape: keyboard width \(m.width), screen height \(m.screenH).")
        XCTAssertGreaterThan(m.note, 120, "Keyboard height \(m.note) pt in landscape.")

        let shot = XCUIScreen.main.screenshot()
        attach(shot, name: "landscape-keyboard")
        guard let image = Pixels(screenshot: shot.image, pointSize: window.size, log: { self.log($0) }) else {
            XCTFail("Could not read the screenshot's pixels.")
            return
        }

        // The key rows: below the toolbar, inside the keyboard frame (interface coordinates).
        let keyboardTop = m.top > 0 ? m.top : window.height - m.note
        let rowsTop = keyboardTop + Self.toolbarHeight + 4
        let rowsBottom = min(window.height, keyboardTop + m.note) - 4
        let left = max(0, (window.width - m.width) / 2)
        let width = m.width
        let centre = left + width / 2
        var lines: [Line] = []
        var y = rowsTop
        while y <= rowsBottom {
            lines.append(image.line(atY: y, from: left, to: left + width, threshold: Self.edgeThreshold))
            y += 3
        }
        XCTAssertGreaterThan(lines.count, 10, "Too few scan lines (rows \(rowsTop)...\(rowsBottom)).")
        guard !lines.isEmpty else { return }

        // Per line: the widest flat stretch and whether a key edge lies near the centre.
        let widest = lines.map { $0.widestStretch.length / width }.sorted()
        let medianWidest = widest[widest.count / 2]
        let nearCentre = lines.filter { $0.hasEdge(near: centre, within: width * Self.centreBandFraction) }.count
        let centreShare = CGFloat(nearCentre) / CGFloat(lines.count)
        let centreGaps = lines.map { $0.stretch(containing: centre) }

        // The key "frames" on a few lines spread over the rows: flat stretches of 20 pt and up.
        for index in stride(from: 0, to: lines.count, by: max(1, lines.count / 6)) {
            let line = lines[index]
            let spans = line.stretches.filter { $0.length >= 20 }
                .map { "\(fmt($0.start - left))-\(fmt($0.end - left))" }
                .joined(separator: " ")
            log("line y=\(fmt(line.y)) edges=\(line.edges.count) widest=\(fmt(line.widestStretch.start - left))-\(fmt(line.widestStretch.end - left)) spans=[\(spans)]")
        }
        let centreSpan = centreGaps.map { $0.length }.sorted()[centreGaps.count / 2]
        log("result lines=\(lines.count) medianWidestStretch=\(fmt(medianWidest * width))pt (\(pct(medianWidest)) of \(fmt(width))) edgeNearCentre=\(pct(centreShare)) of lines medianCentreStretch=\(fmt(centreSpan))pt split=\(medianWidest >= Self.splitMinimumFraction)")

        if expectsSplit {
            XCTAssertGreaterThanOrEqual(
                medianWidest, Self.splitMinimumFraction,
                "Control run: expected a split gap of at least \(pct(Self.splitMinimumFraction)) of the width, found \(pct(medianWidest))."
            )
            XCTAssertLessThan(centreShare, 0.5, "Control run: expected no keys near the centre, found edges there on \(pct(centreShare)) of lines.")
        } else {
            XCTAssertLessThan(
                medianWidest, Self.wholeMaximumFraction,
                "Key rows do not span the width: the widest empty stretch is \(fmt(medianWidest * width)) pt (\(pct(medianWidest)) of \(fmt(width)) pt) on most lines."
            )
            XCTAssertGreaterThanOrEqual(
                centreShare, 0.5,
                "No key near the centre of the keyboard on most lines (\(pct(centreShare)) of lines have one)."
            )
        }
    }

    // MARK: - Pixels

    struct Stretch {
        var start: CGFloat
        var end: CGFloat
        var length: CGFloat { end - start }
    }

    /// One horizontal scan line, in interface points.
    struct Line {
        var y: CGFloat
        var edges: [CGFloat]
        var start: CGFloat
        var end: CGFloat

        var stretches: [Stretch] {
            let bounds = [start] + edges + [end]
            return zip(bounds, bounds.dropFirst()).map { Stretch(start: $0, end: $1) }
        }

        var widestStretch: Stretch {
            stretches.max { $0.length < $1.length } ?? Stretch(start: start, end: end)
        }

        func stretch(containing x: CGFloat) -> Stretch {
            stretches.first { $0.start <= x && x <= $0.end } ?? Stretch(start: x, end: x)
        }

        func hasEdge(near x: CGFloat, within distance: CGFloat) -> Bool {
            edges.contains { abs($0 - x) <= distance }
        }
    }

    /// The screenshot as brightness values, turned to match the interface orientation.
    struct Pixels {
        let width: Int
        let height: Int
        let scale: CGFloat
        let luma: [CGFloat]

        init?(screenshot: UIImage, pointSize: CGSize, log: (String) -> Void) {
            // Draw with the image's own orientation applied.
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let pixelSize = CGSize(width: screenshot.size.width * screenshot.scale, height: screenshot.size.height * screenshot.scale)
            var oriented = UIGraphicsImageRenderer(size: pixelSize, format: format).image { _ in
                screenshot.draw(in: CGRect(origin: .zero, size: pixelSize))
            }
            let landscapeWindow = pointSize.width > pointSize.height
            if (pixelSize.width > pixelSize.height) != landscapeWindow {
                // The screenshot came in the device's portrait orientation: turn it so the keyboard
                // (bottom of the interface after .landscapeLeft) ends up at the bottom.
                log("screenshot \(Int(pixelSize.width))x\(Int(pixelSize.height)) does not match the window; rotating")
                let turned = CGSize(width: pixelSize.height, height: pixelSize.width)
                let portrait = oriented
                oriented = UIGraphicsImageRenderer(size: turned, format: format).image { context in
                    let cg = context.cgContext
                    cg.translateBy(x: turned.width / 2, y: turned.height / 2)
                    cg.rotate(by: -.pi / 2)
                    portrait.draw(in: CGRect(x: -pixelSize.width / 2, y: -pixelSize.height / 2, width: pixelSize.width, height: pixelSize.height))
                }
            }
            guard let cgImage = oriented.cgImage, pointSize.width > 0 else { return nil }
            width = cgImage.width
            height = cgImage.height
            scale = CGFloat(width) / pointSize.width
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            let drawn: Bool = rgba.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            var values = [CGFloat](repeating: 0, count: width * height)
            for index in 0 ..< width * height {
                let r = CGFloat(rgba[index * 4]), g = CGFloat(rgba[index * 4 + 1]), b = CGFloat(rgba[index * 4 + 2])
                values[index] = (0.299 * r + 0.587 * g + 0.114 * b) / 255
            }
            luma = values
            log("screenshot pixels=\(width)x\(height) scale=\(String(format: "%.2f", scale))")
        }

        /// Edges along the line at `y` between `from` and `to` (all in points). A step to the pixel
        /// two to the left catches anti-aliased edges; edges closer than 2 pt merge.
        func line(atY y: CGFloat, from: CGFloat, to: CGFloat, threshold: CGFloat) -> Line {
            let row = min(height - 1, max(0, Int((y * scale).rounded())))
            let first = max(2, Int((from * scale).rounded()))
            let last = min(width - 1, Int((to * scale).rounded()))
            var edges: [CGFloat] = []
            if first <= last {
                for x in first ... last {
                    let here = luma[row * width + x]
                    let step = max(abs(here - luma[row * width + x - 1]), abs(here - luma[row * width + x - 2]) * 0.75)
                    guard step > threshold else { continue }
                    let point = CGFloat(x) / scale
                    if let previous = edges.last, point - previous < 2 { continue }
                    edges.append(point)
                }
            }
            return Line(y: y, edges: edges, start: from, end: to)
        }
    }

    // MARK: - Keyboard (same approach as KeyboardUITests on testflight/ui-sim)

    struct Status {
        var note: CGFloat = 0
        var top: CGFloat = 0
        var width: CGFloat = 0
        var screenH: CGFloat = 0
    }

    func readStatus() -> Status {
        let label = app.staticTexts["kbHeight"]
        guard label.waitForExistence(timeout: 2) else { return Status() }
        var values: [String: CGFloat] = [:]
        for part in label.label.split(separator: " ") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2, let number = Double(pair[1]) {
                values[String(pair[0])] = CGFloat(number)
            }
        }
        return Status(note: values["note"] ?? 0, top: values["top"] ?? 0, width: values["width"] ?? 0, screenH: values["screenH"] ?? 0)
    }

    /// Our keyboard is up when a keyboard is showing but XCUI sees no system keyboard keys.
    func ourKeyboardIsUp() -> Bool {
        let systemKeys = app.keyboards.firstMatch.exists && app.keyboards.keys.count > 0
        return readStatus().note > 0 && !systemKeys
    }

    func focusField() {
        let field = app.textFields["field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Host TextField missing.")
        field.tap()
        let deadline = Date().addingTimeInterval(6)
        while readStatus().note <= 0, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    func tapNextKeyboard() -> Bool {
        let candidates = [
            app.keyboards.buttons["Next keyboard"],
            app.buttons["Next keyboard"],
            app.keyboards.buttons["Next Keyboard"],
            app.buttons["Next Keyboard"],
        ]
        for button in candidates where button.exists {
            button.tap()
            Thread.sleep(forTimeInterval: 1.0)
            return true
        }
        return false
    }

    func ensureOurKeyboard() -> Bool {
        focusField()
        for attempt in 0 ..< 5 {
            if ourKeyboardIsUp() {
                print("UISIM|\(device)|switch|TaigiKeyboard up after \(attempt) globe taps")
                return true
            }
            if !tapNextKeyboard() {
                print("UISIM|\(device)|switch|no Next keyboard button (attempt \(attempt), keyboards=\(app.keyboards.count), height=\(fmt(readStatus().note)))")
                return false
            }
        }
        let up = ourKeyboardIsUp()
        print("UISIM|\(device)|switch|after 5 globe taps ours=\(up)")
        return up
    }

    // MARK: - Output

    func attach(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func log(_ message: String) {
        print("UISIM|\(device)|landscape|\(message)")
    }

    func fmt(_ value: CGFloat) -> String { String(format: "%.1f", value) }
    func pct(_ value: CGFloat) -> String { String(format: "%.0f%%", value * 100) }
}
