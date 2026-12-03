import CryptoKit
import Foundation

// MARK: - Digest helpers

public enum Digest {
    /// Stable SHA-256 over canonical UTF-8 text. Used for action digests,
    /// artifact content and approval binding.
    public static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Canonical JSON: keys sorted, no whitespace. Two semantically equal
    /// argument objects produce the same digest regardless of key order.
    public static func canonicalJSON(_ value: Any) throws -> String {
        func normalize(_ v: Any) -> Any {
            switch v {
            case let dict as [String: Any]:
                return dict.mapValues(normalize).sorted { $0.key < $1.key }
                    .reduce(into: [String: Any]()) { $0[$1.key] = $1.value }
            case let array as [Any]:
                return array.map(normalize)
            default:
                return v
            }
        }
        let normalized = normalize(value)
        let data = try JSONSerialization.data(withJSONObject: normalized, options: [.sortedKeys])
        guard let text = String(data: data, encoding: .utf8) else {
            throw CanonicalError.notUTF8
        }
        return text
    }

    public static func digestArguments(jsonString: String) throws -> String {
        guard let data = jsonString.data(using: .utf8) else { throw CanonicalError.notUTF8 }
        let parsed = try JSONSerialization.jsonObject(with: data)
        return sha256Hex(try canonicalJSON(parsed))
    }

    public enum CanonicalError: Error { case notUTF8 }
}

public extension String {
    /// Short identifier-safe slug used in execution IDs.
    var asSlug: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(mapped).prefix(64).description
    }
}
