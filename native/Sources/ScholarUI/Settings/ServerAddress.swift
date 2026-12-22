import Foundation

/// Servers people commonly run, so the address does not have to be typed.
enum ServerPreset: String, CaseIterable, Identifiable {
    case lmStudio, ollama, other

    var id: Self { self }

    var name: String {
        switch self {
        case .lmStudio: "LM Studio"
        case .ollama: "Ollama"
        case .other: "Other"
        }
    }

    var address: String? {
        switch self {
        case .lmStudio: "http://127.0.0.1:1234/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .other: nil
        }
    }

    init(address: String) {
        let loopback = ServerAddress.normalized(address)?.replacingOccurrences(of: "://localhost:", with: "://127.0.0.1:")
        self = Self.allCases.first { $0.address != nil && $0.address == loopback } ?? .other
    }
}

enum ServerAddress {
    /// Trims, adds a missing `http://` and drops trailing slashes. nil when it is not a usable web address.
    static func normalized(_ text: String) -> String? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return nil }
        if !address.contains("://") { address = "http://" + address }
        while address.hasSuffix("/") { address.removeLast() }
        guard !address.contains(where: \.isWhitespace),
              let parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        return address
    }

    /// OpenAI-compatible servers nearly always serve under a path such as /v1.
    static func lacksPath(_ text: String) -> Bool {
        normalized(text).flatMap { URLComponents(string: $0) }?.path.isEmpty ?? false
    }
}

/// Reads the names a server offers, for the model menu. Empty when it does not say.
func fetchServerModels(_ endpoint: String) async -> [String] {
    struct List: Decodable {
        struct Entry: Decodable { var id: String }
        var data: [Entry]
    }
    guard let url = URL(string: endpoint + "/models"), !url.exposesPassword else { return [] }
    let request = URLRequest(url: url, timeoutInterval: 10)
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200,
          let list = try? JSONDecoder().decode(List.self, from: data)
    else { return [] }
    return list.data.map(\.id)
}
