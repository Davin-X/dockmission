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

/// Asks GitHub for the latest release, if the switch is on or the user `asked`. False when there is no answer.
@discardableResult @MainActor func checkForUpdates(asked: Bool = false) async -> Bool {
    // no version outside the app bundle, so tests and `swift run` never go to the network
    guard asked || Prefs.updates, let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return false }
    struct Release: Decodable { let tag_name: String }
    let url = URL(string: "https://api.github.com/repos/Davin-X/dockmission/releases/latest")!
    let session = URLSession(configuration: .ephemeral)
    defer { session.finishTasksAndInvalidate() }
    do {
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 15))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            log("update check: failed, status \(status)")
            return false
        }
        newerVersion = newer(tag: try JSONDecoder().decode(Release.self, from: data).tag_name, than: current)
        log("update check: \(newerVersion.map { "\($0) available" } ?? "nothing newer")")
        return true
    } catch {
        log("update check: failed, code \((error as NSError).code)")
        return false
    }
}
