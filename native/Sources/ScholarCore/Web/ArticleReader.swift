import Foundation
import WebKit

/// What was found in a page's HTML.
struct ReadPage: Decodable, Sendable {
    struct Article: Decodable, Sendable {
        var title: String?
        var byline: String?
        var siteName: String?
        var excerpt: String?
        /// Sanitised, with absolute links.
        var html: String
    }

    /// nil when there is nothing readable.
    var article: Article?
    /// From the citation tags that publishers add for Google Scholar.
    var paperTitle: String?
    var paperPDF: String?
}

/// Runs Readability over downloaded HTML in an offscreen web view.
///
/// The page is never loaded. It is parsed with `DOMParser` into an inert document, which has no window, runs no scripts
/// or refreshes, and requests nothing. The view that hosts the parser is an empty page with page scripts off, a policy
/// that blocks every request, and storage that is never written to disk.
@MainActor
final class ArticleReader: NSObject {
    private let webView: WKWebView
    private var loaded: CheckedContinuation<Void, Error>?
    private var answer: CheckedContinuation<String, Error>?
    /// Kept so that a failure between the two steps is not lost.
    private var failure: Error?

    static func read(_ page: LoadedPage, metadataOnly: Bool = false, timeout: Duration = .seconds(30)) async throws -> ReadPage {
        let script = try await Task.detached { try readabilitySource() }.value
        let encoded = await Task.detached { page.data.base64EncodedString() }.value
        let json = try await ArticleReader().run(script + articleScript, arguments: [
            "data": encoded, "charset": page.charset ?? "", "url": page.url.absoluteString, "metadataOnly": metadataOnly,
        ], timeout: timeout)
        return try JSONDecoder().decode(ReadPage.self, from: Data(json.utf8))
    }

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func run(_ script: String, arguments: [String: Any], timeout: Duration) async throws -> String {
        // A hostile page can keep the script busy for ever, and a running script cannot be interrupted.
        // Failing the continuation lets the view go, which ends its process.
        let deadline = Task {
            try await Task.sleep(for: timeout)
            fail(ImportError.readerFailed)
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                loaded = continuation
                webView.loadHTMLString("<!DOCTYPE html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">", baseURL: nil)
            }
            if let failure { throw failure }
            return try await withCheckedThrowingContinuation { continuation in
                answer = continuation
                webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .world(name: "ScholarLensReader")) { [weak self] result in
                    switch result {
                    case .success(let value as String): self?.succeed(value)
                    default: self?.fail(ImportError.readerFailed)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.fail(CancellationError()) }
        }
    }

    private func succeed(_ value: String) {
        answer?.resume(returning: value)
        answer = nil
    }

    private func fail(_ error: Error) {
        failure = failure ?? error
        loaded?.resume(throwing: error)
        loaded = nil
        answer?.resume(throwing: error)
        answer = nil
    }

    /// `Bundle.module` traps when an app was assembled by hand, so look inside the app first.
    nonisolated private static func readabilitySource() throws -> String {
        let packaged = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appending(path: "ScholarLens_ScholarCore.bundle")) }
        // Asking the bundle finds the file whichever build system laid it out.
        guard let url = (packaged ?? .module).url(forResource: "Readability", withExtension: "js", subdirectory: "Resources") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

extension ArticleReader: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(ImportError.readerFailed) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(ImportError.readerFailed) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(ImportError.readerFailed) }
}
