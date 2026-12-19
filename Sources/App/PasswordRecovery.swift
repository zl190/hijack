import AppKit
import HijackCore

final class PasswordRecovery {
    private var state = PasswordRestore(current: currentID())
    private var revision = 0
    private var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func reset() {
        revision += 1
        state = PasswordRestore(current: currentID())
    }

    func changed(_ engine: Engine) {
        let prior = state.waiting
        let secure = engine.tap.secureInputOn
        guard
            state.changed(
                to: currentID(), app: front?.bundleIdentifier, secure: secure,
                idle: engine.machine.state == .idle && !engine.paused, now: now, generation: engine.generation)
        else { return }
        revision += 1
        guard state.waiting else {
            if prior { log("input recovery cancelled: source changed") }
            return
        }
        log("input recovery candidate: secure=\(secure)")
        // A password manager can select U.S. before the system authentication sheet appears.
        if !secure {
            for delay in [0.15, 0.5, 1.0, 2.1] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, revision] in
                    guard let self, self.revision == revision, self.state.waiting else { return }
                    self.state.observe(app: self.front?.bundleIdentifier, secure: engine.tap.secureInputOn, now: self.now)
                    engine.reviewTemporaryUS(self.state.verifiedTicket, now: self.now)
                    if !self.state.waiting {
                        log(
                            self.state.trackingManager
                                ? "input recovery: waiting for system authentication" : "input recovery skipped: no authentication signal")
                    }
                }
            }
        }
    }

    func activated(_ app: NSRunningApplication?, engine: Engine) {
        let id = currentID()
        let wasTracking = state.waiting || state.trackingManager
        let ticket = state.focus(
            app: app?.bundleIdentifier, current: id, secure: engine.tap.secureInputOn,
            idle: engine.machine.state == .idle && !engine.paused, now: now, generation: engine.generation)
        engine.reviewTemporaryUS(ticket ?? state.verifiedTicket, now: now)
        if PasswordRestore.isManager(app?.bundleIdentifier) || wasTracking {
            let source = id == PasswordRestore.us ? "US" : id?.hasPrefix("im.rime.inputmethod.Squirrel.") == true ? "Rime" : "other"
            let phase = ticket != nil ? "settling" : state.waiting ? "candidate" : state.trackingManager ? "manager" : "cleared"
            log("input recovery focus: source=\(source), phase=\(phase)")
        }
        guard let ticket, let app else {
            if !state.waiting { revision += 1 }
            return
        }
        revision += 1
        settle(ticket, app, engine, revision, remaining: 4)
    }

    private func settle(_ ticket: PasswordRestore.Ticket, _ app: NSRunningApplication, _ engine: Engine, _ token: Int, remaining: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            guard self.revision == token, self.front == app, !app.isTerminated else {
                log("input recovery cancelled: focus or source changed")
                return
            }
            let secure = engine.tap.secureInputOn
            if secure && remaining > 0 {
                self.settle(ticket, app, engine, token, remaining: remaining - 1)
                return
            }
            guard
                let target = ticket.target(
                    current: currentID(), secure: secure,
                    idle: engine.machine.state == .idle && !engine.paused, now: self.now, generation: engine.generation)
            else {
                log("input recovery skipped: secure=\(secure), busy or superseded")
                return
            }
            let ok = selectSource(target)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                log("input recovery: selection accepted=\(ok), Rime active=\(currentID() == target)")
            }
        }
    }
}
