import Foundation

/// Tells when `queue` (the main one in the app) stops answering for `limit` seconds, and how long it stayed that way.
func watchStalls(on queue: DispatchQueue = .main, limit: Double = 1,
                 stalled: @escaping () -> Void, recovered: @escaping (Double) -> Void) {
    Thread.detachNewThread {
        while true {
            let answer = DispatchSemaphore(value: 0)
            let asked = Date()
            queue.async { answer.signal() }
            if answer.wait(timeout: .now() + limit) == .timedOut {
                stalled()
                answer.wait()
                recovered(Date().timeIntervalSince(asked))
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}

/// Saves what every thread is doing, to find the cause of a freeze. Code locations only, no window titles.
/// Only the latest freeze is kept.
func saveSample() {
    let sample = Process()
    sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Dockmission-stall.txt")
    sample.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "2", "-file", file.path]
    sample.standardOutput = FileHandle.nullDevice
    sample.standardError = FileHandle.nullDevice
    do { try sample.run() } catch { log("stall: could not sample") }
}
