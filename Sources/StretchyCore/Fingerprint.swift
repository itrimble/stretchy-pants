import CryptoKit
import Darwin
import Foundation

/// A folder boiled down to one value. If two fingerprints match, the folders match.
enum Fingerprint {
    struct Unreadable: Error { let path: String }

    /// `contents: false` only looks at names, sizes and dates: quick enough to ask "did this change just now?"
    static func of(_ folder: String, contents: Bool) throws -> (digest: String, files: Int, bytes: Int64) {
        var lines: [String] = []
        var files = 0
        var bytes: Int64 = 0
        var roots: [UnsafeMutablePointer<CChar>?] = [strdup(folder), nil]
        defer { free(roots[0]) }
        guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { throw Unreadable(path: folder) }
        defer { fts_close(walk) }

        errno = 0
        while let entry = fts_read(walk) {
            let path = String(cString: entry.pointee.fts_path)
            let relative = String(path.dropFirst(folder.count))
            guard let info = entry.pointee.fts_statp?.pointee else { throw Unreadable(path: path) }
            let mode = String(info.st_mode & 0o7777, radix: 8)
            let changed = "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
            switch Int32(entry.pointee.fts_info) {
            case FTS_D:
                // A folder's own date moves while a copy is being written, so it is left out.
                lines.append("d|\(relative)|\(mode)|\(contents ? try attributes(path) : "")")
            case FTS_DP: break
            case FTS_SL, FTS_SLNONE:
                files += 1
                lines.append("l|\(relative)|\(try FileManager.default.destinationOfSymbolicLink(atPath: path))")
            case FTS_F:
                files += 1
                bytes += Int64(info.st_size)
                let inside = contents ? try hash(path) + "|" + attributes(path) : ""
                lines.append("f|\(relative)|\(mode)|\(info.st_size)|\(changed)|\(inside)")
            default:
                // Sockets, pipes, devices and anything unreadable cannot be copied faithfully.
                throw Unreadable(path: path)
            }
            errno = 0
        }
        guard errno == 0 else { throw Unreadable(path: folder) }
        let digest = SHA256.hash(data: Data(lines.sorted().joined(separator: "\n").utf8))
        return (digest.map { String(format: "%02x", $0) }.joined(), files, bytes)
    }

    private static func hash(_ path: String) throws -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { throw Unreadable(path: path) }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Finder tags, "where from" notes and the rest. macOS adds its own bookkeeping to copies, which is skipped.
    private static func attributes(_ path: String) throws -> String {
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { if size == 0 { return "" }; throw Unreadable(path: path) }
        var names = [CChar](repeating: 0, count: size)
        guard listxattr(path, &names, size, XATTR_NOFOLLOW) == size else { throw Unreadable(path: path) }
        let list = names.split(separator: 0).map { String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }
        return try list.filter { !["com.apple.provenance", "com.apple.lastuseddate#PS", "com.apple.macl"].contains($0) }.sorted().map { name in
            let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard length >= 0 else { throw Unreadable(path: path) }
            var value = [UInt8](repeating: 0, count: length)
            guard getxattr(path, name, &value, length, 0, XATTR_NOFOLLOW) == length else { throw Unreadable(path: path) }
            return name + "=" + SHA256.hash(data: Data(value)).prefix(8).map { String(format: "%02x", $0) }.joined()
        }.joined(separator: ",")
    }
}
