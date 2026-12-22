import Foundation
import Synchronization

struct LoadedPage: Sendable {
    var data: Data
    var url: URL
    /// Lowercased, without parameters. Empty when the server did not say.
    var mimeType: String
    var charset: String?
    /// Only when the server named the file itself.
    var suggestedFilename: String?

    var isPDF: Bool {
        let head = data.prefix(1024)
        let magic = Data("%PDF-".utf8)
        // Some servers put bytes before the header, but a web page may merely mention it.
        return head.drop { $0 <= 0x20 }.starts(with: magic) || (!isHTML && head.range(of: magic) != nil)
    }

    var isHTML: Bool {
        if mimeType == "text/html" || mimeType == "application/xhtml+xml" { return true }
        // A missing or wrong type is common, including login pages sent in place of a PDF.
        guard ["", "application/octet-stream", "application/pdf", "application/x-pdf", "text/plain"].contains(mimeType) else { return false }
        let head = String(decoding: data.prefix(512), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FEFF}"])).lowercased()
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
    }
}

/// Downloads one address with limits on schemes, size and time. Cookies last as long as the loader.
final class PageLoader: Sendable {
    struct Limits {
        var page = 25 << 20
        var file = 250 << 20
        var idleTimeout: TimeInterval = 10
        var totalTimeout: TimeInterval = 180
    }

    private let session: URLSession
    private let limits: Limits

    init(configuration: URLSessionConfiguration, limits: Limits) {
        configuration.timeoutIntervalForRequest = limits.idleTimeout
        configuration.timeoutIntervalForResource = limits.totalTimeout
        configuration.urlCache = nil
        let headers = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml,application/pdf,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.5",
        ]
        configuration.httpAdditionalHeaders = (configuration.httpAdditionalHeaders ?? [:]).merging(headers) { $1 }
        session = URLSession(configuration: configuration)
        self.limits = limits
    }

    deinit { session.invalidateAndCancel() }

    func load(_ url: URL) async throws -> LoadedPage {
        do { return try await transfer(url) } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            // The system blocks plain http in the app, and nearly every site also answers on https.
            let blocked = error.failingURL ?? url
            guard blocked.scheme?.lowercased() == "http", let secure = blocked.withHTTPS else { throw error }
            return try await transfer(secure)
        }
    }

    private func transfer(_ url: URL) async throws -> LoadedPage {
        guard url.isWebAddress else { throw ImportError.unsupportedLink }
        let task = session.dataTask(with: url)
        let transfer = Transfer(limits: limits)
        task.delegate = transfer
        let page = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.start(continuation)
                task.resume()
            }
        } onCancel: { task.cancel() }
        return page
    }
}

private final class Transfer: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<LoadedPage, Error>?
        var data = Data()
        var limit = 0
        var failure: ImportError?
    }

    private let state = Mutex(State())
    private let limits: PageLoader.Limits

    init(limits: PageLoader.Limits) { self.limits = limits }

    func start(_ continuation: CheckedContinuation<LoadedPage, Error>) {
        state.withLock { $0.continuation = continuation }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard request.url?.isWebAddress == true else {
            state.withLock { $0.failure = .unsupportedLink }
            task.cancel()
            return nil
        }
        return request
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        let isPage = ["text/html", "application/xhtml+xml"].contains(response.mimeType?.lowercased())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        return state.withLock { state in
            state.limit = isPage ? limits.page : limits.file
            if !(200..<300).contains(status) {
                state.failure = .status(status, host: response.url?.host() ?? "The site")
            } else if response.expectedContentLength > Int64(state.limit) {
                state.failure = .tooLarge
            }
            return state.failure == nil ? .allow : .cancel
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let fits = state.withLock { state in
            // Counted after decompression, so a small compressed body cannot fill memory.
            guard state.failure == nil, state.data.count + data.count <= state.limit else {
                state.failure = state.failure ?? .tooLarge
                state.data = Data()
                return false
            }
            state.data.append(data)
            return true
        }
        if !fits { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finished = state.withLock { state in
            defer { state = State() }
            return state
        }
        if let failure = finished.failure {
            finished.continuation?.resume(throwing: failure)
        } else if let error {
            finished.continuation?.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : error)
        } else if let response = task.response, let url = response.url {
            let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
            finished.continuation?.resume(returning: LoadedPage(
                data: finished.data, url: url, mimeType: response.mimeType?.lowercased() ?? "",
                charset: response.textEncodingName, suggestedFilename: disposition?.lowercased().contains("filename") == true ? response.suggestedFilename : nil
            ))
        } else {
            finished.continuation?.resume(throwing: URLError(.badServerResponse))
        }
    }
}

extension URL {
    var isWebAddress: Bool { ["http", "https"].contains(scheme?.lowercased()) && host()?.isEmpty == false }

    var withHTTPS: URL? {
        var parts = URLComponents(url: self, resolvingAgainstBaseURL: true)
        parts?.scheme = "https"
        if parts?.port == 80 { parts?.port = nil }
        return parts?.url
    }
}
