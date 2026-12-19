import Foundation
@testable import StretchyCore

/// A throwaway place for one test. The "drive" is a real disk image, because the mover refuses to copy
/// within one disk and pulling the plug has to be real.
final class Playground: @unchecked Sendable {
    let root: String, watched: String, ledger: Ledger
    private(set) var drive = ""
    private let image: String

    init(driveMegabytes: Int = 300, mount: Bool = true) throws {
        root = SafetyRules.real(NSTemporaryDirectory()) + "/stretchy-test-" + UUID().uuidString.prefix(8)
        watched = root + "/home/code"
        ledger = Ledger(folder: URL(fileURLWithPath: root + "/ledger"))
        image = root + "/drive.sparseimage"
        try FileManager.default.createDirectory(atPath: watched, withIntermediateDirectories: true)
        if mount {
            let mountPoint = root + "/drive"
            guard Tool.run("/usr/bin/hdiutil", ["create", "-size", "\(driveMegabytes)m", "-fs", "APFS", "-volname", "StretchyTest", "-type", "SPARSE", image])?.status == 0,
                  Tool.run("/usr/bin/hdiutil", ["attach", image, "-nobrowse", "-mountpoint", mountPoint])?.status == 0
            else { throw CocoaError(.fileWriteUnknown) }
            drive = mountPoint
        }
    }

    func unplug() { _ = Tool.run("/usr/bin/hdiutil", ["detach", drive, "-force"]) }

    deinit {
        if !drive.isEmpty { unplug() }
        try? FileManager.default.removeItem(atPath: root)
    }

    @discardableResult
    func folder(_ name: String, files: [String: String] = ["main.swift": "print(1)"], daysOld: Double = 90) throws -> String {
        let path = watched + "/" + name
        let date = Date(timeIntervalSinceNow: -daysOld * 86_400)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        for (file, text) in files {
            let full = path + "/" + file
            try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: URL(fileURLWithPath: full))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: full)
        }
        return path
    }

    func settings(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
        var settings = Settings()
        settings.watchedRoots = [watched]
        settings.destination = drive.isEmpty ? nil : drive
        settings.allowSecretsOnOpenDrive = false
        change(&settings)
        return settings
    }

    func rules(_ change: (inout Settings) -> Void = { _ in }, sync: [String]? = [], encrypted: Bool = true) -> SafetyRules {
        SafetyRules(settings: settings(change), home: root + "/home", discoveredSyncRoots: sync, destinationIsEncrypted: encrypted)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    @discardableResult
    func git(_ arguments: [String], in path: String) -> Bool {
        guard let git = GitReader.git else { return false }
        return Tool.run(git, ["-C", path, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main"] + arguments)?.status == 0
    }
}
