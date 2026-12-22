import Foundation

/// Links that name a paper rather than a page.
enum PaperLink: Equatable {
    case arXiv(id: String)
    case doi(URL)

    init?(_ url: URL) {
        guard let host = url.host()?.lowercased() else { return nil }
        let path = url.path().removingPercentEncoding ?? url.path()
        switch host {
        case "arxiv.org", "www.arxiv.org", "export.arxiv.org":
            guard let match = path.wholeMatch(of: /\/(?:abs|pdf)\/(.+?)(?:\.pdf)?\/?/), Self.isArXivID(match.1) else { return nil }
            self = .arXiv(id: String(match.1))
        case "doi.org", "dx.doi.org", "www.doi.org":
            guard path.hasPrefix("/10.") else { return nil }
            if let match = path.wholeMatch(of: /(?i)\/10\.48550\/arxiv\.(.+?)\/?/), Self.isArXivID(match.1) {
                self = .arXiv(id: String(match.1))
            } else {
                self = .doi(url.withHTTPS ?? url)
            }
        default: return nil
        }
    }

    private static func isArXivID(_ id: Substring) -> Bool {
        id.wholeMatch(of: /\d{4}\.\d{4,5}(v\d+)?/) != nil || id.wholeMatch(of: /[a-z\-]+(\.[A-Z]{2})?\/\d{7}(v\d+)?/) != nil
    }

    static func arXivPDF(_ id: String) -> URL? { URL(string: "https://arxiv.org/pdf/\(id)") }
    static func arXivPage(_ id: String) -> URL? { URL(string: "https://arxiv.org/abs/\(id)") }
}
