import Foundation
import Security
import Synchronization

public struct KeychainError: LocalizedError, Equatable {
    public let status: OSStatus

    public var errorDescription: String? {
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)."
        return "The key could not be saved in your keychain. \(detail) Unlock your login keychain and try again."
    }
}

/// Keeps the Gemini key in the login keychain.
public final class KeychainSecretStore: SecretStore {
    private enum Cached { case unread, value(String?) }

    private let service: String
    /// Every chat turn asks for the key, and a keychain read can block on a prompt.
    private let cached = Mutex(Cached.unread)

    public init(service: String = KeychainSecretStore.defaultService()) { self.service = service }

    /// A library kept elsewhere, for testing or development, gets its own entry so it cannot replace the real key.
    public static func defaultService(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let base = "com.kangheecho.ScholarLens"
        return environment["SCHOLARLENS_HOME", default: ""].isEmpty ? base : base + ".custom-home"
    }

    public func geminiKey() -> String? {
        // Locked or refused reads as no key. The next call asks again.
        cached.withLock { try? read(&$0) }
    }

    private func read(_ cached: inout Cached) throws -> String? {
        if case .value(let key) = cached { return key }
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            let key = (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
            cached = .value(key)
            return key
        case errSecItemNotFound:
            cached = .value(nil)
            return nil
        case let status:
            throw KeychainError(status: status)
        }
    }

    /// nil or a blank string removes the key.
    public func setGeminiKey(_ key: String?) throws {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try cached.withLock { try write(trimmed, &$0) }
    }

    public func mergeGeminiKey(_ key: String) throws -> MergeResult {
        try cached.withLock { cached in
            if let existing = try read(&cached) { return existing == key ? .unchanged : .conflict }
            try write(key, &cached)
            return .added(1)
        }
    }

    private func write(_ trimmed: String, _ cached: inout Cached) throws {
        if trimmed.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            cached = .value(nil)
            return
        }
        let value = [kSecValueData: Data(trimmed.utf8)] as [CFString: Any]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(value) { $1 }.merging([kSecAttrLabel: "ScholarLens Gemini key"]) { $1 }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        cached = .value(trimmed)
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "gemini-api-key"]
    }
}
