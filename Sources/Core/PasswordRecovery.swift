import Foundation

public final class PasswordRecovery {
    private let engine: Engine
    private let uptime: () -> Double
    private var state: PasswordRestore
    private var revision = 0
    private var phase: String?
    private var idle: Bool { engine.machine.state == .idle && !engine.paused }
    private var front: String? { engine.probes.frontBundleID }

    public init(engine: Engine, uptime: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.engine = engine
        self.uptime = uptime
        state = PasswordRestore(current: engine.sources.current())
    }

    private func report(_ value: String) {
        guard value != phase else { return }
        phase = value
        engine.log("input recovery \(value)")
    }

    public func reset() {
        revision += 1
        if state.waiting || state.trackingManager { report("cancelled reason=session-reset") }
        state = PasswordRestore(current: engine.sources.current())
        phase = nil
    }

    public func changed() {
        let prior = state.waiting
        let secure = engine.tap.secureInputOn
        guard
            state.changed(
                to: engine.sources.current(), app: front, secure: secure, idle: idle, now: uptime(), generation: engine.generation)
        else { return }
        revision += 1
        phase = nil
        guard state.waiting else {
            if prior { report("cancelled reason=source-changed") }
            return
        }
        report("candidate source=US secure=\(secure)")
        if state.verifiedTicket != nil {
            check(front, settled: false)
            return
        }
        for delay in [0.15, 0.5, 1.0, 2.1] {
            engine.clock.after(delay) { [weak self, revision] in
                guard let self, self.revision == revision, self.state.waiting else { return }
                self.state.observe(app: self.front, secure: self.engine.tap.secureInputOn, now: self.uptime())
                if self.state.verifiedTicket != nil {
                    self.check(self.front, settled: false)
                } else if !self.state.waiting {
                    self.report(self.state.trackingManager ? "waiting reason=manager" : "cancelled reason=unverified")
                }
            }
        }
    }

    public func activated(_ app: String?) {
        check(app, settled: false)
    }

    private func check(_ app: String?, settled: Bool) {
        let id = engine.sources.current()
        let secure = engine.tap.secureInputOn
        let wasWaiting = state.waiting || state.trackingManager
        let now = uptime()
        let ticket = state.focus(
            app: app, current: id, secure: secure, idle: idle, now: now, generation: engine.generation, settled: settled)
        engine.reviewTemporaryUS(ticket ?? state.verifiedTicket, now: now)
        if state.waiting && state.verifiedTicket == nil { return }
        revision += 1
        if let target = ticket?.target(current: id, secure: secure, idle: idle, now: now, generation: engine.generation) {
            let accepted = engine.sources.select(target)
            engine.clock.after(0.15) { [engine] in
                let actual = engine.sources.current() ?? "unknown"
                engine.log("input recovery target=\(target) accepted=\(accepted) actual=\(actual)")
            }
            return
        }
        guard state.verifiedTicket != nil else {
            if state.trackingManager {
                report("waiting reason=manager")
            } else if wasWaiting {
                let reason = id != PasswordRestore.us ? "source-changed" : !idle ? "busy" : app == nil ? "unknown-focus" : "invalidated"
                report("cancelled reason=\(reason)")
            }
            return
        }
        if PasswordRestore.isManager(app) || PasswordRestore.isAuthentication(app) {
            report("confirmed waiting reason=authentication")
            return
        }
        report(secure ? "confirmed waiting reason=secure" : "confirmed settling source=US")
        engine.clock.after(0.6) { [weak self, revision] in
            guard let self, self.revision == revision else { return }
            let currentApp = self.front
            self.check(currentApp, settled: !secure && currentApp == app)
        }
    }
}
