import Foundation

/// Everything Stretchy Pants knows about one folder. Names, sizes and dates only: file contents are never read
/// to make a decision (they are read once, to check a copy).
public struct FolderFacts: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    public var name: String
    /// What the files occupy on disk.
    public var allocatedBytes: Int64
    /// A lower bound on what removing the folder gives back. APFS clones share blocks, so this can be far
    /// smaller than `allocatedBytes`. `nil` when the disk could not say.
    public var privateBytes: Int64?
    public var fileCount: Int
    /// The newest change outside build output and Git's own files.
    public var lastChange: Date?
    public var git: GitFacts?
    /// True when a file name looks like a secret (`.env`, a private key). Only the name is looked at.
    public var hasSecrets: Bool
    /// True when part of the folder could not be read, so the other numbers are incomplete.
    public var incomplete: Bool

    public var id: String { path }

    public init(path: String, name: String? = nil, allocatedBytes: Int64 = 0, privateBytes: Int64? = nil,
                fileCount: Int = 0, lastChange: Date? = nil, git: GitFacts? = nil,
                hasSecrets: Bool = false, incomplete: Bool = false) {
        self.path = path
        self.name = name ?? URL(fileURLWithPath: path).lastPathComponent
        self.allocatedBytes = allocatedBytes
        self.privateBytes = privateBytes
        self.fileCount = fileCount
        self.lastChange = lastChange
        self.git = git
        self.hasSecrets = hasSecrets
        self.incomplete = incomplete
    }

    /// What we are willing to promise: the private size when known.
    public var expectedGain: Int64 { privateBytes ?? 0 }

    /// Days since anyone worked here: the newest of file changes and commits.
    public func daysIdle(now: Date = Date()) -> Double? {
        let newest = [lastChange, git?.lastCommit].compactMap { $0 }.max()
        return newest.map { max(0, now.timeIntervalSince($0) / 86_400) }
    }
}

public struct GitFacts: Codable, Sendable, Equatable {
    public var lastCommit: Date?
    public var commitsLast30Days: Int
    public var uncommittedFiles: Int
    public var unpushedCommits: Int
    public var hasRemote: Bool
    /// `.git` is a file, or other working copies hang off this one. Moving either breaks the other.
    public var sharesRepository: Bool
    /// Git could not answer one of the questions above.
    public var unreadable: Bool

    public init(lastCommit: Date? = nil, commitsLast30Days: Int = 0, uncommittedFiles: Int = 0,
                unpushedCommits: Int = 0, hasRemote: Bool = false, sharesRepository: Bool = false,
                unreadable: Bool = false) {
        self.lastCommit = lastCommit
        self.commitsLast30Days = commitsLast30Days
        self.uncommittedFiles = uncommittedFiles
        self.unpushedCommits = unpushedCommits
        self.hasRemote = hasRemote
        self.sharesRepository = sharesRepository
        self.unreadable = unreadable
    }
}
