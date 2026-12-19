import Foundation

/// A reason a folder stays put. These are fixed: no model answer and no "automatic" switch gets past them.
public enum Refusal: String, Codable, Sendable, CaseIterable {
    case notWatched, pinned, synced, syncUnknown, link, openFiles, openFilesUnknown, uncommitted, unpushed
    case sharedRepository, gitUnreadable, secretsOnOpenDrive, incomplete, recentlyUsed, ageUnknown
    case insideDestination, system

    public var words: String {
        switch self {
        case .notWatched: "It isn't in a place you asked me to watch."
        case .pinned: "You pinned it."
        case .synced: "It syncs with another computer, so moving it here would delete it there."
        case .syncUnknown: "I couldn't check whether it syncs with another computer."
        case .link: "It's a link to somewhere else."
        case .openFiles: "Something has a file open in it."
        case .openFilesUnknown: "I couldn't check whether its files are open."
        case .uncommitted: "It has changes that aren't committed."
        case .unpushed: "It has commits that exist nowhere else."
        case .sharedRepository: "It shares a Git repository with another folder."
        case .gitUnreadable: "Git couldn't read it."
        case .secretsOnOpenDrive: "It holds keys or passwords, and the drive isn't encrypted."
        case .incomplete: "I couldn't read all of it."
        case .recentlyUsed: "You used it recently."
        case .ageUnknown: "I can't tell when it was last used."
        case .insideDestination: "It's where stowed folders go."
        case .system: "macOS or your apps need it."
        }
    }
}

public struct SafetyRules: Sendable {
    public var settings: Settings
    public var home: String
    /// Folders that some sync program owns, or `nil` if that could not be found out.
    public var discoveredSyncRoots: [String]?
    public var destinationIsEncrypted: Bool
    public var now: Date

    public init(settings: Settings, home: String = NSHomeDirectory(), discoveredSyncRoots: [String]?,
                destinationIsEncrypted: Bool, now: Date = Date()) {
        self.settings = settings
        self.home = home
        self.discoveredSyncRoots = discoveredSyncRoots
        self.destinationIsEncrypted = destinationIsEncrypted
        self.now = now
    }

    /// Everything that can be decided without asking which files are open. Cheap enough to run on every folder.
    public func refusals(for facts: FolderFacts) -> [Refusal] {
        var found: [Refusal] = []
        let path = Self.real(facts.path)
        if path != Self.standard(facts.path) { found.append(.link) }
        let parent = (path as NSString).deletingLastPathComponent
        if !settings.watchedRoots.map(Self.real).contains(parent) { found.append(.notWatched) }
        if isSystem(path) { found.append(.system) }
        if settings.pinned.map(Self.real).contains(where: { Self.overlaps(path, $0) }) { found.append(.pinned) }
        if let destination = settings.destination.map(Self.real), Self.overlaps(path, destination) { found.append(.insideDestination) }

        if let discovered = discoveredSyncRoots {
            if (settings.syncedRoots + discovered).map(Self.real).contains(where: { Self.overlaps(path, $0) }) { found.append(.synced) }
        } else { found.append(.syncUnknown) }

        if facts.incomplete { found.append(.incomplete) }
        if let git = facts.git {
            if git.unreadable { found.append(.gitUnreadable) }
            if git.sharesRepository { found.append(.sharedRepository) }
            if git.uncommittedFiles > 0 { found.append(.uncommitted) }
            if git.unpushedCommits > 0, !settings.allowUnpushed { found.append(.unpushed) }
        }
        if facts.hasSecrets, !destinationIsEncrypted, !settings.allowSecretsOnOpenDrive { found.append(.secretsOnOpenDrive) }
        if let idle = facts.daysIdle(now: now) {
            if idle < settings.minimumIdleDays { found.append(.recentlyUsed) }
        } else { found.append(.ageUnknown) }
        return found
    }

    private func isSystem(_ path: String) -> Bool {
        let home = Self.real(self.home)
        if home == path || Self.inside(home, path) { return true }          // the home folder or anything above it
        let protected = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"]
        if protected.contains(where: { path == home + "/" + $0 }) { return true }
        if Self.inside(path, home + "/Library") { return true }
        if let first = path.dropFirst(home.count + 1).split(separator: "/").first,
           Self.inside(path, home), first.hasPrefix(".") { return true }     // .ssh, .config and friends
        return ["/System", "/Library", "/usr", "/bin", "/sbin", "/private/etc", "/private/var/db", "/Applications", "/opt"]
            .contains { path == $0 || Self.inside(path, $0) }
    }

    static func standard(_ path: String) -> String {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        // /tmp and /var are links Apple made; treat both spellings as the same place.
        for prefix in ["/tmp", "/var", "/etc"] where trimmed == prefix || trimmed.hasPrefix(prefix + "/") { return "/private" + trimmed }
        return trimmed
    }

    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return standard(path) }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func inside(_ path: String, _ parent: String) -> Bool { path.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/") }
    static func overlaps(_ a: String, _ b: String) -> Bool { a == b || inside(a, b) || inside(b, a) }
}
