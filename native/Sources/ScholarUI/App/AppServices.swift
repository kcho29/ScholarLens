import ScholarCore

/// The one place concrete services are chosen. Replace a stub here when its service lands.
public struct AppServices: Sendable {
    public var store: any LibraryStore
    public var secrets: any SecretStore
    public var extractor: any TextExtracting
    public var importer: any URLImporting
    public var chat: any ChatService
    public var engine: any ModelEngine
    public var tunnel: any TunnelService
    /// Searches the text of the library. nil leaves that out.
    public var index: LibraryIndex?

    public init(store: any LibraryStore, secrets: any SecretStore, extractor: any TextExtracting, importer: any URLImporting, chat: any ChatService, engine: any ModelEngine, tunnel: any TunnelService, index: LibraryIndex? = nil) {
        self.store = store
        self.secrets = secrets
        self.extractor = extractor
        self.importer = importer
        self.chat = chat
        self.engine = engine
        self.tunnel = tunnel
        self.index = index
    }

    public static func live() -> AppServices {
        let secrets = KeychainSecretStore()
        // Chat starts the engine on demand, so both must be the same instance.
        let engine = LlamaEngine()
        return AppServices(
            store: FileLibraryStore(),
            secrets: secrets,
            extractor: DocumentExtractor(readPresentation: { try PPTXParser().documentText(from: $0) }),
            importer: WebImporter(),
            chat: LiveChatService(engine: engine, secrets: secrets),
            engine: engine,
            tunnel: SSHTunnel(),
            index: LibraryIndex()
        )
    }
}
