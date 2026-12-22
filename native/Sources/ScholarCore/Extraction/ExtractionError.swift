import Foundation

public enum ExtractionError: LocalizedError, Equatable {
    case missingFile, emptyFile, damagedPDF, lockedPDF, unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .missingFile: "The file for this document is missing. Remove it from the library and add it again."
        case .emptyFile: "This file is empty. Add a complete copy of it."
        case .damagedPDF: "This PDF is damaged and cannot be opened. Try downloading it again."
        case .lockedPDF: "This PDF needs a password. Save an unlocked copy from Preview, then add that copy."
        case .unreadable(let reason): "This document could not be read. \(reason)"
        }
    }
}
