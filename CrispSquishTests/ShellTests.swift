import XCTest
import StoreKit
@MainActor
final class ShellTests: XCTestCase {
    func testOnlyAnActiveCanvasMayRetryAudioAfterAStartFailure() {
        var gate = SoundGate()
        gate.active = true
        XCTAssertFalse(gate.mayStart(at: 0))
        gate.enabled = true
        XCTAssertTrue(gate.mayStart(at: 0))
        gate.failed(at: 1)
        XCTAssertFalse(gate.mayStart(at: 1.99))
        XCTAssertTrue(gate.mayStart(at: 2))
        gate.active = false
        XCTAssertFalse(gate.mayStart(at: 3))
    }

    func testAudioInterruptionDoesNotResumeOverMuteOrInBackground() {
        var gate = SoundGate()
        gate.enabled = true; gate.active = true
        gate.beginInterruption()
        gate.active = false; gate.active = true; gate.userInput(at: 0)
        XCTAssertFalse(gate.allowed)
        gate.muted = true
        gate.endInterruption(resume: true)
        XCTAssertFalse(gate.allowed)
        gate.active = false; gate.muted = false
        XCTAssertFalse(gate.allowed)
        gate.active = true
        XCTAssertTrue(gate.allowed)
        gate.beginInterruption(); gate.endInterruption(resume: false)
        XCTAssertFalse(gate.allowed)
        gate.userInput(at: 1)
        XCTAssertTrue(gate.allowed)
    }

    func testMissingEndRequiresSuccessfulSessionActivationAndThrottlesFailures() throws {
        var gate = SoundGate()
        gate.enabled = true; gate.active = true
        gate.beginInterruption(); gate.active = false
        XCTAssertNil(gate.userInput(at: 1))
        gate.active = true
        XCTAssertFalse(gate.mayStart(at: 2))
        XCTAssertNil(gate.userInput(at: 2, simulated: true))
        XCTAssertNotNil(gate.userInput(at: 2))
        gate.failed(at: 2)
        XCTAssertTrue(gate.interrupted)
        XCTAssertNil(gate.userInput(at: 2.99))
        let old = try XCTUnwrap(gate.userInput(at: 3))
        gate.beginInterruption(); gate.didActivate(for: old)
        XCTAssertFalse(gate.allowed)
        let current = try XCTUnwrap(gate.userInput(at: 4))
        XCTAssertFalse(gate.allowed)
        gate.didActivate(for: current)
        XCTAssertTrue(gate.allowed)
    }

    func testOnlyARealPressOrClosingFoldCanRestartAudioAfterReset() {
        var gate = SoundGate()
        gate.enabled = true; gate.active = true
        gate.resetServices()
        gate.userInput(at: 0, simulated: true)
        XCTAssertFalse(gate.allowed)
        gate.userInput(at: 1, simulated: false)
        XCTAssertTrue(gate.allowed)
    }

    func testMediaResetNeedsANewGestureEvenIfAnInterruptionEndsLater() {
        var gate = SoundGate()
        gate.enabled = true; gate.active = true
        gate.loseServices(); gate.userInput(at: 0)
        XCTAssertFalse(gate.allowed)
        gate.beginInterruption(); gate.resetServices(); gate.userInput(at: 1)
        gate.endInterruption(resume: true)
        XCTAssertFalse(gate.allowed)
        gate.active = false; gate.userInput(at: 2); gate.active = true
        XCTAssertFalse(gate.allowed)
        gate.userInput(at: 3)
        XCTAssertTrue(gate.allowed)
    }

    func testDenseTicksAndPressesCannotStealEitherCrunchLane() {
        var mix = SoundMix()
        XCTAssertEqual(mix.lane(.crunch, at: 0), 0)
        XCTAssertEqual(mix.lane(.tick, at: 0), 2)
        XCTAssertEqual(mix.lane(.squish, at: 0), 3)
        for _ in 0..<100 {
            XCTAssertNil(mix.lane(.tick, at: 0.044))
            XCTAssertNil(mix.lane(.squish, at: 0.044))
        }
        XCTAssertEqual(mix.lane(.pop, at: 0.045), 4)
        XCTAssertEqual(mix.lane(.tick, at: 0.045), 2)
        XCTAssertEqual(mix.lane(.squish, at: 0.045), 3)
        XCTAssertEqual(mix.lane(.crunch, at: 0.050), 1)
        XCTAssertEqual(mix.lane(.crunch, at: 0.100), 0)
    }

}
