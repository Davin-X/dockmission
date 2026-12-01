import AppKit
import Testing
@testable import WindowGrid

@Test func countsOnlyOrdinaryWindows() {
    func record(pid: pid_t, layer: Int = 0, alpha: Double = 1, size: Double = 800) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
         kCGWindowBounds as String: ["Width": size, "Height": size]]
    }
    let counts = windowRecords([
        record(pid: 1), record(pid: 1), record(pid: 2),
        record(pid: 1, layer: 25), record(pid: 1, alpha: 0), record(pid: 1, size: 20), [:],
    ])
    #expect(counts == [1: 2, 2: 1])
}

@Test func remembersMissingWindowsInTheirFirstOrder() {
    // 1 is on another desktop, 2 is still listed, 3 was closed, 4 is new
    let result = remember(["1", "2", "3"], ["4", "2 renamed"], same: { $0.first == $1.first }) { $0 == "3" ? nil : $0 }
    #expect(result == ["1", "2 renamed", "4"])
}
