import Foundation
import Network

extension URL {
    /// Traffic to this address never leaves the Mac.
    public var isLoopback: Bool {
        guard let host = host()?.trimmingCharacters(in: ["[", "]"]).lowercased() else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") { return true }
        if let address = IPv4Address(host) { return address.rawValue.first == 127 }
        return IPv6Address(host)?.isLoopback == true
    }

    /// Anything secret sent here could be read on the way. The app allows plain http, so this is checked in code.
    public var isUnsafeForSecrets: Bool { scheme?.lowercased() != "https" && !isLoopback }

    /// Has a user name or password in it that opening it could send in the clear.
    public var exposesPassword: Bool {
        let parts = URLComponents(url: self, resolvingAgainstBaseURL: true)
        return isUnsafeForSecrets && (parts?.user != nil || parts?.password != nil)
    }
}
