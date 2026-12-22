import AppKit

/// Waits as long as a busy Mac needs, instead of a fixed time that is too short for it: until the events posted so far
/// have arrived, and the main thread has answered promptly several times in a row without anything changing.
@MainActor
enum Settling {
    private static var arrived = 0
    private static var posted = 0
    private static let isWatching: Void = {
        _ = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined) { event in
            if event.data1 == 0x5E77 {
                let mark = event.data2
                MainActor.assumeIsolated { arrived = max(arrived, mark) }
            }
            return event
        }
    }()

    static func wait(atLeast seconds: Double, limit: Duration = .seconds(10), _ state: () -> [AnyHashable] = { [] }) async {
        _ = isWatching
        let clock = ContinuousClock(), start = clock.now
        posted += 1
        let mark = posted
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0x5E77, data2: mark) {
            NSApp.postEvent(event, atStart: false)
        }
        try? await Task.sleep(for: .seconds(seconds))
        var calm = 0, last = state()
        while calm < 4, clock.now - start < limit {
            let round = clock.now
            try? await Task.sleep(for: .milliseconds(15))
            let now = state()
            calm = arrived >= mark && now == last && clock.now - round < .milliseconds(60) ? calm + 1 : 0
            last = now
        }
    }
}
