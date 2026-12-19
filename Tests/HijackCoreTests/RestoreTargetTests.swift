import XCTest

@testable import HijackCore

final class RestoreTargetTests: XCTestCase {
    private let rime = "im.rime.inputmethod.Squirrel.Hans"
    private let us = PasswordRestore.us

    private func select(_ id: String, in r: Rig) {
        r.sources.currentID = id
        r.engine.inputSourceChanged()
    }

    private func dictate(_ r: Rig, expected: String, key: Bool = false) {
        if key { r.press() }
        r.probes.micTool = true
        select(Rig.voice, in: r)
        r.clock.advance(1)
        if key { r.release() }
        r.probes.micTool = false
        r.clock.advance(3)
        XCTAssertEqual(r.sources.selected, [expected])
    }

    func testSecureUSDoesNotReplaceRimeEvenWhenKeyArrivesBeforeVoiceSwitch() {
        let r = Rig(follow: true, current: rime)
        r.tap.secureInputOn = true
        select(us, in: r)
        r.tap.secureInputOn = false
        XCTAssertEqual(r.supervisor.lastOtherSource, rime)
        dictate(r, expected: rime, key: true)
    }

    func testLockedUSSurvivesDuplicateNotificationAfterUnlock() {
        let r = Rig(follow: true, current: rime)
        r.engine.screenLocked()
        select(us, in: r)
        r.engine.reconcileAfterWake(.screenUnlock)
        r.engine.inputSourceChanged()
        dictate(r, expected: rime)
    }

    func testAuthenticationSheetBeforeSecureFlagKeepsRime() {
        let r = Rig(follow: true, current: rime)
        r.probes.frontBundleID = "com.apple.LocalAuthentication.UIAgent"
        select(us, in: r)
        XCTAssertTrue(r.sink.lines.contains("restore memory ignored=\(us) reason=authentication target=\(rime)"))
        r.probes.frontBundleID = "com.google.Chrome"
        dictate(r, expected: rime)
    }

    func testSecureStartupKeepsPersistedRime() {
        let r = Rig(follow: true, current: us, start: false)
        r.supervisor.lastOtherSource = rime
        r.tap.secureInputOn = true
        r.engine.start()
        r.tap.secureInputOn = false
        dictate(r, expected: rime)
    }

    func testDelayedAuthenticationRevisesOnlyConfirmedUS() {
        for (authenticated, duplicate) in [(true, false), (true, true), (false, false)] {
            let r = Rig(follow: true, current: rime)
            var recovery = PasswordRestore(current: rime)
            recovery.changed(to: us, app: PasswordRestore.chrome, secure: false, idle: true, now: 0, generation: r.engine.generation)
            select(us, in: r)
            if duplicate {
                r.tap.secureInputOn = true
                select(us, in: r)
                r.tap.secureInputOn = false
            }
            recovery.observe(app: PasswordRestore.chrome, secure: authenticated, now: 0.5)
            r.engine.reviewTemporaryUS(recovery.verifiedTicket, now: 0.5)
            XCTAssertEqual(r.sources.selected, [])
            dictate(r, expected: authenticated ? rime : us)
        }
    }

    func testNormalUSAfterAuthenticationIsRespected() {
        let r = Rig(follow: true, current: rime)
        r.tap.secureInputOn = true
        select(us, in: r)
        r.tap.secureInputOn = false
        select(rime, in: r)
        select(us, in: r)
        dictate(r, expected: us)
    }
}
