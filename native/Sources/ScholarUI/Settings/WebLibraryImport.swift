import Foundation
import ScholarCore

/// The one place to connect `WebLibraryImporter`. Bring everything in `folder` into the library, reload
/// `app`, and return a sentence saying what arrived.
@MainActor func importWebLibrary(from folder: URL, into app: AppModel) async throws -> String {
    throw NotImplemented("Importing a web library")
}

/// Runs one import and remembers how it went.
@MainActor @Observable
final class WebLibraryImport {
    enum State: Equatable { case idle, importing, finished(String), failed(String) }

    private(set) var state: State = .idle
    @ObservationIgnored private let run: @MainActor (URL, AppModel) async throws -> String

    init(run: @escaping @MainActor (URL, AppModel) async throws -> String = importWebLibrary) { self.run = run }

    func start(_ picked: URL, into app: AppModel) async {
        guard state != .importing else { return }
        state = .importing
        guard let folder = await Task.detached(operation: { Self.libraryFolder(at: picked) }).value else {
            return state = .failed("“\(picked.lastPathComponent)” does not contain a web library. Choose the folder the web app ran from, or its .scholarlens-data folder.")
        }
        do {
            await app.flush()
            state = .finished(try await run(folder, app))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Accepts the data folder itself or the project folder around it.
    nonisolated static func libraryFolder(at url: URL) -> URL? {
        [url, url.appending(path: ".scholarlens-data")].first { folder in
            ["state.json", "documents.json"].contains { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
        }
    }
}
