import Darwin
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
        let dotGit = path + "/.git"
        var info = stat()
        guard lstat(dotGit, &info) == 0 else { return errno == ENOENT ? nil : GitFacts(unreadable: true) }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: break
        case S_IFREG, S_IFLNK: return GitFacts(sharesRepository: true)      // the real repository is somewhere else
        default: return GitFacts(unreadable: true)
        }
        guard let git else { return GitFacts(unreadable: true) }

        let off = ["core.fsmonitor=false", "core.hooksPath=/dev/null", "log.showSignature=false", "protocol.allow=never",
                   "gpg.program=/usr/bin/false", "gpg.ssh.program=/usr/bin/false", "gpg.x509.program=/usr/bin/false"]
        let safe = off.flatMap { ["-c", $0] } + ["-C", path]
        let environment = lockedDown(ProcessInfo.processInfo.environment)
        func ask(_ arguments: [String]) -> String? {
            guard let output = Tool.run(git, safe + arguments, environment: environment), output.status == 0 else { return nil }
            return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var facts = GitFacts()
        // With a damaged .git, Git quietly answers for a repository further up. That answer is about something else.
        guard let found = ask(["rev-parse", "--absolute-git-dir"]), SafetyRules.real(found) == SafetyRules.real(dotGit),
              let names = ask(["config", "--list", "--name-only", "--show-scope", "-z"]), onlyHarmless(names),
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

    /// Looking must never write to a repository, ask for a password or download anything.
    static func lockedDown(_ inherited: [String: String]) -> [String: String] {
        var environment = inherited.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_NO_LAZY_FETCH"] = "1"
        environment["GIT_ALLOW_PROTOCOL"] = "none"
        return environment
    }

    /// Settings a repository may carry and still be read. A repository's settings can name programs for Git to run, and
    /// someone else may have written them, so anything not listed here means "leave this one alone".
    /// `core.hookspath` and `core.fsmonitor` are listed because `read` overrides them.
    private static let harmless: Set<String> = [
        "core.repositoryformatversion", "core.logallrefupdates", "core.filemode", "core.bare", "core.precomposeunicode",
        "core.ignorecase", "core.symlinks", "core.autocrlf", "core.eol", "core.hookspath", "core.fsmonitor",
        "user.name", "user.email", "user.signingkey", "commit.gpgsign", "commit.template", "tag.gpgsign", "init.defaultbranch",
        "extensions.worktreeconfig", "extensions.objectformat", "lfs.repositoryformatversion", "submodule.active",
        "pull.rebase", "push.default", "push.autosetupremote", "receive.denycurrentbranch", "pack.windowmemory", "http.postbuffer", "gc.auto",
        "remote.*.url", "remote.*.pushurl", "remote.*.fetch", "remote.*.tagopt", "remote.*.gh-resolved",
        "branch.*.remote", "branch.*.merge", "branch.*.rebase", "branch.*.description", "branch.*.vscode-merge-base", "branch.*.gh-merge-base",
        "submodule.*.url", "submodule.*.active",
    ]

    /// The listing is scope, name, scope, name, each ended by a zero byte. Names are cut up as bytes, the way Git does
    /// it: Swift's own text comparison can join a "." to the character after it.
    static func onlyHarmless(_ listing: String) -> Bool {
        var parts = listing.utf8.split(separator: 0, omittingEmptySubsequences: false).map { Array($0) }
        if parts.last?.isEmpty == true { parts.removeLast() }
        guard parts.count.isMultiple(of: 2) else { return false }
        return stride(from: 0, to: parts.count, by: 2).allSatisfy { index in
            // Settings from the person's own account are theirs to make.
            if ["system", "global", "command"].contains(where: { Array($0.utf8) == parts[index] }) { return true }
            let name = parts[index + 1]
            guard let first = name.firstIndex(of: 46), let last = name.lastIndex(of: 46) else { return false }
            let section = String(decoding: name[..<first], as: UTF8.self), key = String(decoding: name[(last + 1)...], as: UTF8.self)
            return harmless.contains((section + (first == last ? "." : ".*.") + key).lowercased())
        }
    }
}
