import XCTest

@testable import HijackCore

final class DictationRecoveryTests: XCTestCase {
    let rime = "im.rime.inputmethod.Squirrel.Hans"

    func testReturnStopsToggleAndSwallowsRepeatsUntilRelease() {
        let rig = Rig(toggle: true)
        rig.pressUntilListening()
        rig.release()
        XCTAssertFalse(rig.otherKey(36))
        rig.clock.advance(0.6)
        XCTAssertFalse(rig.engine.handle(KeyInput(kind: .keyDown, code: 36, isRepeat: true)))
        XCTAssertTrue(rig.otherKey(49))
        XCTAssertFalse(rig.otherKey(36, down: false))
        XCTAssertTrue(rig.otherKey(36))
    }

    func testFreshPressPassesAfterLostStopKeyRelease() {
        let rig = Rig(toggle: true)
        rig.pressUntilListening()
        rig.release()
        XCTAssertFalse(rig.otherKey(36))
        rig.engine.screenLocked()
        rig.engine.reconcileAfterWake(.screenUnlock)
        XCTAssertTrue(rig.otherKey(36))
        XCTAssertTrue(rig.otherKey(36, down: false))
    }

    func testNewSwitchSupersedesRetryWithinOneSession() {
        let rig = Rig()
        rig.engine.switchTo(Rig.voice, "switch to")
        rig.clock.advance(0.05)
        rig.engine.switchTo(Rig.english, "restore")
        rig.clock.advance(0.2)
        XCTAssertEqual(rig.sources.selected, [Rig.voice, Rig.english])
    }

    private func justRestored() -> Rig {
        let rig = Rig()
        rig.pressUntilListening()
        rig.release()
        for _ in 0..<300 where rig.sources.currentID == Rig.voice { rig.clock.advance(0.01) }
        XCTAssertEqual(rig.sources.currentID, Rig.english)
        return rig
    }

    func testRestoreRetryRespectsManualChange() {
        let rig = justRestored()
        rig.sources.currentID = rime
        rig.engine.inputSourceChanged()
        rig.clock.advance(0.2)
        XCTAssertEqual(rig.sources.currentID, rime)
        XCTAssertEqual(rig.sink.reports.last?.phase, "done")
        XCTAssertEqual(rig.sink.reports.last?.detail, "")
    }

    func testRestoreRetryDoesNotInterruptNextDictation() {
        let rig = justRestored()
        rig.press()
        rig.clock.advance(0.3)
        XCTAssertEqual(rig.sources.selected, [Rig.voice, Rig.english, Rig.voice])
        XCTAssertEqual(rig.engine.machine.state, .listening)
    }

    func testInterveningSourceChangeCancelsLateFollowRestore() {
        let rig = Rig(follow: true)
        rig.probes.micTool = false
        rig.probes.micDevice = false
        rig.press()
        rig.clock.advance(0.55)
        rig.release()
        rig.clock.advance(2.7)
        rig.sources.currentID = rime
        rig.engine.inputSourceChanged()
        rig.sources.currentID = Rig.voice
        rig.engine.inputSourceChanged()
        rig.clock.advance(3)
        XCTAssertEqual(rig.sources.currentID, Rig.voice)
        XCTAssertTrue(rig.sources.selected.isEmpty)
    }
}
