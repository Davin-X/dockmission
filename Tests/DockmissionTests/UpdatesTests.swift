import Foundation
import Testing
@testable import Dockmission

@Test func onlyAPlainlyNumberedNewerReleaseIsAnUpdate() {
    #expect(newer(tag: "v0.2.0", than: "0.1.0") == "0.2.0")
    #expect(newer(tag: "0.10.0", than: "0.9.0") == "0.10.0")
    #expect(newer(tag: "1.0", than: "0.9.9") == "1.0")
    for tag in ["0.1.0", "v0.1", "0.1.0.0", "0.0.9", "", "v", "0.2.0-beta", "1..2", "+2.0", "latest"] {
        #expect(newer(tag: tag, than: "0.1.0") == nil, "\(tag)")
    }
}

@Test func tagFromRedirect() {
    #expect(tag(redirectedTo: "https://github.com/Davin-X/dockmission/releases/tag/v0.2.0") == "v0.2.0")
    #expect(tag(redirectedTo: "https://github.com/Davin-X/dockmission/releases") == nil)
    #expect(tag(redirectedTo: nil) == nil)
}

@Test func launchChecksWaitAlmostADay() {
    let now = Date()
    #expect(!due(last: now.addingTimeInterval(-22 * 3600), now: now))
    #expect(due(last: now.addingTimeInterval(-24 * 3600), now: now))
    #expect(due(last: .distantPast, now: now))
    #expect(newer(tag: "", than: "0.2.0") == nil) // no saved tag, no notice
}
