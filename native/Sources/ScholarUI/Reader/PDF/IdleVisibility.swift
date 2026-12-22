import AppKit
import Observation

/// Shows the full-screen controls while the pointer moves and hides them when it rests.
@MainActor @Observable
final class IdleVisibility {
    private(set) var isVisible = true
    /// Keeps the controls up while the pointer is on them.
    var isHeld = false { didSet { if isHeld != oldValue { isHeld ? stop() : show(for: moveDelay) } } }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false
    private let startDelay: Duration
    private let moveDelay: Duration
    private let staysVisible: @MainActor () -> Bool

    /// The web app's timings.
    init(startDelay: Duration = .milliseconds(2500), moveDelay: Duration = .seconds(10), staysVisible: @escaping @MainActor () -> Bool = IdleVisibility.isPointerOptional) {
        self.startDelay = startDelay
        self.moveDelay = moveDelay
        self.staysVisible = staysVisible
    }

    /// Without a pointer to move, nothing would bring the controls back.
    static func isPointerOptional() -> Bool {
        NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled || NSApplication.shared.isFullKeyboardAccessEnabled
    }

    func start() {
        isRunning = true
        show(for: startDelay)
    }

    func finish() {
        isRunning = false
        stop()
    }

    func pointerMoved() {
        if isRunning && !isHeld { show(for: moveDelay) }
    }

    private func stop() {
        task?.cancel()
        if !isVisible { isVisible = true }
    }

    private func show(for delay: Duration) {
        stop()
        guard isRunning, !isHeld else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled, let self, !self.staysVisible() { self.isVisible = false }
        }
    }
}
