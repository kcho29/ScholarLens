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

    /// Plain http addresses, also those reached by a redirect, are tried over https first.
    func load(_ url: URL) async throws -> LoadedPage {
        var next = url
        var triedSecurely: Set<URL> = []
        for _ in 0..<20 {
            guard next.isWebAddress else { throw ImportError.unsupportedLink }
            let result: Result
            if next.scheme?.lowercased() == "http", let secure = next.withHTTPS, triedSecurely.insert(next).inserted {
                do { result = try await transfer(secure) } catch is NoSecureConnection {
                    result = try await transferPlainly(next)
                }
            } else {
                // Either https, or the https version sent us back here.
                result = try await transferPlainly(next)
            }
            switch result {
            case .page(let page): return page
            case .movedToHTTP(let url): next = url
            }
        }
        throw URLError(.httpTooManyRedirects)
    }

    private func transferPlainly(_ url: URL) async throws -> Result {
        if url.exposesPassword { throw ImportError.passwordOverHTTP(url.host() ?? "The site") }
        do { return try await transfer(url) } catch let error as NoSecureConnection { throw error.reason }
    }

    private func transfer(_ url: URL) async throws -> Result {
        let task = session.dataTask(with: url)
        let transfer = Transfer(limits: limits)
        task.delegate = transfer
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.start(continuation)
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    fileprivate enum Result {
        case page(LoadedPage)
        /// Left to `load`, so that https is tried first there too.
        case movedToHTTP(URL)
    }

    /// The server did not answer in https at all. Never thrown once it has shown a certificate, good or bad.
    fileprivate struct NoSecureConnection: Error {
        var reason: URLError

        init?(_ error: URLError, wasConnected: Bool) {
            let sawCertificate = error.userInfo[NSURLErrorFailingURLPeerTrustErrorKey] != nil || error.userInfo["NSErrorPeerCertificateChainKey"] != nil
            guard !wasConnected, !sawCertificate,
                  [.cannotConnectToHost, .networkConnectionLost, .secureConnectionFailed, .timedOut].contains(error.code) else { return nil }
            reason = error
        }
    }
}

private final class Transfer: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var continuation: CheckedContinuation<PageLoader.Result, Error>?
        var data = Data()
        var limit = 0
        var failure: ImportError?
        var redirect: URL?
        var wasConnected = false
    }

    private let state = Mutex(State())
    private let limits: PageLoader.Limits

    init(limits: PageLoader.Limits) { self.limits = limits }

    func start(_ continuation: CheckedContinuation<PageLoader.Result, Error>) {
        state.withLock { $0.continuation = continuation }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard request.url?.isWebAddress == true else {
            state.withLock { $0.failure = .unsupportedLink }
            task.cancel()
            return nil
        }
        if let url = request.url, url.scheme?.lowercased() == "http" {
            state.withLock { $0.redirect = url }
            task.cancel()
            return nil
        }
        return request
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let wasConnected = metrics.transactionMetrics.contains { $0.secureConnectionEndDate != nil || $0.responseStartDate != nil }
        state.withLock { $0.wasConnected = wasConnected }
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
        if let redirect = finished.redirect {
            finished.continuation?.resume(returning: .movedToHTTP(redirect))
        } else if let failure = finished.failure {
            finished.continuation?.resume(throwing: failure)
        } else if let error {
            let error = error as? URLError ?? URLError(.unknown)
            if error.code == .cancelled {
                finished.continuation?.resume(throwing: CancellationError())
            } else if let refusal = PageLoader.NoSecureConnection(error, wasConnected: finished.wasConnected) {
                finished.continuation?.resume(throwing: refusal)
            } else {
                finished.continuation?.resume(throwing: error)
            }
        } else if let response = task.response, let url = response.url {
            let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
            finished.continuation?.resume(returning: .page(LoadedPage(
                data: finished.data, url: url, mimeType: response.mimeType?.lowercased() ?? "",
                charset: response.textEncodingName, suggestedFilename: disposition?.lowercased().contains("filename") == true ? response.suggestedFilename : nil
            )))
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
