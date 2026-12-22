import Foundation

/// Reads text files whose encoding is not recorded. The web app assumed UTF-8 and garbled the rest.
public enum TextDecoder {
    public static func decode(_ data: Data, isHTML: Bool = false) -> String {
        if let text = decodeMarked(data) { return text }
        // Before UTF-8, which accepts the zero bytes.
        if let text = decodeUnmarkedUTF16(data) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        if isHTML, let encoding = declaredEncoding(in: data), let text = String(data: data, encoding: encoding) { return text }
        let lossy = String(decoding: data, as: UTF8.self)
        if isMostlyUTF8(lossy) { return lossy }

        var converted: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: [.allowLossyKey: false], convertedString: &converted, usedLossyConversion: nil)
        if encoding != 0, let converted { return converted as String }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) ?? lossy
    }

    private static func decodeMarked(_ data: Data) -> String? {
        let marks: [([UInt8], String.Encoding)] = [
            ([0xEF, 0xBB, 0xBF], .utf8),
            ([0xFF, 0xFE, 0, 0], .utf32LittleEndian), ([0, 0, 0xFE, 0xFF], .utf32BigEndian),
            ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian),
        ]
        for (mark, encoding) in marks where data.starts(with: mark) {
            if let text = String(data: data.dropFirst(mark.count), encoding: encoding) { return text }
        }
        return nil
    }

    /// Mostly Latin text saved as UTF-16 has a zero in every other byte.
    private static func decodeUnmarkedUTF16(_ data: Data) -> String? {
        let sample = Array(data.prefix(4096))
        guard sample.count >= 4 else { return nil }
        let zeros = sample.indices.filter { sample[$0] == 0 }
        let odd = zeros.count { $0 % 2 == 1 }
        guard zeros.count * 10 > sample.count * 3 else { return nil }
        if odd * 10 > zeros.count * 9 { return String(data: data, encoding: .utf16LittleEndian) }
        if odd * 10 < zeros.count { return String(data: data, encoding: .utf16BigEndian) }
        return nil
    }

    /// A UTF-8 file with a few damaged bytes, such as one cut off mid-character.
    private static func isMostlyUTF8(_ lossy: String) -> Bool {
        var damaged = 0, intact = 0
        for scalar in lossy.unicodeScalars where !scalar.isASCII {
            if scalar == "\u{FFFD}" { damaged += 1 } else { intact += 1 }
        }
        return damaged * 4 <= intact
    }

    private static func declaredEncoding(in data: Data) -> String.Encoding? {
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
        guard let name = head.firstMatch(of: #"charset\s*=\s*["']?\s*([A-Za-z0-9_:.-]+)"#, options: .caseInsensitive)?[1] else { return nil }
        let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard encoding != kCFStringEncodingInvalidId else { return nil }
        // Browsers read Latin-1 as Windows-1252.
        let cocoa = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
        return cocoa == .isoLatin1 ? .windowsCP1252 : cocoa
    }
}
