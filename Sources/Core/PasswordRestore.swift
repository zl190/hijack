public struct PasswordRestore {
    public static let chrome = "com.google.Chrome"
    public static let us = "com.apple.keylayout.US"
    private static let managers = ["com.1password.1password", "com.agilebits.onepassword7"]
    private static let authentication = ["com.apple.LocalAuthentication.UIAgent", "com.apple.SecurityAgent"]
    private var last: String?
    private var pending: Ticket?
    private var managerEntry: Ticket?
    public var trackingManager: Bool { managerEntry != nil }
    public static func isAuthentication(_ app: String?) -> Bool { authentication.contains(app ?? "") }
    public static func isManager(_ app: String?) -> Bool { managers.contains(app ?? "") }

    public mutating func focus(app: String?, current: String?, secure: Bool, idle: Bool, now: Double, generation: Int, settled: Bool = true)
        -> Ticket?
    {
        defer { last = current }
        guard idle, let app, let current else {
            pending = nil
            managerEntry = nil
            return nil
        }
        if current != Self.us || pending?.generation != generation { pending = nil }
        if Self.isManager(app) {
            if current.hasPrefix("im.rime.inputmethod.Squirrel.") {
                managerEntry = Ticket(source: current, start: now, generation: generation, verified: false)
            } else if current != Self.us {
                managerEntry = nil
            }
        } else {
            // The secure sheet can appear seconds after the manager selected U.S. without a TIS event.
            if Self.authentication.contains(app), current == Self.us, let entry = managerEntry,
                generation == entry.generation, (0...120).contains(now - entry.start)
            {
                pending = entry
                pending?.verified = true
            }
            managerEntry = nil
        }
        return depart(to: app, secure: secure, now: now, settled: settled)
    }

    public var verifiedTicket: Ticket? { pending?.verified == true ? pending : nil }
    public var waiting: Bool { pending != nil }

    public init(current: String?) { last = current }

    @discardableResult
    public mutating func changed(to id: String?, app: String?, secure: Bool, idle: Bool, now: Double, generation: Int) -> Bool {
        guard id != last else { return false }
        defer { last = id }
        if !idle || id != Self.us || !Self.isManager(app) && !Self.authentication.contains(app ?? "") {
            managerEntry = nil
        }
        pending = nil
        guard idle, let app, id == Self.us, let last, last.hasPrefix("im.rime.inputmethod.Squirrel."),
            app == Self.chrome || Self.managers.contains(app) || Self.authentication.contains(app)
        else { return true }
        pending = Ticket(
            source: last, start: now, generation: generation,
            verified: secure || Self.authentication.contains(app))
        return true
    }

    public mutating func observe(app: String?, secure: Bool, now: Double) {
        guard let ticket = pending, !ticket.verified else { return }
        guard now - ticket.start <= 2, let app else { pending = nil; return }
        if Self.authentication.contains(app) || (secure && (Self.managers.contains(app) || app == Self.chrome)) {
            pending?.verified = true
        }
    }

    public mutating func depart(to app: String?, secure: Bool = false, now: Double, settled: Bool = true) -> Ticket? {
        guard let app, app != "com.apple.loginwindow" else { pending = nil; return nil }
        observe(app: app, secure: secure, now: now)
        guard !Self.authentication.contains(app), !Self.managers.contains(app) else { return nil }
        if pending?.verified == true && (secure || !settled) { return nil }
        defer { pending = nil }
        return verifiedTicket
    }

    public struct Ticket {
        fileprivate let source: String
        fileprivate let start: Double
        fileprivate let generation: Int
        fileprivate var verified: Bool

        func rememberedSource(current: String?, now: Double, generation: Int) -> String? {
            guard verified, current == PasswordRestore.us, generation == self.generation, now >= start else {
                return nil
            }
            return source
        }

        public func target(current: String?, secure: Bool, idle: Bool, now: Double, generation: Int) -> String? {
            guard !secure, idle else { return nil }
            return rememberedSource(current: current, now: now, generation: generation)
        }
    }
}
