import Foundation

public enum GitReader {
    /// `/usr/bin/git` opens an installer window on a Mac without developer tools, so it is only used when
    /// those tools are really there.
    static let git: String? = Tool.firstExisting([
        "/opt/homebrew/bin/git", "/usr/local/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ])

    /// The repository at `path` and any inside it, added together: work that exists nowhere else counts wherever it is.
    static func read(_ path: String, nested: [String]) -> GitFacts? {
        let all = ([path] + nested).compactMap(read)
        guard var total = all.first else { return nil }
        for one in all.dropFirst() {
            total.lastCommit = [total.lastCommit, one.lastCommit].compactMap { $0 }.max()
            total.commitsLast30Days += one.commitsLast30Days
            total.uncommittedFiles += one.uncommittedFiles
            total.unpushedCommits += one.unpushedCommits
            total.hasRemote = total.hasRemote && one.hasRemote
            total.sharesRepository = total.sharesRepository || one.sharesRepository
            total.unreadable = total.unreadable || one.unreadable
        }
        return total
    }

    /// `nil` means "not a repository". A repository that will not answer comes back `unreadable`.
    public static func read(_ path: String) -> GitFacts? {
        var isDirectory: ObjCBool = false
        let dotGit = path + "/.git"
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory) else { return nil }
        guard isDirectory.boolValue else { return GitFacts(sharesRepository: true) }
        guard let git else { return GitFacts(unreadable: true) }

        // A repository's own settings can name programs for Git to run, and someone else may have written them.
        // The known ones are switched off here; a repository that sets anything else of the kind is not read.
        let off = ["core.fsmonitor=false", "core.hooksPath=/dev/null", "log.showSignature=false", "protocol.allow=never",
                   "gpg.program=/usr/bin/false", "gpg.ssh.program=/usr/bin/false", "gpg.x509.program=/usr/bin/false"]
        let safe = off.flatMap { ["-c", $0] } + ["-C", path]
        func ask(_ arguments: [String]) -> String? {
            guard let output = Tool.run(git, safe + arguments), output.status == 0 else { return nil }
            return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var facts = GitFacts()
        guard let names = ask(["config", "--list", "--name-only", "--show-scope"]), !namesAProgram(names),
              let status = ask(["status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=all"]),
              let remotes = ask(["remote"]),
              let worktrees = ask(["worktree", "list", "--porcelain"]),
              let stashes = ask(["stash", "list"])
        else { return GitFacts(unreadable: true) }

        facts.uncommittedFiles = status.split(separator: "\n").count + stashes.split(separator: "\n").count
        facts.hasRemote = !remotes.isEmpty
        facts.sharesRepository = worktrees.components(separatedBy: "\n").filter { $0.hasPrefix("worktree ") }.count > 1
            || FileManager.default.fileExists(atPath: dotGit + "/objects/info/alternates")

        // An empty repository has no commits to ask about; that is not an error.
        if let newest = ask(["log", "--no-show-signature", "--all", "-1", "--format=%ct"]), let seconds = TimeInterval(newest) {
            facts.lastCommit = Date(timeIntervalSince1970: seconds)
            guard let recent = ask(["rev-list", "--all", "--count", "--since=30.days"]).flatMap({ Int($0) }),
                  let unpushed = ask(["rev-list", "--count", "--branches", "--tags", "HEAD", "--not", "--remotes"]).flatMap({ Int($0) })
            else { facts.unreadable = true; return facts }
            facts.commitsLast30Days = recent
            facts.unpushedCommits = unpushed
        }
        return facts
    }

    /// Lines look like `local<tab>filter.x.clean`. Settings from the person's own account are theirs to make.
    static func namesAProgram(_ listing: String) -> Bool {
        listing.split(separator: "\n").contains { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map { $0.lowercased() }
            guard parts.count == 2 else { return true }
            guard parts[0] == "local" || parts[0] == "worktree" else { return false }
            return ["filter.", "gpg.", "credential.", "protocol."].contains { parts[1].hasPrefix($0) }
                || (parts[1].hasPrefix("remote.") && [".promisor", ".partialclonefilter", ".uploadpack", ".vcs"].contains { parts[1].hasSuffix($0) })
                || parts[1] == "extensions.partialclone"
                || ["core.sshcommand", "core.gitproxy", "core.alternaterefscommand", "core.fsmonitor", "core.askpass"].contains(parts[1])
        }
    }
}
