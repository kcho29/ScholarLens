import Darwin
import Foundation
import Synchronization

/// A running helper program. Output goes to a file.
final class ChildProcess: Sendable {
    private struct Storage {
        var exitStatus: Int32?
        var waiters: [CheckedContinuation<Int32, Never>] = []
    }

    let pid: pid_t
    private let storage = Mutex(Storage())

    private init(pid: pid_t) { self.pid = pid }

    static func launch(_ executable: URL, arguments: [String], environment: [String: String], log: URL) throws -> ChildProcess {
        // Start afresh, so the log only describes this run.
        try? FileManager.default.removeItem(at: log)
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw EngineError("ScholarLens could not write to \(log.deletingLastPathComponent().path).")
        }
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output

        let exited = AsyncStream<Int32>.makeStream()
        process.terminationHandler = {
            exited.continuation.yield($0.terminationStatus)
            exited.continuation.finish()
        }
        try process.run()

        let child = ChildProcess(pid: process.processIdentifier)
        Task {
            for await status in exited.stream { child.finish(status) }
        }
        return child
    }

    var isRunning: Bool { storage.withLock { $0.exitStatus == nil } }

    @discardableResult
    func waitForExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            let status: Int32? = storage.withLock {
                if $0.exitStatus == nil { $0.waiters.append(continuation) }
                return $0.exitStatus
            }
            if let status { continuation.resume(returning: status) }
        }
    }

    /// Asks politely, then insists. Returns once the process is gone, even if the caller was cancelled.
    func terminate(grace: TimeInterval = 3) async {
        signal(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { self.signal(SIGKILL) }
        await waitForExit()
    }

    private func signal(_ number: Int32) {
        storage.withLock { if $0.exitStatus == nil { _ = kill(pid, number) } }
    }

    private func finish(_ status: Int32) {
        let waiters = storage.withLock { state in
            state.exitStatus = status
            defer { state.waiters = [] }
            return state.waiters
        }
        waiters.forEach { $0.resume(returning: status) }
    }
}

/// Records child processes on disk so ones left behind by a crash can be found and stopped.
struct ProcessLedger: Sendable {
    /// A pid alone may have been reused. A pid with its start time identifies one process.
    struct Entry: Codable, Equatable {
        var pid: pid_t
        var startSeconds: UInt64
        var startMicroseconds: UInt64
    }

    let directory: URL

    func record(_ pid: pid_t) {
        guard let entry = Self.running(pid)?.entry, let data = try? JSONEncoder().encode(entry) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(pid), options: .atomic)
    }

    func clear(_ pid: pid_t) { try? FileManager.default.removeItem(at: file(pid)) }

    /// Stops recorded processes whose parent has died. One that still has a parent belongs to
    /// another running copy of the app.
    func reapOrphans() async {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let entry = try? JSONDecoder().decode(Entry.self, from: data) else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            if let process = Self.running(entry.pid), process.entry == entry {
                guard process.parent == 1 else { continue }
                await stop(entry)
            }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func stop(_ entry: Entry) async {
        kill(entry.pid, SIGTERM)
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(100))
            if Self.running(entry.pid)?.entry != entry { return }
        }
        kill(entry.pid, SIGKILL)
    }

    private func file(_ pid: pid_t) -> URL { directory.appending(path: "\(pid).json") }

    static func running(_ pid: pid_t) -> (entry: Entry, parent: pid_t)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { return nil }
        return (Entry(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec), pid_t(info.pbi_ppid))
    }
}

enum LocalPort {
    /// A port nothing is listening on right now.
    static func free() throws -> Int {
        guard let port = bind(0) else { throw EngineError("No local network port is available.") }
        return port
    }

    /// Binding alone is not enough: it succeeds beside a program that listens on every address.
    static func isFree(_ port: Int) -> Bool { !isListening(port) && bind(port) != nil }

    /// Whether something accepts connections on the port.
    static func isListening(_ port: Int) -> Bool {
        withSocket(port) { Darwin.connect($0, $1, $2) == 0 } ?? false
    }

    private static func bind(_ port: Int) -> Int? {
        withSocket(port) { descriptor, address, length -> Int? in
            // Matches what servers do, so a port in TIME_WAIT does not look taken.
            var yes: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            guard Darwin.bind(descriptor, address, length) == 0 else { return nil }
            var bound = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let status = withUnsafeMutablePointer(to: &bound) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &size) }
            }
            return status == 0 ? Int(UInt16(bigEndian: bound.sin_port)) : nil
        } ?? nil
    }

    private static func withSocket<T>(_ port: Int, _ body: (Int32, UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        guard let port = UInt16(exactly: port) else { return nil }
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }
}
