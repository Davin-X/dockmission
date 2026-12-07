import Foundation

/// Opened from the menu. Fixed, so nothing in GitHub's answer decides where the user is sent.
let releasesPage = URL(string: "https://github.com/Davin-X/dockmission/releases/latest")!

/// The version of a release newer than this app, once a check has found one.
@MainActor private(set) var newerVersion: String?

/// The version a release tag names, with or without a leading "v", if it is newer than `current`.
/// Anything but numbers and dots is nil.
func newer(tag: String, than current: String) -> String? {
    func numbers(_ text: Substring) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { $0.allSatisfy { "0123456789".contains($0) } ? Int($0) : nil }
        return numbers.count == parts.count ? numbers : nil
    }
    let name = tag.hasPrefix("v") ? tag.dropFirst() : tag[...]
    guard var new = numbers(name), var old = numbers(current[...]) else { return nil }
    // 0.1 and 0.1.0 are the same version
    let length = max(new.count, old.count)
    new += Array(repeating: 0, count: length - new.count)
    old += Array(repeating: 0, count: length - old.count)
    return old.lexicographicallyPrecedes(new) ? String(name) : nil
}

/// Hands back the redirect itself instead of following it.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// The tag a `.../releases/latest` redirect points at, nil for any other address.
func tag(redirectedTo location: String?) -> String? {
    guard let location, let range = location.range(of: "/releases/tag/") else { return nil }
    return String(location[range.upperBound...])
}

/// Launching again and again must not ask again; the daily timer fires just under 24 h after the launch check.
func due(last: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(last) >= 23 * 60 * 60 }

/// Asks GitHub for the latest release, if the switch is on or the user `asked`. False when there is no answer.
/// Reads the website's redirect, not the API: the API allows 60 calls an hour per address, the website has no such limit.
@discardableResult @MainActor func checkForUpdates(asked: Bool = false) async -> Bool {
    // no version outside the app bundle, so tests and `swift run` never go to the network
    guard asked || Prefs.updates, let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return false }
    let defaults = UserDefaults.standard
    if !asked, !due(last: defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast) {
        newerVersion = newer(tag: defaults.string(forKey: "lastUpdateTag") ?? "", than: current) // a relaunch keeps the notice
        return true
    }
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    do {
        let (_, response) = try await session.data(for: URLRequest(url: releasesPage, timeoutInterval: 15))
        let http = response as? HTTPURLResponse
        guard let latest = tag(redirectedTo: http?.value(forHTTPHeaderField: "Location")) else {
            log("update check: failed, status \(http?.statusCode ?? 0)")
            return false
        }
        defaults.set(Date(), forKey: "lastUpdateCheck")
        defaults.set(latest, forKey: "lastUpdateTag")
        newerVersion = newer(tag: latest, than: current)
        log("update check: \(newerVersion.map { "\($0) available" } ?? "nothing newer")")
        return true
    } catch {
        log("update check: failed, code \((error as NSError).code)")
        return false
    }
}
