// Test support: render a SwiftUI view and read its RGBA pixels (row 0 = top).

import SwiftUI
import XCTest

struct RenderedPixels {
    /// Where the pictures go that a test keeps; nil where nobody wants them (`KeyboardOnScreenTestCase`).
    static var directory: URL? {
        ProcessInfo.processInfo.environment["PICTURES_DIR"].map { URL(fileURLWithPath: $0) }
    }

    let width: Int
    let height: Int
    private let rgba: [UInt8]
    private let image: CGImage

    @MainActor
    init(_ view: some View, scale: CGFloat) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        try self.init(XCTUnwrap(renderer.cgImage))
    }

    /// Renders through a window, for a view that contains UIKit views: `ImageRenderer` draws a
    /// placeholder in their place.
    @MainActor
    init(hosting view: some View, size: CGSize) throws {
        // Centered in a much larger window: the device safe area shifts a view in a window about its height.
        let margin: CGFloat = 200
        let bounds = CGRect(x: 0, y: 0, width: size.width + 2 * margin, height: size.height + 2 * margin)
        let host = UIHostingController(rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea())
        let window = UIWindow(frame: bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        var isCaptured = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            isCaptured = host.view.drawHierarchy(in: bounds.offsetBy(dx: -margin, dy: -margin), afterScreenUpdates: true)
        }
        XCTAssertTrue(isCaptured, "drawHierarchy captured no image")
        try self.init(XCTUnwrap(image.cgImage))
    }

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.rgba = rgba
        self.image = image
    }

    func keep(as name: String) throws {
        guard let directory = Self.directory else { return }
        try XCTUnwrap(UIImage(cgImage: image).pngData()).write(to: directory.appendingPathComponent("\(name).png"))
    }

    /// (red, green, blue) at column `x`, row `y`.
    func rgb(x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
        let i = (y * width + x) * 4
        return (rgba[i], rgba[i + 1], rgba[i + 2])
    }

    /// The smallest rectangle around every pixel that is not as it was in `before`, a picture of the same size; nil when
    /// none changed.
    func changes(since before: RenderedPixels) -> CGRect? {
        precondition(width == before.width && height == before.height)
        let bytesPerRow = width * 4
        var (left, right, top, bottom) = (width, -1, height, -1)
        rgba.withUnsafeBytes { new in
            before.rgba.withUnsafeBytes { old in
                for y in 0 ..< height {
                    let row = y * bytesPerRow
                    guard let newRow = new.baseAddress, let oldRow = old.baseAddress,
                          memcmp(newRow + row, oldRow + row, bytesPerRow) != 0
                    else { continue }
                    func isChanged(_ x: Int) -> Bool {
                        memcmp(newRow + row + x * 4, oldRow + row + x * 4, 4) != 0
                    }
                    (top, bottom) = (min(top, y), y)
                    left = min(left, (0 ..< width).first(where: isChanged) ?? left)
                    right = max(right, (0 ..< width).last(where: isChanged) ?? right)
                }
            }
        }
        guard right >= 0 else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}
