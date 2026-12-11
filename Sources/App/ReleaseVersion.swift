import CryptoKit
import Foundation

/// GitHub's description of the latest release, which version is newer, and whether a download is intact.
/// Mirrors `windows/src/update.rs`.
struct Release: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL
        let size: Int
        /// For example "sha256:…"; files uploaded long ago have none.
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name, size, digest
            case browserDownloadURL = "browser_download_url"
        }

        /// The right size, and the right contents when GitHub says what they are.
        func isIntact(_ data: Data) -> Bool {
            guard data.count == size else { return false }
            guard let expected = digest, expected.hasPrefix("sha256:") else { return true }
            let found = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return found == expected.dropFirst("sha256:".count).lowercased()
        }
    }

    let tagName: String
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case assets
        case tagName = "tag_name"
    }

    static let feed = URL(string: "https://api.github.com/repos/dltldn1234/Snow-World/releases/latest")!

    static func parse(_ data: Data) -> Release? { try? JSONDecoder().decode(Release.self, from: data) }

    func asset(named name: String) -> Asset? { assets.first { $0.name == name } }

    /// "v0.3.0" or "0.3" as numbers, with missing parts as zero.
    static func numbers(_ version: String) -> [Int]? {
        var text = version.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("v") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 } + Array(repeating: 0, count: 3 - parts.count)
    }

    static func isNewer(_ tag: String, than current: String) -> Bool {
        guard let new = numbers(tag), let old = numbers(current) else { return false }
        return new.lexicographicallyPrecedes(old) == false && new != old
    }
}
