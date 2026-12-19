import Darwin
import Foundation

/// Looks at folders. Never changes anything.
public enum Inventory {
    /// Folders a tool can rebuild. A build that ran last night does not mean anyone is working here.
    static let rebuilt: Set<String> = [
        ".git", "node_modules", ".build", "DerivedData", "target", ".venv", "venv", "dist", "build", ".godot",
        ".next", ".gradle", "Pods", "__pycache__", ".cache",
    ]

    static func looksSecret(_ name: String) -> Bool {
        let lower = name.lowercased()
        if ["cacert.pem", "ca-bundle.pem"].contains(lower) { return false }     // public certificates many packages ship
        if lower == ".env" || (lower.hasPrefix(".env.") && !lower.hasSuffix(".example") && !lower.hasSuffix(".sample")) { return true }
        if ["id_rsa", "id_ed25519", "id_ecdsa", "credentials.json", ".netrc"].contains(lower) { return true }
        return [".pem", ".p12", ".p8", ".key", ".keystore", ".jks"].contains { lower.hasSuffix($0) }
    }

    /// Swift's package manager keeps a clone of every dependency in `.build/checkouts`. Those are downloads, not work.
    /// This is the only place a repository is passed over; "build" or "dist" can just as well hold a real one.
    static func isPackageCheckout(_ path: String) -> Bool {
        (path as NSString).deletingLastPathComponent.hasSuffix("/.build/checkouts")
    }

    /// The direct child folders of each watched place. Links are left out: they point somewhere else.
    public static func candidates(in roots: [String]) -> [String] {
        roots.flatMap { root -> [String] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
            return names.filter { !$0.hasPrefix(".") }.sorted().map { root + "/" + $0 }.filter { path in
                var info = stat()
                return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
            }
        }
    }

    public static func look(at path: String) -> FolderFacts {
        var facts = FolderFacts(path: path)
        var privateTotal: Int64 = 0
        var privateKnown = true
        var seenLinks = Set<UInt64>()
        var newest: time_t = 0
        var nested: [String] = []       // repositories further down, submodules included

        var roots: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        defer { free(roots[0]) }
        guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
            facts.incomplete = true
            return facts
        }
        defer { fts_close(walk) }
        var rebuiltDepth: Int16? = nil      // set while inside a folder a tool can rebuild
        var gitDepth: Int16? = nil          // set while inside a .git folder, whose insides are Git's own business

        while let entry = fts_read(walk) {
            let kind = Int32(entry.pointee.fts_info)
            let level = Int16(entry.pointee.fts_level)
            if String(cString: fts_name(entry)).lowercased() == ".git" {
                if kind == FTS_DP { if gitDepth == level { gitDepth = nil } }
                else if gitDepth == nil {
                    let holder = (String(cString: entry.pointee.fts_path) as NSString).deletingLastPathComponent
                    if level > 1, !isPackageCheckout(holder) { nested.append(holder) }
                    if kind == FTS_D { gitDepth = level }
                }
            }
            switch kind {
            case FTS_DNR, FTS_ERR, FTS_NS:
                facts.incomplete = true
            case FTS_D:
                if rebuiltDepth == nil, level > 0, rebuilt.contains(String(cString: fts_name(entry))) { rebuiltDepth = level }
            case FTS_DP:
                if rebuiltDepth == level { rebuiltDepth = nil }
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let info = entry.pointee.fts_statp?.pointee else { facts.incomplete = true; continue }
                let name = String(cString: fts_name(entry))
                // Every name is checked, build output and second names of one file included.
                if looksSecret(name) { facts.hasSecrets = true }
                if info.st_nlink > 1, !seenLinks.insert(info.st_ino).inserted { continue }
                facts.fileCount += 1
                facts.allocatedBytes += Int64(info.st_blocks) * 512
                if rebuiltDepth == nil, name != ".DS_Store" { newest = max(newest, info.st_mtimespec.tv_sec) }
                if kind == FTS_F {
                    if let bytes = PrivateSize.bytes(ofFileAt: String(cString: entry.pointee.fts_path)) { privateTotal += bytes }
                    else { privateKnown = false }
                }
            default: break
            }
        }
        if newest > 0 { facts.lastChange = Date(timeIntervalSince1970: TimeInterval(newest)) }
        facts.privateBytes = privateKnown ? privateTotal : nil
        if nested.count > 25 { facts.incomplete = true }        // too many to vouch for
        facts.git = GitReader.read(path, nested: Array(nested.prefix(25)))
        return facts
    }

    private static func fts_name(_ entry: UnsafeMutablePointer<FTSENT>) -> UnsafePointer<CChar> {
        // fts_name is a trailing C array; its last path component is the same text.
        let path = UnsafePointer(entry.pointee.fts_path!)
        guard let slash = strrchr(path, 47) else { return path }
        return UnsafePointer(slash + 1)
    }
}
