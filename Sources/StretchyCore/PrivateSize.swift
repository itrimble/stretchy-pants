// Reading a file's private size is adapted from Moppo (MIT), Copyright (c) 2026 Tommaso Laterza.
// https://github.com/anguria-studio/Moppo  See THIRD_PARTY_NOTICES.md.
import Darwin
import Foundation

enum PrivateSize {
    /// Bytes only this file holds. APFS clones share blocks, and deleting one clone gives nothing back.
    /// `nil` when the disk does not track sharing.
    static func bytes(ofFileAt path: String) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buffer = [UInt8](repeating: 0, count: 32)
        let status = buffer.withUnsafeMutableBytes {
            getattrlist(path, &list, $0.baseAddress, $0.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes {
            guard $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 12 else { return nil }
            return Int64($0.loadUnaligned(fromByteOffset: 4, as: off_t.self))
        }
    }
}
