import Darwin
import Foundation

public struct ConfigFile {
    public let url: URL

    public init(_ url: URL) { self.url = url }

    public func read() throws -> Data? {
        do { return try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func replace(_ data: Data, matching original: Data?) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard try read() == original else { throw CocoaError(.fileWriteFileExists) }
        try data.write(to: url, options: .atomic)
    }
}
