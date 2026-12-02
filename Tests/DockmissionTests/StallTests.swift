import Foundation
import Testing
@testable import Dockmission

@Test func aBlockedQueueIsNoticedAndSoIsItsReturn() {
    let queue = DispatchQueue(label: "blocked")
    let noticed = DispatchSemaphore(value: 0), back = DispatchSemaphore(value: 0)
    let free = DispatchSemaphore(value: 0)
    queue.async { free.wait() }
    watchStalls(on: queue, limit: 0.2, stalled: { noticed.signal() }, recovered: { _ in back.signal() })
    #expect(noticed.wait(timeout: .now() + 3) == .success)
    #expect(back.wait(timeout: .now() + 0.1) == .timedOut)
    free.signal()
    #expect(back.wait(timeout: .now() + 3) == .success)
}
