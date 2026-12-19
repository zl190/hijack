public struct PasswordRestore {
    public static let chrome = "com.google.Chrome"
    public static let us = "com.apple.keylayout.US"
    private static let managers = ["com.1password.1password", "com.agilebits.onepassword7"]
    private static let authentication = ["com.apple.LocalAuthentication.UIAgent", "com.apple.SecurityAgent"]
    private var last: String?
    private var pending: Ticket?
    public var waiting: Bool { pending != nil }

    public init(current: String?) { last = current }

    @discardableResult
    public mutating func changed(to id: String?, app: String?, secure: Bool, idle: Bool, now: Double, generation: Int) -> Bool {
        guard id != last else { return false }
        defer { last = id }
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

    public mutating func depart(to app: String?, secure: Bool = false, now: Double) -> Ticket? {
        guard let app, app != "com.apple.loginwindow" else { pending = nil; return nil }
        observe(app: app, secure: secure, now: now)
        guard !Self.authentication.contains(app), !Self.managers.contains(app) else { return nil }
        defer { pending = nil }
        guard let ticket = pending, ticket.verified, now - ticket.start <= 120 else { return nil }
        return ticket
    }

    public struct Ticket {
        fileprivate let source: String
        fileprivate let start: Double
        fileprivate let generation: Int
        fileprivate var verified: Bool

        public func target(current: String?, secure: Bool, idle: Bool, now: Double, generation: Int) -> String? {
            guard current == PasswordRestore.us, !secure, idle, generation == self.generation,
                (0...120).contains(now - start)
            else { return nil }
            return source
        }
    }
}
