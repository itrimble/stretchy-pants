import Foundation
import Testing
@testable import StretchyCore

@Suite struct RulesTests {
    let place: Playground
    init() throws { place = try Playground(mount: false) }

    private func facts(_ path: String, idle: Double = 90, git: GitFacts? = nil, secrets: Bool = false) -> FolderFacts {
        FolderFacts(path: path, allocatedBytes: 1_000_000_000, privateBytes: 1_000_000_000, fileCount: 1,
                    lastChange: Date(timeIntervalSinceNow: -idle * 86_400), git: git, hasSecrets: secrets)
    }

    @Test func anOldPushedFolderMayGo() throws {
        let path = try place.folder("fine")
        #expect(place.rules().refusals(for: facts(path, git: GitFacts(hasRemote: true))).isEmpty)
    }

    @Test func workThatExistsNowhereElseStays() throws {
        let path = try place.folder("work")
        let rules = place.rules()
        #expect(rules.refusals(for: facts(path, git: GitFacts(uncommittedFiles: 1))) == [.uncommitted])
        #expect(rules.refusals(for: facts(path, git: GitFacts(unpushedCommits: 1))) == [.unpushed])
        #expect(rules.refusals(for: facts(path, git: GitFacts(sharesRepository: true))) == [.sharedRepository])
        #expect(rules.refusals(for: facts(path, git: GitFacts(unreadable: true))) == [.gitUnreadable])
    }

    @Test func aSyncedFolderNeverMoves() throws {
        let path = try place.folder("synced")
        #expect(place.rules(sync: [place.watched]).refusals(for: facts(path)) == [.synced])
        #expect(place.rules(sync: [path + "/inside"]).refusals(for: facts(path)) == [.synced])
        #expect(place.rules({ $0.syncedRoots = [place.watched] }).refusals(for: facts(path)) == [.synced])
        #expect(place.rules(sync: nil).refusals(for: facts(path)) == [.syncUnknown])
        #expect(place.rules(sync: [place.watched + "/syn"]).refusals(for: facts(path)).isEmpty)
    }

    @Test func recentUnreadableAndUndatedFoldersStay() throws {
        let path = try place.folder("recent")
        #expect(place.rules().refusals(for: facts(path, idle: 2)) == [.recentlyUsed])
        var unread = facts(path); unread.incomplete = true
        #expect(place.rules().refusals(for: unread) == [.incomplete])
        var undated = facts(path); undated.lastChange = nil
        #expect(place.rules().refusals(for: undated) == [.ageUnknown])
    }

    @Test func secretsNeedAnEncryptedDrive() throws {
        let path = try place.folder("keys")
        #expect(place.rules(encrypted: false).refusals(for: facts(path, secrets: true)) == [.secretsOnOpenDrive])
        #expect(place.rules(encrypted: true).refusals(for: facts(path, secrets: true)).isEmpty)
    }

    @Test func pinsLinksAndTheDriveFolderStay() throws {
        let path = try place.folder("pinned")
        #expect(place.rules({ $0.pinned = [path] }).refusals(for: facts(path)) == [.pinned])
        #expect(place.rules({ $0.destination = path + "/sub" }).refusals(for: facts(path)) == [.insideDestination])
        let link = place.watched + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: path)
        #expect(place.rules().refusals(for: facts(link)).contains(.link))
    }

    @Test func placesMacOSNeedsStayEvenIfWatched() {
        let home = place.root + "/home"
        let rules = place.rules { $0.watchedRoots = [home, "/", home + "/Library", home + "/.config"] }
        for path in [home, home + "/Library", home + "/Documents", home + "/.ssh", home + "/Library/Mail", home + "/.config/gh", "/System", "/Applications"] {
            #expect(rules.refusals(for: facts(path)).contains(.system), "\(path)")
        }
        #expect(place.rules().refusals(for: facts(home + "/elsewhere/x")).contains(.notWatched))
    }

    @Test func mutagenListingsAreRead() {
        let listing = "Name: code\nAlpha:\n\tURL: /Users/sam/code\nBeta:\n\tURL: mini:~/code\nAlpha:\n\tURL: ~/notes\n"
        #expect(Surroundings.mutagenRoots(in: listing, home: "/Users/sam") == ["/Users/sam/code", "/Users/sam/notes"])
    }

    @Test func gitStateIsReadFromARealRepository() throws {
        let path = try place.folder("repo")
        try #require(place.git(["init", "-q"], in: path))
        #expect(GitReader.read(path)?.uncommittedFiles == 1)
        try #require(place.git(["add", "."], in: path))
        try #require(place.git(["commit", "-qm", "one"], in: path))
        let committed = try #require(GitReader.read(path))
        #expect(committed.uncommittedFiles == 0)
        #expect(committed.unpushedCommits == 1)
        let remote = place.root + "/remote.git"
        try #require(place.git(["init", "-q", "--bare", remote], in: path))
        try #require(place.git(["remote", "add", "origin", remote], in: path))
        try #require(place.git(["push", "-q", "origin", "HEAD"], in: path))
        #expect(GitReader.read(path)?.unpushedCommits == 0)
        try #require(place.git(["worktree", "add", "-q", place.watched + "/side"], in: path))
        #expect(GitReader.read(path)?.sharesRepository == true)
        #expect(GitReader.read(place.watched + "/side")?.sharesRepository == true)
        #expect(GitReader.read(try place.folder("plain")) == nil)
    }

    @Test func buildOutputDoesNotCountAsWork() throws {
        let path = try place.folder("built", daysOld: 90)
        try FileManager.default.createDirectory(atPath: path + "/node_modules/x", withIntermediateDirectories: true)
        try Data("fresh".utf8).write(to: URL(fileURLWithPath: path + "/node_modules/x/index.js"))
        let idle = try #require(Inventory.look(at: path).daysIdle())
        #expect(idle > 89)
        #expect(Inventory.look(at: path).fileCount == 2)
        try Data("KEY=1".utf8).write(to: URL(fileURLWithPath: path + "/.env"))
        #expect(Inventory.look(at: path).hasSecrets)
        #expect(!Inventory.looksSecret(".env.example"))
    }

    @Test func linksAreNotCandidates() throws {
        let real = try place.folder("real")
        try FileManager.default.createSymbolicLink(atPath: place.watched + "/alias", withDestinationPath: real)
        #expect(Inventory.candidates(in: [place.watched]) == [real])
    }
}
