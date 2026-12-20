import XCTest
@testable import HijackCore

final class PasswordRecoveryTests: XCTestCase {
    private let rime = "im.rime.inputmethod.Squirrel.Hans"

    private func begin(_ r: Rig, secure: Bool = true) -> PasswordRecovery {
        let recovery = PasswordRecovery(engine: r.engine) { r.clock.now.timeIntervalSinceReferenceDate }
        r.probes.frontBundleID = PasswordRestore.chrome
        r.tap.secureInputOn = secure
        r.sources.currentID = PasswordRestore.us
        recovery.changed()
        r.engine.inputSourceChanged()
        return recovery
    }

    func testSameChromeTabRestoresOnceAfterSecureInputEnds() {
        let r = Rig(follow: true, current: rime)
        let recovery = begin(r)
        r.clock.advance(169.657)
        XCTAssertEqual(r.sources.selected, [])
        XCTAssertEqual(r.sink.lines.filter { $0.contains("confirmed waiting reason=secure") }.count, 1)
        r.tap.secureInputOn = false
        r.clock.advance(2)
        XCTAssertEqual(r.sources.selected, [rime])
        XCTAssertTrue(r.sink.has("target=\(rime) accepted=true actual=\(rime)"))
        recovery.changed()
        r.clock.advance(10)
        XCTAssertEqual(r.sources.selected, [rime])
    }

    func testRapidFocusChangesAndSecureReentryRestartSettling() {
        let r = Rig(follow: true, current: rime)
        let recovery = begin(r)
        r.tap.secureInputOn = false
        for app in ["other", "codex"] {
            r.probes.frontBundleID = app
            recovery.activated(app)
            r.clock.advance(0.4)
            XCTAssertEqual(r.sources.selected, [])
        }
        r.tap.secureInputOn = true
        r.clock.advance(6)
        XCTAssertEqual(r.sources.selected, [])
        r.tap.secureInputOn = false
        r.clock.advance(2)
        XCTAssertEqual(r.sources.selected, [rime])
        recovery.reset()
    }

    func testInvalidationStopsScheduledWork() {
        for event in ["manual", "lock", "dictation", "system", "login"] {
            let r = Rig(follow: true, current: rime)
            let recovery = begin(r)
            r.tap.secureInputOn = false
            r.clock.advance(0.65)
            switch event {
            case "manual":
                r.sources.currentID = Rig.english
                recovery.changed()
                r.sources.currentID = PasswordRestore.us
                recovery.changed()
            case "lock": recovery.reset()
            case "dictation": r.engine.generation += 1
            case "system": r.sources.currentID = rime
            default: r.probes.frontBundleID = "com.apple.loginwindow"
            }
            r.clock.advance(5)
            XCTAssertEqual(r.sources.selected, [], event)
            XCTAssertTrue(r.sink.has("input recovery cancelled"), event)
            recovery.reset()
        }
    }

    func testDelayedConfirmationAndManualUS() {
        for verified in [true, false] {
            let r = Rig(follow: true, current: rime)
            let recovery = begin(r, secure: false)
            r.tap.secureInputOn = verified
            r.clock.advance(4)
            r.tap.secureInputOn = false
            r.clock.advance(2)
            XCTAssertEqual(r.sources.selected, verified ? [rime] : [])
            recovery.reset()
        }
    }

    func testLongManagerVisitWaitsForExitAndLogsRejectedSelectionOnce() {
        let r = Rig(follow: true, current: rime)
        let recovery = begin(r)
        r.tap.secureInputOn = false
        for app in ["com.apple.LocalAuthentication.UIAgent", "com.1password.1password"] {
            r.probes.frontBundleID = app
            recovery.activated(app)
            r.clock.advance(180)
            XCTAssertEqual(r.sources.selected, [])
        }
        r.sources.refuse.insert(rime)
        r.probes.frontBundleID = "codex"
        recovery.activated(r.probes.frontBundleID)
        r.clock.advance(3)
        XCTAssertEqual(r.sources.selected, [rime])
        XCTAssertTrue(r.sink.has("target=\(rime) accepted=false actual=\(PasswordRestore.us)"))
        recovery.reset()
    }

    func testManagerActivationKeepsDelayedSecureObservationAlive() {
        let r = Rig(follow: true, current: rime)
        let recovery = begin(r, secure: false)
        r.probes.frontBundleID = "com.1password.1password"
        recovery.activated(r.probes.frontBundleID)
        r.tap.secureInputOn = true
        r.clock.advance(3)
        r.tap.secureInputOn = false
        r.probes.frontBundleID = "codex"
        recovery.activated(r.probes.frontBundleID)
        r.clock.advance(1)
        XCTAssertEqual(r.sources.selected, [rime])
    }
}
