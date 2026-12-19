import Foundation

/// Questions about the Mac itself: free space, open files, sync programs.
public enum Surroundings {
    /// What `df` reports: the only number that shows whether a move really helped.
    public static func freeBytes(at path: String) -> Int64? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return Int64(info.f_bavail) * Int64(info.f_bsize)
    }

    /// Something else can fill the disk during a removal. Then there's no honest figure to give.
    static func gained(from before: Int64?, to after: Int64?) -> Int64? {
        guard let before, let after, after > before else { return nil }
        return after - before
    }

    public static func totalBytes(at path: String) -> Int64? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return Int64(info.f_blocks) * Int64(info.f_bsize)
    }

    /// The device a path lives on. Two paths on one device share their free space.
    public static func device(of path: String) -> Int32? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_dev : nil
    }

    public static func isEncrypted(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsEncryptedKey]))?.volumeIsEncrypted ?? false
    }

    /// `nil` when lsof could not answer. Callers must treat that as "in use".
    public static func hasOpenFiles(in path: String) -> Bool? {
        // lsof exits 1 both for "nothing open" and for trouble, so ask for every open file and search the list.
        guard let output = Tool.run("/usr/sbin/lsof", ["-nP", "-w", "-F", "n", "-u", "\(getuid())"], timeout: 90),
              output.text.contains("\nn/") else { return nil }
        let folder = SafetyRules.real(path)
        return output.text.split(separator: "\n").contains { line in
            guard line.first == "n" else { return false }
            let name = line.dropFirst()
            return name == folder || name.hasPrefix(folder + "/")
        }
    }

    /// Folders that sync programs own. `nil` when a sync program is here but will not say what it syncs.
    public static func syncRoots(home: String = NSHomeDirectory()) -> [String]? {
        var roots = [home + "/Library/Mobile Documents", home + "/Library/CloudStorage",
                     home + "/Dropbox", home + "/OneDrive", home + "/Google Drive"]
        if let mutagen = Tool.firstExisting(["/opt/homebrew/bin/mutagen", "/usr/local/bin/mutagen", home + "/.local/bin/mutagen"]) {
            guard let output = Tool.run(mutagen, ["sync", "list"], timeout: 20), output.status == 0 else { return nil }
            roots += mutagenRoots(in: output.text, home: home)
        }
        return roots
    }

    /// Local ends of Mutagen sessions: `URL: /path`. Remote ends look like `host:path`.
    static func mutagenRoots(in listing: String, home: String) -> [String] {
        listing.split(separator: "\n").compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("URL: ") else { return nil }
            let url = String(text.dropFirst(5))
            if url.hasPrefix("/") { return url }
            return url.hasPrefix("~/") ? home + url.dropFirst(1) : nil
        }
    }
}
