import Darwin
import Foundation

public enum MoveError: Error, Equatable, CustomStringConvertible {
    case refused([Refusal]), driveMissing, driveFull, changedWhileCopying, copyDoesNotMatch, unreadable(String)
    case placeTaken(String), copyMissing, notStowed, copyFailed(String)

    public var description: String {
        switch self {
        case .refused(let reasons): reasons.map(\.words).joined(separator: " ")
        case .driveMissing: "The drive isn't connected."
        case .driveFull: "There isn't enough room on the drive."
        case .changedWhileCopying: "The folder changed while I was copying it, so I left it alone."
        case .copyDoesNotMatch: "The copy didn't match the original, so I left the original alone."
        case .unreadable(let path): "I couldn't read \(path)."
        case .placeTaken(let path): "There's already something at \(path)."
        case .copyMissing: "I can't find the copy on the drive."
        case .notStowed: "That folder isn't stowed."
        case .copyFailed(let why): "The copy stopped: \(why)"
        }
    }
}

/// Moves one folder at a time. The order never changes: copy, check, write it down, only then remove.
public struct Mover: Sendable {
    public let ledger: Ledger
    /// Points where a test can pull the plug.
    var pause: @Sendable (Point) throws -> Void = { _ in }
    enum Point: Sendable { case copied, checked, renamed, removed, restoredCopy }

    public init(ledger: Ledger = Ledger()) { self.ledger = ledger }

    static func shelf(in destination: String) -> String { destination + "/Stretchy Pants" }

    /// - Parameter refusals: asked twice, once before copying and once just before removing. The second time
    ///   is the one that counts: copying can take long enough for someone to open a file.
    public func stow(_ original: String, to destination: String, reason: String, now: Date = Date(),
                     refusals: @Sendable () -> [Refusal]) throws -> Trip {
        let first = refusals()
        guard first.isEmpty else { throw MoveError.refused(first) }
        // An unplugged drive leaves an ordinary folder name behind; writing there would fill the Mac instead.
        guard let from = Surroundings.device(of: original), let to = Surroundings.device(of: destination) else { throw MoveError.driveMissing }
        guard from != to else { throw MoveError.driveMissing }

        let before = try fingerprint(original, contents: false)
        guard let room = Surroundings.freeBytes(at: destination), room > before.bytes + before.bytes / 20 + 100_000_000 else { throw MoveError.driveFull }

        let id = String(UUID().uuidString.prefix(8)).lowercased()
        let name = URL(fileURLWithPath: original).lastPathComponent
        let holder = Self.shelf(in: destination) + "/\(name)-\(id)"
        var trip = Trip(id: id, original: original, copy: holder + "/" + name, bytes: before.bytes, fileCount: before.files,
                        fingerprint: "", state: .copying, started: now, updated: now, gained: nil, reason: reason)
        try ledger.write(trip)
        do {
            try FileManager.default.createDirectory(atPath: holder, withIntermediateDirectories: true)
            do { try FileManager.default.copyItem(atPath: original, toPath: trip.copy) }
            catch { throw MoveError.copyFailed(error.localizedDescription) }
            try pause(.copied)

            let copied = try fingerprint(trip.copy, contents: true)
            let source = try fingerprint(original, contents: true)
            guard try fingerprint(original, contents: false).digest == before.digest else { throw MoveError.changedWhileCopying }
            guard copied.digest == source.digest else { throw MoveError.copyDoesNotMatch }
            trip.fingerprint = copied.digest
            trip.state = .checked
            trip.updated = Date()
            try Ledger.writeReceipt(trip, to: URL(fileURLWithPath: holder + "/stretchy-receipt.json"))
            Disk.flush(holder + "/stretchy-receipt.json")
            Disk.flush(holder)
            try ledger.write(trip)
            try pause(.checked)

            let second = refusals()
            guard second.isEmpty else { throw MoveError.refused(second) }
        } catch {
            // Nothing has been removed yet. Tidy up our own partial copy and leave the original alone.
            try? FileManager.default.removeItem(atPath: holder)
            trip.state = .abandoned
            trip.updated = Date()
            try? ledger.write(trip)
            throw error
        }
        return try finishRemoving(trip)
    }

    private func finishRemoving(_ start: Trip) throws -> Trip {
        var trip = start
        let freeBefore = Surroundings.freeBytes(at: (trip.original as NSString).deletingLastPathComponent)
        // Renamed first: whatever happens next, a half-deleted folder never sits under its old name.
        guard rename(trip.original, trip.removalPath) == 0 else { throw MoveError.unreadable(trip.original) }
        try pause(.renamed)
        // Last look, now that nobody can reach it by name. Anything written since the check brings it back.
        guard let last = try? fingerprint(trip.removalPath, contents: true), last.digest == trip.fingerprint,
              FileManager.default.fileExists(atPath: trip.copy) else {
            rename(trip.removalPath, trip.original)
            trip.state = .abandoned
            try ledger.write(trip)
            throw MoveError.changedWhileCopying
        }
        trip.state = .removing
        trip.updated = Date()
        try ledger.write(trip)
        try FileManager.default.removeItem(atPath: trip.removalPath)
        try pause(.removed)
        trip.state = .stowed
        trip.updated = Date()
        if let freeBefore, let after = Surroundings.freeBytes(at: (trip.original as NSString).deletingLastPathComponent) {
            // Something else can fill the disk during the removal. Then there's no honest figure to give.
            trip.gained = after > freeBefore ? after - freeBefore : nil
        }
        try ledger.write(trip)
        return trip
    }

    /// Brings a folder back. The copy stays on the drive until the person clears it out.
    public func restore(_ start: Trip) throws -> Trip {
        var trip = start
        guard trip.state == .stowed else { throw MoveError.notStowed }
        guard FileManager.default.fileExists(atPath: trip.copy) else { throw MoveError.copyMissing }
        var info = stat()
        guard lstat(trip.original, &info) != 0 else { throw MoveError.placeTaken(trip.original) }
        let parent = (trip.original as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        guard let room = Surroundings.freeBytes(at: parent), room > trip.bytes + trip.bytes / 20 else { throw MoveError.driveFull }

        try? FileManager.default.removeItem(atPath: trip.restorePath)       // ours, from an interrupted restore
        do {
            do { try FileManager.default.copyItem(atPath: trip.copy, toPath: trip.restorePath) }
            catch { throw MoveError.copyFailed(error.localizedDescription) }
            try pause(.restoredCopy)
            guard try fingerprint(trip.restorePath, contents: true).digest == trip.fingerprint else { throw MoveError.copyDoesNotMatch }
            // RENAME_EXCL: if something appeared there meanwhile, keep it and fail.
            guard renamex_np(trip.restorePath, trip.original, UInt32(RENAME_EXCL)) == 0 else { throw MoveError.placeTaken(trip.original) }
        } catch {
            try? FileManager.default.removeItem(atPath: trip.restorePath)
            throw error
        }
        trip.state = .restored
        trip.updated = Date()
        try ledger.write(trip)
        return trip
    }

    /// Run at every launch. Sorts out trips a crash or a pulled cable cut short.
    public func recover() throws -> [Trip] {
        var fixed: [Trip] = []
        for var trip in try ledger.read().trips {
            let files = FileManager.default
            switch trip.state {
            case .copying, .checked:
                // Nothing was deleted in these states. If the folder was already renamed, give it its name back.
                if files.fileExists(atPath: trip.removalPath) {
                    guard renamex_np(trip.removalPath, trip.original, UInt32(RENAME_EXCL)) == 0 else { continue }
                }
                guard files.fileExists(atPath: trip.original) else { continue }
                let holder = (trip.copy as NSString).deletingLastPathComponent
                if holder.hasSuffix("-" + trip.id) { try? files.removeItem(atPath: holder) }
                trip.state = .abandoned
            case .removing:
                // The copy matched, and deleting had begun. Finish only if the copy is here and still matches.
                guard let copy = try? fingerprint(trip.copy, contents: true), copy.digest == trip.fingerprint else { continue }
                if files.fileExists(atPath: trip.removalPath) { try files.removeItem(atPath: trip.removalPath) }
                trip.state = .stowed
            case .stowed, .restored, .abandoned: continue
            }
            trip.updated = Date()
            try ledger.write(trip)
            fixed.append(trip)
        }
        return fixed
    }

    private func fingerprint(_ path: String, contents: Bool) throws -> (digest: String, files: Int, bytes: Int64) {
        do { return try Fingerprint.of(path, contents: contents) }
        catch let error as Fingerprint.Unreadable { throw MoveError.unreadable(error.path) }
    }
}
