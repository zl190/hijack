/// A single Chrome secure-input transition. Never persist it across launches.
public struct PasswordRestore {
    public static let chrome = "com.google.Chrome"
    public static let us = "com.apple.keylayout.US"
    private var last: String?
    private var pending: (source: String, start: Double, generation: Int)?

    public init(current: String?) { last = current }

    public mutating func changed(to id: String?, app: String?, secure: Bool, idle: Bool, now: Double, generation: Int) {
        defer { last = id }
        pending = nil
        guard idle, secure, app == Self.chrome, id == Self.us, let last,
            last.hasPrefix("im.rime.inputmethod.Squirrel.")
        else { return }
        pending = (last, now, generation)
    }

    /// Consume on the first departure, even if the destination cannot accept input.
    public mutating func depart(to app: String?) -> Ticket? {
        guard let pending else { return nil }
        self.pending = nil
        guard let app, app != Self.chrome, app != "com.apple.loginwindow",
            !app.hasPrefix("com.apple.LocalAuthentication"), !app.hasPrefix("com.1password"),
            !app.hasPrefix("com.agilebits"), app != "com.apple.SecurityAgent"
        else { return nil }
        return Ticket(source: pending.source, start: pending.start, generation: pending.generation)
    }

    public struct Ticket {
        fileprivate let source: String
        fileprivate let start: Double
        fileprivate let generation: Int

        public func target(current: String?, secure: Bool, idle: Bool, now: Double, generation: Int) -> String? {
            guard current == PasswordRestore.us, !secure, idle, generation == self.generation,
                (0...120).contains(now - start)
            else { return nil }
            return source
        }
    }
}
