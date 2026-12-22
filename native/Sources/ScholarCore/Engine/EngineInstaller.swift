import Foundation

/// The llama.cpp build this version of the app was tested with.
struct EngineBuild: Sendable {
    var version: String
    var archive: RemoteFile

    static let pinned = EngineBuild(version: "b13598", archive: .init(
        url: URL(string: "https://github.com/ggml-org/llama.cpp/releases/download/b13598/llama-b13598-bin-macos-arm64.tar.gz")!,
        bytes: 17_895_294,
        sha256: "f01bef18b55019669e17deb988bbc14b56b5efb300d2a01c4774ded8579d39c6"
    ))
}

struct EngineInstaller: Sendable {
    let folder: URL
    let build: EngineBuild
    let downloader: Downloader

    private var installed: URL { folder.appending(path: build.version, directoryHint: .isDirectory) }
    var server: URL { installed.appending(path: "llama-server") }
    var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: server.path) }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        #if !arch(arm64)
        throw EngineError("The built-in engine needs a Mac with Apple silicon. Connect to a model server or Gemini in Settings instead.")
        #else
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // Unpacked, the build is about three times the size of the archive.
        try downloader.checkSpace(for: build.archive.bytes * 5, in: folder, reserve: 100 << 20)

        let archive = folder.appending(path: "\(build.version).tar.gz")
        let total = Double(max(build.archive.bytes, 1))
        try await downloader.fetch(build.archive, to: archive) { progress(min(Double($0) / total, 1) * 0.95) }
        defer { try? files.removeItem(at: archive) }

        // Unpack beside the final place, so moving it there is a single rename.
        let staging = folder.appending(path: "staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        try await run(URL(filePath: "/usr/bin/tar"), ["-xzf", archive.path, "-C", staging.path, "--no-same-owner"])
        try Self.checkLinks(in: staging)

        let candidates = [staging] + (try files.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil))
        guard let unpacked = candidates.first(where: { files.isExecutableFile(atPath: $0.appending(path: "llama-server").path) }) else {
            throw EngineError("The engine download did not contain a model server. Try again, or update ScholarLens.")
        }
        // Proves this Mac can run it before anything depends on it.
        try await run(unpacked.appending(path: "llama-server"), ["--version"])
        try Task.checkCancellation()

        if files.fileExists(atPath: installed.path) { try files.removeItem(at: installed) }
        try files.moveItem(at: unpacked, to: installed)
        removeOldBuilds()
        progress(1)
        #endif
    }

    private func run(_ executable: URL, _ arguments: [String]) async throws {
        let log = folder.appending(path: "install.log")
        let child = try ChildProcess.launch(executable, arguments: arguments, environment: ["PATH": "/usr/bin:/bin"], log: log)
        let watchdog = Task {
            try await Task.sleep(for: .seconds(60))
            await child.terminate()
        }
        defer { watchdog.cancel() }
        let status = await withTaskCancellationHandler { await child.waitForExit() } onCancel: { Task { await child.terminate() } }
        try Task.checkCancellation()
        guard status == 0 else {
            let detail = ServerLog.tail(log, bytes: 500).trimmingCharacters(in: .whitespacesAndNewlines)
            throw EngineError("The engine could not be installed. \(detail)")
        }
        try? FileManager.default.removeItem(at: log)
    }

    /// The archive's checksum is fixed, so this only guards against pinning a bad build.
    static func checkLinks(in root: URL) throws {
        let base = root.resolvingSymlinksInPath().path + "/"
        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) ?? .init() {
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true else { continue }
            guard url.resolvingSymlinksInPath().path.hasPrefix(base) else {
                throw EngineError("The engine download contained an unsafe link and was discarded.")
            }
        }
    }

    private func removeOldBuilds() {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent.wholeMatch(of: /b\d+/) != nil && entry.lastPathComponent != build.version {
            try? FileManager.default.removeItem(at: entry)
        }
    }
}
