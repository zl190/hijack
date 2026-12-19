import Foundation
import XCTest
@testable import HijackCore

final class ConfigFileTests: XCTestCase {
    private func file() -> ConfigFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return ConfigFile(folder.appendingPathComponent("config.json"))
    }

    func testStaleEditDoesNotOverwriteConcurrentSaveOrRecreateDeletedInput() throws {
        let config = file()
        XCTAssertNil(try config.read())
        let first = Data("{}".utf8)
        let winner = Data(#"{"triggerMode":"hold"}"#.utf8)
        try config.replace(first, matching: nil)
        try config.replace(winner, matching: first)
        XCTAssertThrowsError(try config.replace(first, matching: first))
        XCTAssertThrowsError(try config.replace(first, matching: nil))
        XCTAssertEqual(try config.read(), winner)
        try FileManager.default.removeItem(at: config.url)
        XCTAssertThrowsError(try config.replace(first, matching: winner))
        XCTAssertNil(try config.read())
    }

    func testWriteFailureIsReportedAndExistingDataRemainsIntact() throws {
        let config = file()
        let data = Data("{}".utf8)
        try config.replace(data, matching: nil)
        let blocked = ConfigFile(config.url.appendingPathComponent("nested.json"))
        XCTAssertThrowsError(try blocked.replace(data, matching: nil))
        XCTAssertEqual(try config.read(), data)
    }
}
