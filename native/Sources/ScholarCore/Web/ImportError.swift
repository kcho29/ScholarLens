import Foundation

public enum ImportError: LocalizedError, Equatable {
    case unsupportedLink
    case status(Int, host: String)
    case unsupportedContent(String)
    case tooLarge
    case timedOut
    case offline
    case hostNotFound(String)
    case insecure(String)
    case passwordOverHTTP(String)
    case connectionFailed(String)
    case damagedPDF
    case unreadablePage
    case readerFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedLink: "That is not a web address. Use a link that starts with http:// or https://."
        case .status(404, let host), .status(410, let host): "\(host) has no page at that address. Check the link and try again."
        case .status(401, let host), .status(402, let host), .status(403, let host): "\(host) refused the request, which often means it needs a sign-in or blocks other apps. Open the page in your browser, save the PDF and add that file."
        case .status(429, let host): "\(host) is limiting requests. Wait a minute and try again."
        case .status(let code, let host): "\(host) could not send the page (error \(code)). Try again later."
        case .unsupportedContent(let type): "Only web pages and PDFs can be imported. This link is \(type.isEmpty ? "another kind of file" : "a file of type \(type)")."
        case .tooLarge: "The file at that link is too large to import."
        case .timedOut: "The site took too long to answer. Try again later."
        case .offline: "You appear to be offline. Check your connection and try again."
        case .hostNotFound(let host): "No site was found at \(host). Check the link and try again."
        case .insecure(let host): "A secure connection to \(host) could not be made. Its certificate may have expired. If you trust the site, open the page in your browser, save it as a PDF and add that file."
        case .passwordOverHTTP(let host): "\(host) is not encrypted, so the user name and password in the link were not sent."
        case .connectionFailed(let host): "\(host) could not be reached. Try again later."
        case .damagedPDF: "The PDF at that link is damaged and could not be opened."
        case .unreadablePage: "No readable article was found on that page. If it needs a sign-in or loads its text with scripts, save it as a PDF from your browser and add that file."
        case .readerFailed: "The page could not be read. Try again, or save it as a PDF from your browser and add that file."
        }
    }

    init(_ error: URLError, host: String) {
        let host = error.failingURL?.host() ?? host
        switch error.code {
        case .timedOut: self = .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: self = .offline
        case .cannotFindHost, .dnsLookupFailed: self = .hostNotFound(host)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired: self = .insecure(host)
        case .unsupportedURL, .badURL: self = .unsupportedLink
        default: self = .connectionFailed(host)
        }
    }
}
