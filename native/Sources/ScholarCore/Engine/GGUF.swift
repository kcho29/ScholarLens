import Foundation

/// The parts of a GGUF header needed to decide what a file is and how much memory it wants.
/// Format: https://github.com/ggml-org/ggml/blob/master/docs/gguf.md
struct GGUF: Sendable {
    enum Value: Sendable, Equatable {
        case number(Double)
        case bool(Bool)
        case string(String)
        case numbers([Double])
        /// Present, but too large to keep, such as the vocabulary.
        case omitted
    }

    struct Malformed: Error {}

    private(set) var metadata: [String: Value] = [:]
    /// Whether the file has numbered layers, and whether the first one is among them.
    private(set) var hasLayers = false
    private(set) var hasFirstLayer = false
    /// Bytes of tensors over 4 GiB. llama-server reads those from disk as needed instead of keeping them in memory.
    private(set) var lazyBytes: Int64 = 0

    init(contentsOf url: URL) throws {
        var reader = try Reader(url)
        defer { reader.close() }
        guard try reader.integer(UInt32.self) == 0x4655_4747 /* "GGUF" */ else { throw Malformed() }
        guard try (2...3).contains(reader.integer(UInt32.self)) else { throw Malformed() }
        let tensorCount = try reader.integer(UInt64.self)
        let metadataCount = try reader.integer(UInt64.self)
        guard tensorCount < 1_000_000, metadataCount < 100_000 else { throw Malformed() }

        for _ in 0..<metadataCount {
            let key = try reader.string()
            metadata[key] = try Self.value(&reader, type: reader.integer(UInt32.self))
        }

        var offsets: [UInt64] = []
        for _ in 0..<tensorCount {
            let name = try reader.string()
            if name.hasPrefix("blk.") { hasLayers = true }
            if name.hasPrefix("blk.0.") { hasFirstLayer = true }
            let dimensions = try reader.integer(UInt32.self)
            guard dimensions <= 8 else { throw Malformed() }
            try reader.skip(UInt64(dimensions) * 8 + 4)
            offsets.append(try reader.integer(UInt64.self))
        }
        offsets.sort()
        let ends = offsets.dropFirst() + [max(offsets.last ?? 0, reader.fileSize - reader.position)]
        for (start, end) in zip(offsets, ends) where end - start > 4 << 30 {
            lazyBytes += Int64(clamping: end - start)
        }
    }

    var architecture: String { string("general.architecture") ?? "" }

    func string(_ key: String) -> String? {
        if case .string(let value) = metadata[key] { value } else { nil }
    }

    func number(_ key: String) -> Double? {
        if case .number(let value) = metadata[key] { value } else { nil }
    }

    /// A setting of this model's architecture that is a single number.
    func hyperparameter(_ key: String) -> Double? { number("\(architecture).\(key)") }

    /// A setting that may be one number for all layers or one per layer.
    func hyperparameter(_ key: String, layer: Int) -> Double? {
        switch metadata["\(architecture).\(key)"] {
        case .number(let value): value
        case .numbers(let values): values.indices.contains(layer) ? values[layer] : nil
        default: nil
        }
    }

    var isVisionProjector: Bool {
        // Older projector files have no such flag and are always for images.
        (architecture == "clip" || string("general.type") == "mmproj") && metadata["clip.has_vision_encoder"] != .bool(false)
    }

    /// False for embedding models, projectors, adapters, diffusion models and speculative-decoding drafts.
    var canChat: Bool {
        architecture != "clip"
            && ["model", nil].contains(string("general.type"))
            && (hyperparameter("pooling_type") ?? 0) == 0
            && metadata["\(architecture).attention.causal"] != .bool(false)
            && metadata["tokenizer.chat_template"] != nil
            // A draft has only the extra prediction layers, not the first one.
            && (!hasLayers || hasFirstLayer)
    }

    private static func value(_ reader: inout Reader, type: UInt32) throws -> Value {
        switch type {
        case 0: .number(Double(try reader.integer(UInt8.self)))
        case 1: .number(Double(try reader.integer(Int8.self)))
        case 2: .number(Double(try reader.integer(UInt16.self)))
        case 3: .number(Double(try reader.integer(Int16.self)))
        case 4: .number(Double(try reader.integer(UInt32.self)))
        case 5: .number(Double(try reader.integer(Int32.self)))
        case 6: .number(Double(Float(bitPattern: try reader.integer(UInt32.self))))
        case 7: .bool(try reader.integer(UInt8.self) != 0)
        case 8: .string(try reader.string())
        case 9: try array(&reader)
        case 10: .number(Double(try reader.integer(UInt64.self)))
        case 11: .number(Double(try reader.integer(Int64.self)))
        case 12: .number(Double(bitPattern: try reader.integer(UInt64.self)))
        default: throw Malformed()
        }
    }

    private static func array(_ reader: inout Reader) throws -> Value {
        let type = try reader.integer(UInt32.self)
        let count = try reader.integer(UInt64.self)
        guard count <= reader.fileSize else { throw Malformed() }
        if type == 8 {
            for _ in 0..<count { try reader.skip(reader.integer(UInt64.self)) }
            return .omitted
        }
        let widths: [UInt32: UInt64] = [0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8]
        guard let width = widths[type] else { throw Malformed() }
        guard count <= 4096 else {
            try reader.skip(count * width)
            return .omitted
        }
        return .numbers(try (0..<count).map { _ in
            switch try value(&reader, type: type) {
            case .number(let number): number
            case .bool(let flag): flag ? 1 : 0
            default: throw Malformed()
            }
        })
    }
}

/// Buffered, bounds-checked reads. Not memory-mapped: another app may be writing the file.
private struct Reader {
    private let handle: FileHandle
    private var buffer: [UInt8] = []
    private var cursor = 0
    private(set) var position: UInt64 = 0
    let fileSize: UInt64

    init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        fileSize = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
    }

    func close() { try? handle.close() }

    mutating func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let count = MemoryLayout<T>.size
        try fill(count)
        defer { advance(count) }
        return buffer.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: cursor, as: T.self)) }
    }

    mutating func string() throws -> String {
        let length = try integer(UInt64.self)
        guard length <= 16 << 20 else { throw GGUF.Malformed() }
        let count = Int(length)
        try fill(count)
        defer { advance(count) }
        return String(decoding: buffer[cursor..<cursor + count], as: UTF8.self)
    }

    mutating func skip(_ count: UInt64) throws {
        guard count <= fileSize - position else { throw GGUF.Malformed() }
        if count <= UInt64(buffer.count - cursor) {
            advance(Int(count))
        } else {
            position += count
            buffer = []
            cursor = 0
            try handle.seek(toOffset: position)
        }
    }

    private mutating func advance(_ count: Int) {
        cursor += count
        position += UInt64(count)
    }

    private mutating func fill(_ count: Int) throws {
        guard buffer.count - cursor < count else { return }
        guard UInt64(count) <= fileSize - position else { throw GGUF.Malformed() }
        buffer.removeFirst(cursor)
        cursor = 0
        while buffer.count < count {
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { throw GGUF.Malformed() }
            buffer.append(contentsOf: chunk)
        }
    }
}
