import CryptoKit
import Foundation
import Synchronization

/// Downloads one file, resuming a partial copy, and only puts it in place once its checksum matches.
struct Downloader: Sendable {
    /// Bytes free on the volume holding a folder, or nil if unknown.
    var freeSpace: @Sendable (URL) -> Int64? = { folder in
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
    var retryDelay: Duration = .seconds(1)
    /// Fetches the rest of a file. Replaced in tests.
    var transfer: @Sendable (RemoteFile, URL, Int64, @escaping @Sendable (Int64) -> Void) async throws -> Void = {
        try await Transfer.run($0, partial: $1, offset: $2, progress: $3)
    }
    private static let offline: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .timedOut]

    static func partialURL(for destination: URL) -> URL { destination.appendingPathExtension("partial") }

    /// Throws unless there is room for `bytes` more with `reserve` left over.
    func checkSpace(for bytes: Int64, in folder: URL, reserve: Int64) throws {
        guard let free = freeSpace(folder), free < bytes + reserve else { return }
        let needed = (bytes + reserve - free).formatted(.byteCount(style: .file))
        throw EngineError("There is not enough disk space. Free up \(needed) and try again.")
    }

    /// `progress` receives the bytes on disk so far.
    func fetch(_ file: RemoteFile, to destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let partial = Self.partialURL(for: destination)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        var failures = 0, hasArrived = false
        while true {
            try Task.checkCancellation()
            var have = ModelScanner.bytes(partial)
            if have > file.bytes {
                try FileManager.default.removeItem(at: partial)
                have = 0
            }
            progress(have)
            if have == file.bytes, have > 0 { break }
            do {
                try await transfer(file, partial, have, progress)
                guard ModelScanner.bytes(partial) >= file.bytes else { throw URLError(.networkConnectionLost) }
            } catch let error as URLError where error.code != .cancelled {
                // Any progress earns a fresh set of retries, so long downloads survive a flaky connection.
                let isProgress = ModelScanner.bytes(partial) > have
                failures = isProgress ? 1 : failures + 1
                hasArrived = hasArrived || isProgress
                // A Mac that slept or changed networks gets about ten minutes to come back.
                guard failures < (hasArrived && Self.offline.contains(error.code) ? 60 : 4) else {
                    throw EngineError("The download was interrupted. Check your internet connection and try again; it will continue where it stopped.")
                }
                try await Task.sleep(for: retryDelay * min(failures, 10))
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            }
        }

        guard try Self.sha256(of: partial) == file.sha256 else {
            try? FileManager.default.removeItem(at: partial)
            throw EngineError("The downloaded file did not match its published checksum, so it was discarded. Try again.")
        }
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: partial, to: destination)
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty else { return false }
            hash.update(data: chunk)
            return true
        }) { try Task.checkCancellation() }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One HTTP request whose body is appended to a file as it arrives.
private final class Transfer: NSObject, URLSessionDataDelegate, Sendable {
    private struct Storage {
        var handle: FileHandle?
        var written: Int64
        var error: (any Error)?
        var continuation: CheckedContinuation<Void, any Error>?
    }

    private let partial: URL
    private let offset: Int64
    private let expected: Int64
    private let progress: @Sendable (Int64) -> Void
    private let storage: Mutex<Storage>

    private init(partial: URL, offset: Int64, expected: Int64, progress: @escaping @Sendable (Int64) -> Void) {
        self.partial = partial
        self.offset = offset
        self.expected = expected
        self.progress = progress
        storage = Mutex(Storage(written: offset))
    }

    static func run(_ file: RemoteFile, partial: URL, offset: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let transfer = Transfer(partial: partial, offset: offset, expected: file.bytes, progress: progress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: file.url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.storage.withLock { $0.continuation = continuation }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        do {
            try open(response)
            return .allow
        } catch {
            storage.withLock { $0.error = error }
            return .cancel
        }
    }

    private func open(_ response: URLResponse) throws {
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        var start = offset
        switch status {
        case 206:
            // A mismatched range would corrupt the file.
            guard http?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(offset)-") == true else { throw URLError(.badServerResponse) }
        case 200:
            start = 0
        case 416:
            try? FileManager.default.removeItem(at: partial)
            throw URLError(.badServerResponse)
        case 429, 500...599:
            throw URLError(.badServerResponse)
        default:
            throw EngineError("The download server refused the request (HTTP \(status)). Try again later.")
        }
        if !FileManager.default.fileExists(atPath: partial.path) {
            guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
                throw EngineError("ScholarLens could not write to \(partial.deletingLastPathComponent().path).")
            }
        }
        let handle = try FileHandle(forWritingTo: partial)
        try handle.truncate(atOffset: UInt64(start))
        try handle.seek(toOffset: UInt64(start))
        storage.withLock {
            $0.handle = handle
            $0.written = start
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let written: Int64? = storage.withLock {
            guard $0.error == nil, let handle = $0.handle else { return nil }
            do {
                guard $0.written + Int64(data.count) <= expected else {
                    throw EngineError("The download server sent a different file than expected. Try again later.")
                }
                try handle.write(contentsOf: data)
                $0.written += Int64(data.count)
                return $0.written
            } catch {
                $0.error = error
                return nil
            }
        }
        if let written { progress(written) } else { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, failure) = storage.withLock { state in
            defer { state.continuation = nil }
            try? state.handle?.close()
            return (state.continuation, state.error ?? error)
        }
        if let failure { continuation?.resume(throwing: failure) } else { continuation?.resume() }
    }
}
