import Foundation

public struct Settings: Codable, Sendable, Equatable {
    /// Places whose direct child folders may be stowed. Nothing outside them is ever a candidate.
    public var watchedRoots: [String] = []
    /// Where stowed folders go: an external drive or a mounted network share.
    public var destination: String? = nil
    /// Start making room below this much free space…
    public var floorBytes: Int64 = 50_000_000_000
    /// …and stop once this much is free.
    public var targetBytes: Int64 = 75_000_000_000
    /// Folders that always stay on the Mac.
    public var pinned: [String] = []
    /// Places another program copies between computers. Moving a folder out of one deletes it everywhere.
    public var syncedRoots: [String] = []
    /// Leave anything alone that changed more recently than this, whatever the model says.
    public var minimumIdleDays: Double = 14
    /// Move without asking. Off until the person turns it on.
    public var automatic: Bool = false
    /// Let folders whose newest commits exist nowhere else move anyway.
    public var allowUnpushed: Bool = false
    /// Let folders with `.env` files or private keys go to a drive that is not encrypted.
    public var allowSecretsOnOpenDrive: Bool = false
    public var model: ModelSettings = .init()

    public init() {}

    public struct ModelSettings: Codable, Sendable, Equatable {
        /// Only ever this computer: see `ModelDecider.init`.
        public var url: String = "http://127.0.0.1:30017"
        /// Off: on real project histories the model picked no better than `RuleDecider`.
        public var enabled: Bool = false
        public init() {}
    }

    // Missing keys keep their defaults, so an older settings file still opens after an update.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let base = Settings()
        watchedRoots = try box.decodeIfPresent([String].self, forKey: .watchedRoots) ?? base.watchedRoots
        destination = try box.decodeIfPresent(String.self, forKey: .destination)
        floorBytes = try box.decodeIfPresent(Int64.self, forKey: .floorBytes) ?? base.floorBytes
        targetBytes = try box.decodeIfPresent(Int64.self, forKey: .targetBytes) ?? base.targetBytes
        pinned = try box.decodeIfPresent([String].self, forKey: .pinned) ?? base.pinned
        syncedRoots = try box.decodeIfPresent([String].self, forKey: .syncedRoots) ?? base.syncedRoots
        minimumIdleDays = try box.decodeIfPresent(Double.self, forKey: .minimumIdleDays) ?? base.minimumIdleDays
        automatic = try box.decodeIfPresent(Bool.self, forKey: .automatic) ?? base.automatic
        allowUnpushed = try box.decodeIfPresent(Bool.self, forKey: .allowUnpushed) ?? base.allowUnpushed
        allowSecretsOnOpenDrive = try box.decodeIfPresent(Bool.self, forKey: .allowSecretsOnOpenDrive) ?? base.allowSecretsOnOpenDrive
        model = try box.decodeIfPresent(ModelSettings.self, forKey: .model) ?? base.model
    }

    /// Problems that would make the app do the wrong thing. Empty means usable.
    public var problems: [String] {
        var found: [String] = []
        if floorBytes < 1_000_000_000 { found.append("The floor must be at least 1 GB.") }
        if targetBytes < floorBytes { found.append("The stopping point must not be below the floor.") }
        if minimumIdleDays < 1 { found.append("Folders must be idle for at least a day.") }
        for path in watchedRoots + syncedRoots + pinned + [destination].compactMap({ $0 }) where !path.hasPrefix("/") {
            found.append("\(path) is not a full path.")
        }
        return found
    }

    public static func load(from file: URL) throws -> Settings {
        guard FileManager.default.fileExists(atPath: file.path) else { return Settings() }
        return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
    }

    public func save(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    /// `STRETCHY_HOME` moves everything the app stores, which is how the tests stay away from real settings.
    public static var home: URL {
        if let custom = ProcessInfo.processInfo.environment["STRETCHY_HOME"], custom.hasPrefix("/") {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stretchy Pants", isDirectory: true)
    }
    public static var file: URL { home.appendingPathComponent("settings.json") }
}
