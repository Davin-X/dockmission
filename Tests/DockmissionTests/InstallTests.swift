import Foundation
import Testing
@testable import Dockmission

private func hdiutil(_ arguments: String...) throws {
    let process = try Process.run(URL(filePath: "/usr/bin/hdiutil"), arguments: arguments + ["-quiet"])
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
}

@Test func onlyACopyOnTheDiskImageAsksToBeMoved() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let (app, image, mount) = (folder.appending(path: "in/Test.app"), folder.appending(path: "t.dmg"), folder.appending(path: "mount"))
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try hdiutil("create", "-srcfolder", folder.appending(path: "in").path, "-format", "UDZO", image.path)
    try hdiutil("attach", "-nobrowse", "-mountpoint", mount.path, image.path)
    defer { try? hdiutil("detach", "-force", mount.path) }
    #expect(onReadOnlyVolume(mount.appending(path: "Test.app")))
    #expect(!onReadOnlyVolume(app))
    #expect(!onReadOnlyVolume(folder.appending(path: "missing")))
}
