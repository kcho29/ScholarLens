import Foundation

/// Forwards a local port to a model server on another computer, using the system's ssh.
public actor SSHTunnel: TunnelService {
    struct Configuration: Sendable {
        var home = EngineHome.standard()
        var executable = URL(filePath: "/usr/bin/ssh")
        var environment = ProcessInfo.processInfo.environment
        var timeout: Duration = .seconds(25)
    }

    private nonisolated let configuration: Configuration
    private nonisolated let ledger: ProcessLedger
    private nonisolated let state = StateBroadcaster<TunnelState>(.disconnected)
    private nonisolated let recovery: Task<Void, Never>
    private var child: ChildProcess?
    private var stopping: Task<Void, Never>?
    /// Changes with every connect or disconnect, so an attempt that was replaced can tell.
    private var attempt = UUID()

    public init() { self.init(Configuration()) }

    init(_ configuration: Configuration) {
        self.configuration = configuration
        let ledger = ProcessLedger(directory: configuration.home.processes)
        self.ledger = ledger
        recovery = Task { await ledger.reapOrphans() }
    }

    public nonisolated func states() -> AsyncStream<TunnelState> { state.stream() }

    public func connect(_ settings: TunnelSettings) async throws {
        let id = UUID()
        attempt = id
        state.send(.connecting)
        do {
            await recovery.value
            await stopChild()
            try checkCurrent(id)
            let arguments = try Self.arguments(for: settings)
            guard LocalPort.isFree(settings.localPort) else { throw EngineError(Self.portInUse(settings.localPort)) }

            let folder = configuration.home.root.appending(path: "Tunnel", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let log = folder.appending(path: "ssh.log")
            let child = try ChildProcess.launch(configuration.executable, arguments: arguments, environment: configuration.environment, log: log)
            ledger.record(child.pid)
            self.child = child
            try await waitUntilForwarding(child, settings: settings, log: log)
            try checkCurrent(id)
            state.send(.connected(localPort: settings.localPort))
            Task { [weak self] in
                await child.waitForExit()
                await self?.exited(child, attempt: id, settings: settings, log: log)
            }
        } catch {
            // A newer connect or disconnect now owns the state and the process.
            guard attempt == id else { throw CancellationError() }
            await stopChild()
            guard attempt == id else { throw CancellationError() }
            state.send(error is CancellationError ? .disconnected : .failed(error.localizedDescription))
            throw error
        }
    }

    public func disconnect() async {
        let id = UUID()
        attempt = id
        await stopChild()
        if attempt == id { state.send(.disconnected) }
    }

    private func checkCurrent(_ id: UUID) throws {
        try Task.checkCancellation()
        guard attempt == id else { throw CancellationError() }
    }

    private func stopChild() async {
        if let child {
            self.child = nil
            let ledger = ledger
            stopping = Task {
                await child.terminate()
                ledger.clear(child.pid)
            }
        }
        // Even when another caller asked first, the port is free only once ssh is gone.
        await stopping?.value
    }

    private func exited(_ child: ChildProcess, attempt id: UUID, settings: TunnelSettings, log: URL) {
        ledger.clear(child.pid)
        guard attempt == id, self.child === child else { return }
        self.child = nil
        state.send(.failed(Self.explain(ServerLog.tail(log), settings: settings, fallback: "The connection to \(settings.host) was lost. Connect again.")))
    }

    /// ssh opens the local port only once it has signed in and the forward is set up.
    private func waitUntilForwarding(_ child: ChildProcess, settings: TunnelSettings, log: URL) async throws {
        let deadline = ContinuousClock.now + configuration.timeout
        while ContinuousClock.now < deadline {
            let isListening = LocalPort.isListening(settings.localPort)
            guard child.isRunning else {
                throw EngineError(Self.explain(ServerLog.tail(log), settings: settings, fallback: "The SSH connection to \(settings.host) closed before it was ready."))
            }
            if isListening { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw EngineError("\(settings.host) did not finish connecting in time. Check that it is on and reachable.")
    }

    static func arguments(for settings: TunnelSettings, home: URL = .homeDirectory) throws -> [String] {
        let host = settings.host.trimmingCharacters(in: .whitespaces)
        let user = settings.user.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !user.isEmpty else { throw EngineError("Enter a host and a user name for the SSH tunnel.") }
        let unsafe = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        // ssh would read a leading dash as an option.
        guard !host.hasPrefix("-"), !user.hasPrefix("-"), host.rangeOfCharacter(from: unsafe) == nil, user.rangeOfCharacter(from: unsafe) == nil, !host.contains("@") else {
            throw EngineError("The SSH host or user name is not valid.")
        }
        for (name, port) in [("SSH", settings.port), ("remote", settings.remotePort), ("local", settings.localPort)] where !(1...65535).contains(port) {
            throw EngineError("The \(name) port must be between 1 and 65535.")
        }

        var arguments = [
            "-N", "-T",
            "-L", "127.0.0.1:\(settings.localPort):localhost:\(settings.remotePort)",
            "-p", String(settings.port),
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=15",
            "-o", "ServerAliveInterval=30",
            "-o", "ServerAliveCountMax=3",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ExitOnForwardFailure=yes",
            // Sharing a connection would leave the forward running in a process we do not control.
            "-o", "ControlMaster=no", "-o", "ControlPath=none",
        ]
        let key = settings.keyPath.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            let path = key == "~" || key.hasPrefix("~/") ? home.path + key.dropFirst() : key
            if FileManager.default.isReadableFile(atPath: path) {
                arguments += ["-i", path]
            } else if key != TunnelSettings().keyPath {
                throw EngineError("The SSH key at \(key) could not be read. Check the path.")
            }
            // Without the suggested key, let ssh use its own defaults and the agent.
        }
        return arguments + ["--", "\(user)@\(host)"]
    }

    static func explain(_ log: String, settings: TunnelSettings, fallback: String) -> String {
        // While connected, ssh notes every question the remote server did not take. Those say nothing about the end.
        let log = log.split(whereSeparator: \.isNewline).filter { !$0.contains("open failed:") }.joined(separator: "\n")
        let text = log.lowercased(), host = settings.host
        func has(_ phrases: String...) -> Bool { phrases.contains { text.contains($0) } }
        if has("remote host identification has changed") {
            return "\(host) presented a different identity than last time, so the connection was refused. If you expected this, remove its old entry from ~/.ssh/known_hosts."
        }
        if has("host key verification failed") { return "The identity of \(host) could not be verified. Connect to it once in Terminal, then try again." }
        if has("unprotected private key file") { return "Other people can read your SSH key file, so ssh will not use it. Run chmod 600 on it in Terminal." }
        if has("permission denied", "too many authentication failures") {
            return "\(host) refused the sign-in for \(settings.user). ScholarLens cannot type passwords: use a key the server accepts, and add it to your SSH agent if it has a passphrase."
        }
        if has("could not resolve hostname") { return "No computer named \(host) was found. Check the host name." }
        if has("address already in use", "cannot listen to port", "could not request local forwarding") { return portInUse(settings.localPort) }
        if has("connection refused") { return "\(host) refused the connection on port \(settings.port). Check the SSH port and that remote login is on." }
        if has("timed out", "no route to host", "network is unreachable", "host is down") { return "\(host) could not be reached. Check that it is on and that you are on the right network." }
        let detail = log.split(whereSeparator: \.isNewline).last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return detail.isEmpty ? fallback : "\(fallback) SSH reported: \(detail.prefix(300))"
    }

    private static func portInUse(_ port: Int) -> String {
        "Port \(port) on this Mac is already in use. Choose a different local port."
    }
}
