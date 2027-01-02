import UIKit
import XCTest

/// Fingers for tests of the keyboard on screen. Their events enter UIKit where those of the glass do, so hit-testing,
/// gesture recognisers and SwiftUI's gestures work on them as they do on a device.
///
/// A unit test has no public way to make a touch. This is the one that WebKit's test runner takes
/// (`Tools/TestRunnerShared/cocoa/HIDEventGenerator`): digitizer events of IOKit, handed to UIKit for one window. None of
/// these functions is in a public header; the app never calls them.
///
/// UIKit works on an event in the next turn of the run loop: every step ends with a pause.
@MainActor
final class RealFingers {
    private static let enqueue = NSSelectorFromString("_enqueueHIDEvent:")

    private let window: UIWindow
    private let hid: HID
    /// What UIKit knows the window by in an event.
    private let context: UInt32
    /// Where the fingers that are down are, in the window.
    private var places: [Int: CGPoint] = [:]

    init(in window: UIWindow) throws {
        self.window = window
        hid = try HID()
        let contextId = "_contextId"
        XCTAssertTrue(UIApplication.shared.responds(to: Self.enqueue))
        XCTAssertTrue(window.responds(to: NSSelectorFromString(contextId)))
        context = try XCTUnwrap(window.value(forKey: contextId) as? NSNumber).uint32Value
    }

    func down(_ finger: Int = 1, at point: CGPoint, then pause: TimeInterval = 0.04) throws {
        XCTAssertNil(places[finger], "finger \(finger) is down already")
        places[finger] = point
        try send(finger, mask: HID.touch | HID.range)
        wait(pause)
    }

    func move(_ finger: Int = 1, to point: CGPoint, then pause: TimeInterval = 0.01) throws {
        places[finger] = point
        try send(finger, mask: HID.position)
        wait(pause)
    }

    /// Goes straight to `point` in `time`.
    func slide(_ finger: Int = 1, to point: CGPoint, in time: TimeInterval) throws {
        let start = try XCTUnwrap(places[finger])
        let steps = max(Int(time / 0.016), 1)
        for step in 1 ... steps {
            let share = CGFloat(step) / CGFloat(steps)
            let place = CGPoint(x: start.x + share * (point.x - start.x), y: start.y + share * (point.y - start.y))
            try move(finger, to: place, then: 0.016)
        }
    }

    func up(_ finger: Int = 1, then pause: TimeInterval = 0.04) throws {
        try send(finger, mask: HID.touch | HID.range, isLifting: true)
        places[finger] = nil
        wait(pause)
    }

    func tap(_ point: CGPoint) throws {
        try down(at: point)
        try up()
    }

    func wait(_ time: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(time))
    }

    /// One event for the whole hand: `finger` with what is new of it, the others where they rest.
    private func send(_ finger: Int, mask: UInt32, isLifting: Bool = false) throws {
        let time = mach_absolute_time()
        let isTouching = !(isLifting && places.count == 1)
        let hand = try XCTUnwrap(hid.createHand(
            nil, time, HID.hand, 0, 0, mask & ~HID.range, 0, 0, 0, 0, 0, 0, isTouching ? 1 : 0, isTouching ? 1 : 0, 0,
        )).takeRetainedValue()
        hid.setInteger(hand, HID.isDisplayIntegrated, 1)
        for (number, place) in places.sorted(by: { $0.key < $1.key }) {
            let isDown: UInt32 = number == finger && isLifting ? 0 : 1
            let event = try XCTUnwrap(hid.createFinger(
                nil, time, UInt32(number), 2, number == finger ? mask : 0,
                place.x, place.y, 0, 0, 0, isDown, isDown, 0,
            )).takeRetainedValue()
            hid.append(hand, event, 0)
        }
        hid.setDigitizerInfo(hand, context, 0, 0, nil, 0, 0)
        UIApplication.shared.perform(Self.enqueue, with: hand)
    }
}

/// What `RealFingers` needs of IOKit and BackBoardServices, as WebKit declares it (`IOKitSPI.h`,
/// `BackBoardServicesSPI.h`).
private struct HID {
    /// `kIOHIDDigitizerEventRange`, `…Touch`, `…Position`.
    static let range: UInt32 = 1 << 0
    static let touch: UInt32 = 1 << 1
    static let position: UInt32 = 1 << 2
    /// `kIOHIDDigitizerTransducerTypeHand`
    static let hand: UInt32 = 3
    /// `kIOHIDEventFieldDigitizerIsDisplayIntegrated`; a digitizer's fields begin at its type, 11, times 2^16.
    static let isDisplayIntegrated: UInt32 = 11 << 16 | 25

    /// allocator, time, transducer, index, identity, mask, buttons, x, y, z, tip pressure, barrel pressure, in range,
    /// touching, options
    typealias CreateHand = @convention(c) (
        CFAllocator?, UInt64, UInt32, UInt32, UInt32, UInt32, UInt32,
        Double, Double, Double, Double, Double, UInt32, UInt32, UInt32
    ) -> Unmanaged<AnyObject>?
    /// allocator, time, index, identity, mask, x, y, z, tip pressure, twist, in range, touching, options
    typealias CreateFinger = @convention(c) (
        CFAllocator?, UInt64, UInt32, UInt32, UInt32,
        Double, Double, Double, Double, Double, UInt32, UInt32, UInt32
    ) -> Unmanaged<AnyObject>?
    typealias Append = @convention(c) (AnyObject, AnyObject, UInt32) -> Void
    typealias SetInteger = @convention(c) (AnyObject, UInt32, Int) -> Void
    /// event, window context, may be a system gesture, changes one, display, time of the first touch, greatest force
    typealias SetDigitizerInfo = @convention(c) (AnyObject, UInt32, UInt8, UInt8, CFString?, Double, Float) -> Void

    let createHand: CreateHand
    let createFinger: CreateFinger
    let append: Append
    let setInteger: SetInteger
    let setDigitizerInfo: SetDigitizerInfo

    init() throws {
        let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        let backBoard = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_NOW)
        func function<Function>(_ name: String, in library: UnsafeMutableRawPointer?) throws -> Function {
            try unsafeBitCast(XCTUnwrap(dlsym(XCTUnwrap(library, name), name), name), to: Function.self)
        }
        createHand = try function("IOHIDEventCreateDigitizerEvent", in: ioKit)
        createFinger = try function("IOHIDEventCreateDigitizerFingerEvent", in: ioKit)
        append = try function("IOHIDEventAppendEvent", in: ioKit)
        setInteger = try function("IOHIDEventSetIntegerValue", in: ioKit)
        setDigitizerInfo = try function("BKSHIDEventSetDigitizerInfo", in: backBoard)
    }
}
