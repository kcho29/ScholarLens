import Foundation
import Testing
@testable import ScholarCore

@Suite struct SSHTunnelTests {
    private struct Fixture {
        let folder: Sandbox, tunnel: SSHTunnel
        var settings = TunnelSettings()
        var pids: [pid_t] {
            let text = (try? String(contentsOf: folder.url.appending(path: "pids"), encoding: .utf8)) ?? ""
            return text.split(separator: "\n").compactMap { pid_t($0) }
        }
    }

    /// `body` runs with `port` set to the local port being forwarded.
    private func fixture(_ body: String, timeout: Duration = .seconds(15)) throws -> Fixture {
        let folder = try Sandbox()
        let script = """
        #!/usr/bin/python3 -I
        import os, socket, sys, time
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "pids"), "a") as f: f.write(f"{os.getpid()}\\n")
        port = int(sys.argv[sys.argv.index("-L") + 1].split(":")[1])
        def fail(text): sys.stderr.write(text + "\\n"); sys.exit(255)
        def listen():
            s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", port)); s.listen(); return s
        \(body)
        """
        let ssh = try folder.write(Data(script.utf8), to: "ssh", executable: true)
        var settings = TunnelSettings()
        settings.host = "lab.example"
        settings.user = "me"
        settings.localPort = try LocalPort.free()
        return .init(folder: folder, tunnel: SSHTunnel(.init(home: .init(root: folder.url), executable: ssh, timeout: timeout)), settings: settings)
    }

    private func state(_ tunnel: SSHTunnel) async -> TunnelState? {
        var states = tunnel.states().makeAsyncIterator()
        return await states.next()
    }

    @Test func connectsWhenThePortOpensAndDisconnects() async throws {
        let fixture = try fixture("time.sleep(0.4); s = listen(); time.sleep(120)")
        try await fixture.tunnel.connect(fixture.settings)
        #expect(await state(fixture.tunnel) == .connected(localPort: fixture.settings.localPort))
        #expect(LocalPort.isListening(fixture.settings.localPort))
        await fixture.tunnel.disconnect()
        #expect(await state(fixture.tunnel) == .disconnected)
        #expect(fixture.pids.count == 1 && fixture.pids.allSatisfy { !isAlive($0) })
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.url.appending(path: "Processes").path).isEmpty)
    }

    @Test func reconnectingReplacesTheOldConnection() async throws {
        let fixture = try fixture("s = listen(); time.sleep(120)")
        try await fixture.tunnel.connect(fixture.settings)
        try await fixture.tunnel.connect(fixture.settings)
        #expect(fixture.pids.count == 2)
        #expect(!isAlive(fixture.pids[0]) && isAlive(fixture.pids[1]))
        await fixture.tunnel.disconnect()
    }

    @Test func disconnectDuringConnectLeavesNothing() async throws {
        let fixture = try fixture("time.sleep(120)")
        let tunnel = fixture.tunnel, settings = fixture.settings
        let attempt = Task { try await tunnel.connect(settings) }
        #expect(await eventually { fixture.pids.count == 1 })
        await tunnel.disconnect()
        await #expect(throws: CancellationError.self) { try await attempt.value }
        #expect(await state(tunnel) == .disconnected)
        #expect(!isAlive(fixture.pids[0]))
    }

    @Test(arguments: [
        ("me@lab.example: Permission denied (publickey,password).", "cannot type passwords"),
        ("ssh: Could not resolve hostname lab.example: nodename nor servname provided, or not known", "No computer named"),
        ("ssh: connect to host lab.example port 22: Connection refused", "refused the connection"),
        ("ssh: connect to host lab.example port 22: Operation timed out", "could not be reached"),
        ("@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\nHost key verification failed.", "different identity"),
        ("something else entirely", "something else entirely"),
    ]) func explainsFailures(log: String, expected: String) async throws {
        let fixture = try fixture("fail(\(String(reflecting: log)))")
        let error = await #expect(throws: EngineError.self) { try await fixture.tunnel.connect(fixture.settings) }
        #expect(error?.message.contains(expected) == true, "\(error?.message ?? "")")
        #expect(await state(fixture.tunnel) == .failed(error?.message ?? ""))
    }

    @Test func reportsALostConnection() async throws {
        let fixture = try fixture("s = listen(); time.sleep(1); fail('channel 2: open failed: connect failed: Connection refused')")
        try await fixture.tunnel.connect(fixture.settings)
        #expect(await eventually {
            if case .failed(let message) = await state(fixture.tunnel) { message.contains("lost") } else { false }
        })
    }

    @Test func timesOutAndStopsSSH() async throws {
        let fixture = try fixture("time.sleep(120)", timeout: .seconds(1))
        await #expect(throws: EngineError.self) { try await fixture.tunnel.connect(fixture.settings) }
        #expect(fixture.pids.allSatisfy { !isAlive($0) })
    }

    @Test func aTakenLocalPortIsReportedWithoutStartingSSH() async throws {
        let first = try fixture("s = listen(); time.sleep(120)")
        try await first.tunnel.connect(first.settings)
        var second = try fixture("s = listen(); time.sleep(120)")
        second.settings.localPort = first.settings.localPort
        let error = await #expect(throws: EngineError.self) { try await second.tunnel.connect(second.settings) }
        #expect(error?.message.contains("already in use") == true)
        #expect(second.pids.isEmpty)
        await first.tunnel.disconnect()
    }

    /// TUN-06: the address Settings fills in reaches the model through the tunnel.
    @Test func aQuestionGoesThroughTheTunnel() async throws {
        let fixture = try fixture(#"""
        s = listen()
        while True:
            c, _ = s.accept(); c.recv(65536)
            c.sendall(b'HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {"choices":[{"delta":{"content":"from afar"}}]}\n\ndata: [DONE]\n\n')
            c.close()
        """#)
        try await fixture.tunnel.connect(fixture.settings)
        let url = try #require(URL(string: "http://localhost:\(fixture.settings.localPort)/v1"))
        #expect(try await LiveChatService.test().answer(.endpoint(url)) == "from afar")
        await fixture.tunnel.disconnect()
    }

    @Test func argumentsAreSafe() throws {
        let folder = try Sandbox()
        try folder.write(Data(), to: ".ssh/lab")
        var settings = TunnelSettings()
        settings.host = "lab.example"
        settings.user = "me"
        settings.port = 2222
        // The suggested key is absent here, so ssh's own defaults apply.
        var arguments = try SSHTunnel.arguments(for: settings, home: folder.url)
        #expect(!arguments.contains("-i"))
        #expect(arguments.suffix(2) == ["--", "me@lab.example"])
        #expect(arguments.contains("127.0.0.1:8000:localhost:8000") && arguments.contains("2222"))
        for option in ["-N", "BatchMode=yes", "ExitOnForwardFailure=yes", "ServerAliveInterval=30", "ServerAliveCountMax=3", "StrictHostKeyChecking=accept-new"] { #expect(arguments.contains(option)) }
        settings.keyPath = "~/.ssh/lab"
        arguments = try SSHTunnel.arguments(for: settings, home: folder.url)
        #expect(arguments.contains(folder.url.path + "/.ssh/lab"))

        for change: (inout TunnelSettings) -> Void in [
            { $0.host = "-oProxyCommand=touch /tmp/x" }, { $0.user = "-F/tmp/x" }, { $0.host = "" }, { $0.user = " " },
            { $0.host = "a b" }, { $0.host = "a\nb" }, { $0.port = 0 }, { $0.localPort = 70000 }, { $0.keyPath = "~/.ssh/missing" },
        ] {
            var bad = settings
            change(&bad)
            #expect(throws: EngineError.self) { try SSHTunnel.arguments(for: bad, home: folder.url) }
        }
    }
}
