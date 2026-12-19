import Foundation

public enum GitReader {
    /// `/usr/bin/git` opens an installer window on a Mac without developer tools, so it is only used when
    /// those tools are really there.
    static let git: String? = Tool.firstExisting([
        "/opt/homebrew/bin/git", "/usr/local/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ])

    /// `nil` means "not a repository". A repository that will not answer comes back `unreadable`.
    public static func read(_ path: String) -> GitFacts? {
        var isDirectory: ObjCBool = false
        let dotGit = path + "/.git"
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory) else { return nil }
        guard isDirectory.boolValue else { return GitFacts(sharesRepository: true) }
        guard let git else { return GitFacts(unreadable: true) }

        // A repository can name programs for Git to run (fsmonitor, hooks). Looking must not start them.
        let safe = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", path]
        func ask(_ arguments: [String]) -> String? {
            guard let output = Tool.run(git, safe + arguments), output.status == 0 else { return nil }
            return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var facts = GitFacts()
        guard let status = ask(["status", "--porcelain", "--untracked-files=normal"]),
              let remotes = ask(["remote"]),
              let worktrees = ask(["worktree", "list", "--porcelain"]),
              let stashes = ask(["stash", "list"])
        else { return GitFacts(unreadable: true) }

        facts.uncommittedFiles = status.split(separator: "\n").count + stashes.split(separator: "\n").count
        facts.hasRemote = !remotes.isEmpty
        facts.sharesRepository = worktrees.components(separatedBy: "\n").filter { $0.hasPrefix("worktree ") }.count > 1
            || FileManager.default.fileExists(atPath: dotGit + "/objects/info/alternates")

        // An empty repository has no commits to ask about; that is not an error.
        if let newest = ask(["log", "--all", "-1", "--format=%ct"]), let seconds = TimeInterval(newest) {
            facts.lastCommit = Date(timeIntervalSince1970: seconds)
            guard let recent = ask(["rev-list", "--all", "--count", "--since=30.days"]).flatMap({ Int($0) }),
                  let unpushed = ask(["rev-list", "--count", "--branches", "--tags", "HEAD", "--not", "--remotes"]).flatMap({ Int($0) })
            else { facts.unreadable = true; return facts }
            facts.commitsLast30Days = recent
            facts.unpushedCommits = unpushed
        }
        return facts
    }
}
