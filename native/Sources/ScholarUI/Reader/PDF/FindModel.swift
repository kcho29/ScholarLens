import Foundation
import Observation

/// Text that can be searched a few pages at a time.
protocol PageSearching: Sendable {
    func matches(of pattern: NSRegularExpression, in pages: ClosedRange<Int>) async -> [TextMatch]
}

extension PDFWorker: PageSearching {}

@MainActor @Observable
final class FindModel {
    var isPresented = false
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var matches: [TextMatch] = []
    private(set) var currentIndex: Int?
    private(set) var isSearching = false

    /// Called with each match that becomes current.
    @ObservationIgnored var onSelect: ((TextMatch) -> Void)?
    /// Called when the matches on these pages may have changed.
    @ObservationIgnored var onChange: (() -> Void)?

    /// Called when the reader closes the bar, before its field is gone.
    @ObservationIgnored var onClose: (() -> Void)?

    @ObservationIgnored private var worker: (any PageSearching)?
    @ObservationIgnored private var pageCount = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    var current: TextMatch? { currentIndex.map { matches[$0] } }

    var status: String {
        if query.allSatisfy(\.isWhitespace) { return "" }
        if let currentIndex { return "\(currentIndex + 1) of \(matches.count)" }
        return isSearching ? "Searching…" : "No matches"
    }

    func attach(worker: any PageSearching, pageCount: Int) {
        self.worker = worker
        self.pageCount = pageCount
        search()
    }

    func next() { step(by: 1) }
    func previous() { step(by: -1) }

    func close() {
        let wasPresented = isPresented
        isPresented = false
        query = ""
        if wasPresented { onClose?() }
    }

    /// Marks places for a moment, the first one as the current match, without opening the find bar.
    func pointOut(_ places: [TextMatch], for duration: Duration = .seconds(4)) {
        close()
        guard !places.isEmpty else { return }
        task?.cancel()
        matches = places
        select(0)
        onChange?()
        task = Task { [weak self] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { self?.search() }
        }
    }

    /// Matches are in page order, so this can stop early.
    func matches(on pages: ClosedRange<Int>) -> ArraySlice<TextMatch> {
        let start = firstIndex(atOrAfter: pages.lowerBound), end = firstIndex(atOrAfter: pages.upperBound + 1)
        return matches[start..<end]
    }

    /// For tests: waits for the running search.
    func finished() async { await task?.value }

    private func firstIndex(atOrAfter page: Int) -> Int {
        var low = 0, high = matches.count
        while low < high {
            let middle = (low + high) / 2
            if matches[middle].page < page { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func step(by offset: Int) {
        guard !matches.isEmpty else { return }
        let count = matches.count
        select(((currentIndex ?? (offset > 0 ? -1 : 0)) + offset + count) % count)
    }

    private func select(_ index: Int) {
        currentIndex = index
        onSelect?(matches[index])
    }

    private func search() {
        task?.cancel()
        task = nil
        matches = []
        currentIndex = nil
        isSearching = false
        onChange?()
        guard let worker, pageCount > 0, let pattern = FindPattern.make(query) else { return }
        isSearching = true
        let count = pageCount
        task = Task { [weak self] in
            // Small batches keep the first result quick and let thumbnails through.
            for start in stride(from: 1, through: count, by: 8) {
                let found = await worker.matches(of: pattern, in: start...min(start + 7, count))
                guard !Task.isCancelled, let self else { return }
                append(found)
            }
            self?.isSearching = false
        }
    }

    private func append(_ found: [TextMatch]) {
        guard !found.isEmpty else { return }
        matches.append(contentsOf: found)
        if currentIndex == nil { select(0) } else { onChange?() }
    }
}
