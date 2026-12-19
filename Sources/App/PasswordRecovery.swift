import AppKit
import HijackCore

/// Main queue only. No polling, AX calls, or key monitoring.
final class PasswordRecovery {
    private var state = PasswordRestore(current: currentID())
    private var revision = 0
    private var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

    func reset() {
        revision += 1
        state = PasswordRestore(current: currentID())
    }

    func changed(_ engine: Engine) {
        revision += 1
        state.changed(
            to: currentID(), app: front?.bundleIdentifier, secure: engine.tap.secureInputOn,
            idle: engine.machine.state == .idle && !engine.paused, now: ProcessInfo.processInfo.systemUptime, generation: engine.generation)
    }

    func activated(_ app: NSRunningApplication?, engine: Engine) {
        revision += 1
        guard let ticket = state.depart(to: app?.bundleIdentifier), let app else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, revision] in
            guard let self, self.revision == revision, self.front == app, !app.isTerminated,
                let target = ticket.target(
                    current: currentID(), secure: engine.tap.secureInputOn,
                    idle: engine.machine.state == .idle && !engine.paused, now: ProcessInfo.processInfo.systemUptime,
                    generation: engine.generation)
            else { return }
            let ok = selectSource(target)
            log("Chrome password input restore \(target) ok=\(ok)")
        }
    }
}
