import XCTest
@testable import LocalFlowCore

final class HotkeyStateMachineTests: XCTestCase {
    private func makeMachine() -> HotkeyStateMachine {
        HotkeyStateMachine(holdThreshold: 0.35, doubleTapWindow: 0.4)
    }

    // MARK: - Hold-to-talk

    func testHoldToTalk() {
        let m = makeMachine()
        XCTAssertEqual(m.handleKeyDown(at: 0.0), [.startRecording])
        XCTAssertEqual(m.state, .pressed(downTime: 0.0))
        // Held for 2s, then released → stop and process.
        XCTAssertEqual(m.handleKeyUp(at: 2.0), [.stopAndProcess])
        XCTAssertEqual(m.state, .idle)
        XCTAssertNil(m.timerDeadline)
    }

    func testHoldExactlyAtThresholdStops() {
        let m = makeMachine()
        _ = m.handleKeyDown(at: 1.0)
        XCTAssertEqual(m.handleKeyUp(at: 1.35), [.stopAndProcess])
    }

    // MARK: - Single accidental tap

    func testSingleTapCancelsAfterWindow() {
        let m = makeMachine()
        XCTAssertEqual(m.handleKeyDown(at: 0.0), [.startRecording])
        XCTAssertEqual(m.handleKeyUp(at: 0.1), []) // short tap: undecided
        XCTAssertEqual(m.state, .tapPending(upTime: 0.1))
        XCTAssertEqual(m.timerDeadline, 0.5)
        // No second tap → timer fires → cancel.
        XCTAssertEqual(m.timerFired(at: 0.5), [.cancelRecording])
        XCTAssertEqual(m.state, .idle)
    }

    func testStaleTimerIsIgnored() {
        let m = makeMachine()
        _ = m.handleKeyDown(at: 0.0)
        _ = m.handleKeyUp(at: 0.1)
        _ = m.handleKeyDown(at: 0.3) // second tap arrives → locked
        XCTAssertEqual(m.timerFired(at: 0.5), []) // stale timer must not cancel
        XCTAssertEqual(m.state, .locked)
    }

    // MARK: - Double-tap lock

    func testDoubleTapLocksThenTapStops() {
        let m = makeMachine()
        XCTAssertEqual(m.handleKeyDown(at: 0.0), [.startRecording])
        XCTAssertEqual(m.handleKeyUp(at: 0.1), [])
        XCTAssertEqual(m.handleKeyDown(at: 0.3), []) // recording continues, locked
        XCTAssertEqual(m.state, .locked)
        XCTAssertNil(m.timerDeadline)
        XCTAssertEqual(m.handleKeyUp(at: 0.4), []) // release of second tap ignored
        XCTAssertEqual(m.state, .locked)
        // Later: single tap stops.
        XCTAssertEqual(m.handleKeyDown(at: 5.0), [.stopAndProcess])
        XCTAssertEqual(m.handleKeyUp(at: 5.1), [])
        XCTAssertEqual(m.state, .idle)
    }

    func testSecondTapAfterWindowStartsFreshRecording() {
        let m = makeMachine()
        _ = m.handleKeyDown(at: 0.0)
        _ = m.handleKeyUp(at: 0.1)
        // Key down at 0.9 — beyond the 0.5 deadline, timer never fired (racy host).
        XCTAssertEqual(m.handleKeyDown(at: 0.9), [.cancelRecording, .startRecording])
        XCTAssertEqual(m.state, .pressed(downTime: 0.9))
    }

    func testKeyRepeatWhilePressedIsIgnored() {
        let m = makeMachine()
        _ = m.handleKeyDown(at: 0.0)
        XCTAssertEqual(m.handleKeyDown(at: 0.2), [])
        XCTAssertEqual(m.state, .pressed(downTime: 0.0))
    }

    func testResetReturnsToIdle() {
        let m = makeMachine()
        _ = m.handleKeyDown(at: 0.0)
        _ = m.handleKeyUp(at: 0.1)
        _ = m.handleKeyDown(at: 0.2) // locked
        m.reset()
        XCTAssertEqual(m.state, .idle)
        XCTAssertNil(m.timerDeadline)
        // Next press starts a normal new recording.
        XCTAssertEqual(m.handleKeyDown(at: 1.0), [.startRecording])
    }
}
