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
        let ticket = try XCTUnwrap(state.depart(to: codex))
        XCTAssertNil(state.depart(to: codex))
        XCTAssertEqual(ticket.target(current: PasswordRestore.us, secure: false, idle: true, now: 24, generation: 2), rime)
    }

    func testIgnoreUnrelatedSwitches() {
        for var state in [
            transition(nil), transition(PasswordRestore.us), transition("other"), transition(app: codex),
            transition(secure: false), transition(idle: false),
        ] {
            XCTAssertNil(state.depart(to: codex))
        }
    }

    func testManualChangeCancels() {
        var state = transition()
        state.changed(to: "other", app: PasswordRestore.chrome, secure: false, idle: true, now: 4, generation: 2)
        state.changed(to: PasswordRestore.us, app: PasswordRestore.chrome, secure: false, idle: true, now: 5, generation: 2)
        XCTAssertNil(state.depart(to: codex))
    }

    func testAuthenticationCancels() {
        for app in ["com.apple.loginwindow", "com.apple.LocalAuthentication.UIAgent", "com.1password.1password", nil] {
            var state = transition()
            XCTAssertNil(state.depart(to: app))
            XCTAssertNil(state.depart(to: codex))
        }
    }

    func testRecheckBeforeRestoring() throws {
        var state = transition()
        let ticket = try XCTUnwrap(state.depart(to: codex))
        let us = PasswordRestore.us
        XCTAssertNil(ticket.target(current: rime, secure: false, idle: true, now: 24, generation: 2))
        XCTAssertNil(ticket.target(current: us, secure: true, idle: true, now: 24, generation: 2))
        XCTAssertNil(ticket.target(current: us, secure: false, idle: false, now: 24, generation: 2))
        XCTAssertNil(ticket.target(current: us, secure: false, idle: true, now: 24, generation: 3))
        XCTAssertNil(ticket.target(current: us, secure: false, idle: true, now: 121, generation: 2))
    }
}
