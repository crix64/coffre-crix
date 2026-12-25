// CoffreTests/DoorSceneTests.swift
import XCTest
@testable import Coffre

final class DoorSceneTests: XCTestCase {
    func testDialBringsTypedDigitUnderPointer() {
        var scene = DoorScene()
        for (i, digit) in [4, 8, 2, 9, 1, 6].enumerated() {
            let t = Double(i)
            scene.type(digit, at: t)
            let angle = scene.dial.value(at: t + 0.5)
            let onTop = ((-angle / 36).truncatingRemainder(dividingBy: 10) + 10).truncatingRemainder(dividingBy: 10)
            XCTAssertEqual(onTop.rounded().truncatingRemainder(dividingBy: 10), Double(digit), accuracy: 0.001)
            XCTAssertLessThanOrEqual(abs(scene.dial.to - scene.dial.from), 180.001)   // toujours par le plus court
        }
        XCTAssertEqual(scene.code, "482916")
        XCTAssertEqual(scene.ring.value(at: 10), 1)
        scene.type(3, at: 11)
        XCTAssertEqual(scene.digits.count, 6)
    }

    func testDeleteAndReset() {
        var scene = DoorScene()
        scene.type(4, at: 0); scene.type(8, at: 1); scene.deleteLast(at: 2)
        XCTAssertEqual(scene.code, "4")
        XCTAssertEqual(scene.ring.value(at: 5), 1.0 / 6, accuracy: 1e-9)
        scene.deny(at: 6)
        scene.type(1, at: 6.1)                       // ignoré pendant le refus
        XCTAssertEqual(scene.code, "4")
        scene.reset(at: 8)
        XCTAssertEqual(scene.code, "")
        XCTAssertEqual(scene.ring.value(at: 9), 0)
    }

    func testStopsRedrawingWhenIdle() {
        var scene = DoorScene()
        scene.type(4, at: 100)
        XCTAssertTrue(scene.isAnimating(at: 100.1))
        XCTAssertFalse(scene.isAnimating(at: 100.6))   // sinon la batterie se viderait pour rien
        scene.open(at: 101)
        XCTAssertTrue(scene.isAnimating(at: 103))
    }

    func testOpeningOrder() {
        let o = DoorScene.Opening.self
        XCTAssertLessThan(o.latch(7) + o.latchDuration, o.shackle.start)      // verrous avant cadenas
        XCTAssertLessThanOrEqual(o.shackle.start + o.shackle.duration, o.doors.start)
        XCTAssertLessThan(o.card.start + o.card.duration, o.zoom.start)
        XCTAssertEqual(o.zoom.start + o.zoom.duration, o.end, accuracy: 1e-9)
    }
}
