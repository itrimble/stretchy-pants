import Foundation

/// One folder's trip to the drive and back. Every step is written down before the next one starts, so a
/// crash, a pulled cable or a flat battery always leaves enough to work out what to do.
public struct Trip: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable {
        case copying        // the original is untouched; the copy may be partial
        case checked        // the copy matches; the original is still whole
        case removing       // the copy matches; the original is being deleted
        case stowed         // only the copy remains
        case restored       // back on the Mac; the copy is still on the drive
        case abandoned      // gave up before removing anything
    }
    public var id: String
    public var original: String
    public var copy: String
    public var bytes: Int64
    public var fileCount: Int
    /// Covers every name, size, date, permission, extended attribute and byte in the folder.
    public var fingerprint: String
    public var state: State
    public var started: Date
    public var updated: Date
    /// Free space gained on the Mac, measured before and after. Never an estimate.
    public var gained: Int64?
    public var reason: String

    /// The original is renamed to this before it is deleted, so a half-deleted folder never has its old name.
    var removalPath: String {
        let url = URL(fileURLWithPath: original)
        return url.deletingLastPathComponent().appendingPathComponent(".stretchy-removing-" + id).path
    }
    var restorePath: String {
        let url = URL(fileURLWithPath: original)
        return url.deletingLastPathComponent().appendingPathComponent(".stretchy-restoring-" + id).path
    }
}

/// The record of every trip, one small file each, replaced whole every time.
public struct Ledger: Sendable {
    public let folder: URL
    public init(folder: URL = Settings.home.appendingPathComponent("trips")) { self.folder = folder }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public func write(_ trip: Trip) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(trip.id + ".json")
        try Self.encoder.encode(trip).write(to: file, options: .atomic)
        Disk.flush(file.path)
        Disk.flush(folder.path)
    }

    /// Damaged records are reported, not skipped in silence: one could be the only pointer to a stowed folder.
    public func read() throws -> (trips: [Trip], damaged: [String]) {
        guard FileManager.default.fileExists(atPath: folder.path) else { return ([], []) }
        var trips: [Trip] = [], damaged: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where name.hasSuffix(".json") {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
               let trip = try? Self.decoder.decode(Trip.self, from: data) { trips.append(trip) }
            else { damaged.append(name) }
        }
        return (trips.sorted { $0.started < $1.started }, damaged)
    }

    /// A second record beside the copy, so the drive can explain itself if this Mac is lost.
    static func writeReceipt(_ trip: Trip, to file: URL) throws {
        try encoder.encode(trip).write(to: file, options: .atomic)
    }
}

enum Disk {
    /// Asks the drive itself to write everything out, not just macOS to hand it over.
    static func flush(_ path: String) {
        let descriptor = open(path, O_RDONLY)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        if fcntl(descriptor, F_FULLFSYNC) == -1 { fsync(descriptor) }
    }
}
