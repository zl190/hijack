import XCTest
@testable import HijackCore

final class PasswordRestoreTests: XCTestCase {
    let rime = "im.rime.inputmethod.Squirrel.Hans"
    let codex = "com.openai.codex"

    func transition(
        _ prior: String? = "im.rime.inputmethod.Squirrel.Hans", app: String = PasswordRestore.chrome,
        secure: Bool = true, idle: Bool = true
    ) -> PasswordRestore {
        var state = PasswordRestore(current: prior)
        state.changed(to: PasswordRestore.us, app: app, secure: secure, idle: idle, now: 0, generation: 2)
        return state
    }

    func testChromeToCodex() throws {
        var state = transition()
        let ticket = try XCTUnwrap(state.depart(to: codex, now: 1))
        XCTAssertNil(state.depart(to: codex, now: 1))
        XCTAssertEqual(ticket.target(current: PasswordRestore.us, secure: false, idle: true, now: 24, generation: 2), rime)
    }

    func testIgnoreUnrelatedSwitches() {
        for var state in [
            transition(nil), transition(PasswordRestore.us), transition("other"), transition(app: codex),
            transition(secure: false), transition(idle: false),
        ] {
            XCTAssertNil(state.depart(to: codex, now: 1))
        }
    }

    func testManualChangeCancels() {
        var state = transition()
        state.changed(to: "other", app: PasswordRestore.chrome, secure: false, idle: true, now: 4, generation: 2)
        state.changed(to: PasswordRestore.us, app: PasswordRestore.chrome, secure: false, idle: true, now: 5, generation: 2)
        XCTAssertNil(state.depart(to: codex, now: 1))
    }

    func testUnknownDestinationOrLoginCancels() {
        for app in ["com.apple.loginwindow", nil] {
            var state = transition()
            XCTAssertNil(state.depart(to: app, now: 1))
            XCTAssertNil(state.depart(to: codex, now: 1))
        }
    }

    func testRecheckBeforeRestoring() throws {
        var state = transition()
        let ticket = try XCTUnwrap(state.depart(to: codex, now: 1))
        let us = PasswordRestore.us
        XCTAssertNil(ticket.target(current: rime, secure: false, idle: true, now: 24, generation: 2))
        XCTAssertNil(ticket.target(current: us, secure: true, idle: true, now: 24, generation: 2))
        XCTAssertNil(ticket.target(current: us, secure: false, idle: false, now: 24, generation: 2))
        XCTAssertNil(ticket.target(current: us, secure: false, idle: true, now: 24, generation: 3))
        XCTAssertEqual(ticket.target(current: us, secure: false, idle: true, now: 121, generation: 2), rime)
    }

    func testConfirmedUSRestoresAfterLongAuthentication() throws {
        var state = transition()
        let us = PasswordRestore.us
        let ticket = try XCTUnwrap(state.focus(app: codex, current: us, secure: false, idle: true, now: 169.657, generation: 2))
        XCTAssertEqual(ticket.target(current: us, secure: false, idle: true, now: 170.257, generation: 2), rime)
        XCTAssertNil(state.depart(to: codex, now: 171))
    }

    func testSecureInputEndingInChromeRestoresOnce() throws {
        var state = transition()
        let us = PasswordRestore.us
        func focus(_ time: Double, secure: Bool) -> PasswordRestore.Ticket? {
            state.focus(app: PasswordRestore.chrome, current: us, secure: secure, idle: true, now: time, generation: 2)
        }
        for time in [1.0, 12, 170] {
            XCTAssertNil(focus(time, secure: true))
            XCTAssertEqual(state.verifiedTicket?.rememberedSource(current: us, now: time, generation: 2), rime)
        }
        let ticket = try XCTUnwrap(focus(171, secure: false))
        XCTAssertEqual(ticket.target(current: us, secure: false, idle: true, now: 172, generation: 2), rime)
        XCTAssertNil(focus(173, secure: false))
    }

    func testNewDictationInvalidatesPendingRecoveryEvenDuringSecureInput() {
        var state = transition()
        XCTAssertNil(state.focus(app: codex, current: PasswordRestore.us, secure: true, idle: true, now: 1, generation: 3))
        XCTAssertFalse(state.waiting)
        XCTAssertNil(state.depart(to: codex, now: 170))
    }

    func testLongUnverifiedUSIsNeverClaimed() {
        var state = transition(secure: false)
        XCTAssertNil(
            state.focus(app: PasswordRestore.chrome, current: PasswordRestore.us, secure: true, idle: true, now: 169.657, generation: 2))
        XCTAssertFalse(state.waiting)
    }

    func testFocusChurnAndRenewedSecureInputWhileSettling() throws {
        var state = transition()
        func focus(_ app: String, _ time: Double, secure: Bool = false, settled: Bool = false) -> PasswordRestore.Ticket? {
            state.focus(app: app, current: PasswordRestore.us, secure: secure, idle: true, now: time, generation: 2, settled: settled)
        }
        XCTAssertNil(focus(codex, 1))
        XCTAssertNil(focus(PasswordRestore.chrome, 1.1))
        XCTAssertNil(focus(PasswordRestore.chrome, 1.7, secure: true, settled: true))
        let ticket = try XCTUnwrap(focus(PasswordRestore.chrome, 200, settled: true))
        XCTAssertEqual(ticket.target(current: PasswordRestore.us, secure: false, idle: true, now: 200, generation: 2), rime)
        XCTAssertFalse(state.waiting)
    }

    func testOnePasswordAuthenticationReturnsThroughManager() throws {
        let manager = "com.1password.1password"
        var state = transition(app: manager, secure: false)
        XCTAssertNil(state.depart(to: "com.apple.LocalAuthentication.UIAgent", now: 1))
        XCTAssertNil(state.depart(to: manager, now: 1))
        let ticket = try XCTUnwrap(state.depart(to: codex, now: 1))
        XCTAssertEqual(ticket.target(current: PasswordRestore.us, secure: false, idle: true, now: 49, generation: 2), rime)
        XCTAssertNil(state.depart(to: codex, now: 1))
    }

    func testManagerWithoutAuthenticationLeavesManualUSAlone() {
        var state = transition(app: "com.1password.1password", secure: false)
        XCTAssertNil(state.depart(to: codex, now: 1))
    }

    func testDuplicateNotificationDuringAuthentication() {
        var state = transition()
        state.changed(to: PasswordRestore.us, app: PasswordRestore.chrome, secure: true, idle: true, now: 0.1, generation: 2)
        XCTAssertNil(state.depart(to: "com.1password.1password", now: 1))
        XCTAssertNotNil(state.depart(to: codex, now: 1))
    }

    func testUnrelatedLaterAuthenticationDoesNotClaimManualSwitch() {
        var state = transition(app: "com.1password.1password", secure: false)
        XCTAssertNil(state.depart(to: "com.apple.LocalAuthentication.UIAgent", now: 5))
        XCTAssertNil(state.depart(to: codex, now: 6))
    }

    func testSecureInputArrivesAfterUS() {
        var state = transition(secure: false)
        state.observe(app: PasswordRestore.chrome, secure: true, now: 0.15)
        XCTAssertNotNil(state.depart(to: codex, now: 12))
    }

    func testManagerCanConfirmAuthenticationWithoutSystemSheet() {
        var state = transition(secure: false)
        XCTAssertNil(state.depart(to: "com.1password.1password", secure: true, now: 0.08))
        XCTAssertNotNil(state.depart(to: codex, now: 0.8))
    }

    func testDelayedAuthenticationInOneManagerVisit() {
        for notified in [true, false] {
            var state = PasswordRestore(current: rime)
            let manager = "com.1password.1password"
            func focus(_ app: String, _ source: String, _ time: Double) -> PasswordRestore.Ticket? {
                state.focus(app: app, current: source, secure: false, idle: true, now: time, generation: 2)
            }
            XCTAssertNil(focus(manager, rime, 0))
            if notified {
                state.changed(to: PasswordRestore.us, app: manager, secure: false, idle: true, now: 0.29, generation: 2)
                state.observe(app: manager, secure: false, now: 2.39)
            }
            XCTAssertNil(focus("com.apple.LocalAuthentication.UIAgent", PasswordRestore.us, 6.87))
            XCTAssertNil(focus(manager, PasswordRestore.us, 9))
            let ticket = focus(codex, PasswordRestore.us, 14.28)
            XCTAssertEqual(ticket?.target(current: PasswordRestore.us, secure: false, idle: true, now: 15, generation: 2), rime)
            XCTAssertNil(focus(codex, PasswordRestore.us, 16))
        }
    }

    func testFocusFallbackRequiresContinuousManagerVisit() {
        for scenario in ["existing", "manual", "other", "expired", "dictation", "restored"] {
            var state = PasswordRestore(current: rime)
            let manager = "com.1password.1password"
            let us = PasswordRestore.us
            func focus(_ app: String, _ source: String, _ time: Double) -> PasswordRestore.Ticket? {
                state.focus(
                    app: app, current: source, secure: false, idle: true, now: time, generation: scenario == "dictation" && time > 0 ? 3 : 2
                )
            }
            XCTAssertNil(focus(manager, scenario == "existing" ? us : rime, 0))
            if scenario == "other" { XCTAssertNil(focus("other", us, 1)) }
            let delay = scenario == "expired" ? 130.0 : 6.87
            if scenario != "manual" { XCTAssertNil(focus("com.apple.LocalAuthentication.UIAgent", us, delay)) }
            XCTAssertNil(focus(codex, scenario == "restored" ? rime : us, delay + 1))
        }
    }
}
