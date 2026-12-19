import XCTest

@testable import HijackCore

final class RestoreLogTests: XCTestCase {
    func testRestoreLogsTheObservedOutcomeIncludingInterveningChanges() {
        let us = "com.apple.keylayout.US"
        for (observed, outcome) in [(us, "selected"), (Rig.voice, "failed"), (Rig.english, "changed")] {
            let r = Rig(follow: true, current: us)
            r.press()
            r.sources.currentID = Rig.voice
            r.probes.window = .visible(1)
            r.clock.advance(1)
            r.release()
            r.clock.advance(0.5)
            r.sources.onSelect = { [weak r] _ in r?.sources.currentID = observed }
            r.probes.window = .none("closed")
            r.clock.advance(1)
            XCTAssertTrue(
                r.sink.lines.contains("restore from=\(Rig.voice) target=\(us) actual=\(observed) result=\(outcome)"), "\(r.sink.lines)")
        }
    }
}
