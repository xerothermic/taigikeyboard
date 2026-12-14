// Runs the steps of .sim-shots.yml against the app under test (PERSONAL CI, NOT FOR UPSTREAM).
//
// ci/sim-shots/sim_shots.py writes <dir>/steps.json and starts this test with SIMSHOTS_DIR=<dir> (passed as
// TEST_RUNNER_SIMSHOTS_DIR). UI steps run here; host steps (shot, launch, openurl, ...) are handed back to the
// script: this test writes <dir>/req-<i> and waits for <dir>/done-<i> ("ok|error<TAB>text"). Every step's result
// goes to <dir>/ui-results.txt as "<i><TAB>ok|error<TAB>text". A step that fails does not stop the others.

import XCTest

struct SimShotsPlan: Decodable {
    let bundleId: String
    let hostTimeout: Double
    let steps: [SimShotsStep]
}

struct SimShotsStep: Decodable {
    let i: Int
    let kind: String
    let op: String
    let args: [String]
}

struct SimShotsError: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

final class SimShotsUITests: XCTestCase {
    var dir = URL(fileURLWithPath: "/tmp")
    var results: [String] = []

    func testSteps() throws {
        continueAfterFailure = true
        guard let path = ProcessInfo.processInfo.environment["SIMSHOTS_DIR"], !path.isEmpty else {
            XCTFail("SIMSHOTS_DIR is not set")
            return
        }
        dir = URL(fileURLWithPath: path)
        let data = try Data(contentsOf: dir.appendingPathComponent("steps.json"))
        let plan = try JSONDecoder().decode(SimShotsPlan.self, from: data)
        let app = XCUIApplication(bundleIdentifier: plan.bundleId)
        app.activate()
        _ = app.wait(for: .runningForeground, timeout: 20)

        for step in plan.steps {
            var good = true
            var text = "ok"
            if step.kind == "host" {
                (good, text) = askHost(step, timeout: plan.hostTimeout)
                if step.op == "launch" {
                    app.activate()
                    _ = app.wait(for: .runningForeground, timeout: 20)
                }
            } else {
                do {
                    text = try runUI(step, app: app)
                } catch {
                    good = false
                    text = "\(error)"
                    if text.contains("no element") { saveTree(app, step.i) }
                }
            }
            record(step.i, good, text)
        }
    }

    // MARK: - host steps

    func askHost(_ step: SimShotsStep, timeout: Double) -> (Bool, String) {
        let req = dir.appendingPathComponent("req-\(step.i)")
        let done = dir.appendingPathComponent("done-\(step.i)")
        try? "\(step.i)".write(to: req, atomically: true, encoding: .utf8)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let answer = try? String(contentsOf: done, encoding: .utf8) {
                let parts = answer.split(separator: "\t", maxSplits: 1).map(String.init)
                return (parts.first == "ok", parts.count > 1 ? parts[1] : "ok")
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return (false, "the host did not answer within \(Int(timeout)) s")
    }

    // MARK: - UI steps

    func runUI(_ step: SimShotsStep, app: XCUIApplication) throws -> String {
        let a = step.args
        switch step.op {
        case "wait":
            Thread.sleep(forTimeInterval: min(120, Double(a.first ?? "1") ?? 1))
        case "tap":
            try need(a, 1, "tap <target> or tap @x,y")
            if let p = point(app, a[0]) { p.tap() } else { try element(app, a.joined(separator: " ")).tap() }
        case "doubletap":
            try need(a, 1, "doubletap <target> or doubletap @x,y")
            if let p = point(app, a[0]) { p.doubleTap() } else { try element(app, a.joined(separator: " ")).doubleTap() }
        case "longpress":
            try need(a, 1, "longpress <target> [seconds]")
            let seconds = a.count > 1 ? (Double(a[a.count - 1]) ?? 1) : 1
            let target = a.count > 1 && Double(a[a.count - 1]) != nil ? a.dropLast().joined(separator: " ") : a.joined(separator: " ")
            if let p = point(app, target) { p.press(forDuration: seconds) } else { try element(app, target).press(forDuration: seconds) }
        case "type":
            try need(a, 1, "type <text>")
            app.typeText(a.joined(separator: " "))
        case "swipe":
            try need(a, 1, "swipe up|down|left|right [target]")
            var on: XCUIElement = app
            if a.count > 1 { on = try element(app, a.dropFirst().joined(separator: " ")) }
            switch a[0].lowercased() {
            case "up": on.swipeUp()
            case "down": on.swipeDown()
            case "left": on.swipeLeft()
            case "right": on.swipeRight()
            default: throw SimShotsError("swipe up, down, left or right")
            }
        case "drag":
            try need(a, 2, "drag @x1,y1 @x2,y2 [seconds]")
            guard let from = point(app, a[0]), let to = point(app, a[1]) else { throw SimShotsError("drag needs two points like @0.5,0.8") }
            from.press(forDuration: a.count > 2 ? (Double(a[2]) ?? 0.5) : 0.5, thenDragTo: to)
        case "rotate":
            try need(a, 1, "rotate portrait|landscape|landscape-left|landscape-right|upside-down")
            switch a[0].lowercased() {
            case "portrait": XCUIDevice.shared.orientation = .portrait
            case "landscape", "landscape-left": XCUIDevice.shared.orientation = .landscapeLeft
            case "landscape-right": XCUIDevice.shared.orientation = .landscapeRight
            case "upside-down": XCUIDevice.shared.orientation = .portraitUpsideDown
            default: throw SimShotsError("rotate portrait, landscape, landscape-left, landscape-right or upside-down")
            }
            Thread.sleep(forTimeInterval: 1.0)
        case "waitfor":
            try need(a, 1, "waitfor <target> [seconds]")
            let seconds = a.count > 1 ? Double(a[a.count - 1]) : nil
            let target = seconds != nil ? a.dropLast().joined(separator: " ") : a.joined(separator: " ")
            _ = try element(app, target, timeout: seconds ?? 10)
        case "home":
            XCUIDevice.shared.press(.home)
        case "tree":
            return "saved " + saveTree(app, step.i)
        default:
            throw SimShotsError("unknown UI step \(step.op)")
        }
        return "ok"
    }

    func need(_ a: [String], _ n: Int, _ usage: String) throws {
        if a.count < n { throw SimShotsError("usage: \(usage)") }
    }

    /// "@x,y" with x and y from 0 to 1 across the app's window.
    func point(_ app: XCUIApplication, _ s: String) -> XCUICoordinate? {
        guard s.hasPrefix("@") else { return nil }
        let nums = s.dropFirst().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == 2 else { return nil }
        return app.coordinate(withNormalizedOffset: CGVector(dx: nums[0], dy: nums[1]))
    }

    /// An element whose accessibility identifier or label is the text; else one whose label contains it.
    func element(_ app: XCUIApplication, _ target: String, timeout: Double = 10) throws -> XCUIElement {
        let exact = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", target, target)).firstMatch
        if exact.waitForExistence(timeout: timeout) { return exact }
        let loose = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", target)).firstMatch
        if loose.waitForExistence(timeout: 1) { return loose }
        throw SimShotsError("no element with identifier or label \"\(target)\" (the accessibility tree was saved)")
    }

    @discardableResult
    func saveTree(_ app: XCUIApplication, _ i: Int) -> String {
        let name = String(format: "tree-%02d.txt", i + 1)
        try? app.debugDescription.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        return name
    }

    func record(_ i: Int, _ good: Bool, _ text: String) {
        let clean = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
        results.append("\(i)\t\(good ? "ok" : "error")\t\(clean)")
        try? (results.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("ui-results.txt"), atomically: true, encoding: .utf8)
    }
}
