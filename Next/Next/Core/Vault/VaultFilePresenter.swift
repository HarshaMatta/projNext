import Foundation

/// Registers a directory presenter for each loaded vault and filters callbacks to
/// the task ledgers currently reflected by the store.
nonisolated final class VaultFilePresenterManager: VaultFilePresentationManaging {
    private var presenter: VaultDirectoryPresenter?

    func present(
        ledgerURLs: Set<URL>,
        eventHandler: @escaping (VaultFilePresentationEvent) -> Void
    ) {
        let standardizedURLs = Set(ledgerURLs.map(\.standardizedFileURL))

        guard let rootURL = vaultRootURL(for: standardizedURLs) else {
            stopPresenting()
            return
        }

        if let presenter, presenter.presentedItemURL?.standardizedFileURL == rootURL {
            presenter.update(ledgerURLs: standardizedURLs, eventHandler: eventHandler)
            return
        }

        stopPresenting()
        let presenter = VaultDirectoryPresenter(
            rootURL: rootURL,
            ledgerURLs: standardizedURLs,
            eventHandler: eventHandler
        )
        self.presenter = presenter
        VaultFilePresenterRegistry.shared.register(presenter, forRootURL: rootURL)
        NSFileCoordinator.addFilePresenter(presenter)
    }

    func stopPresenting() {
        if let presenter {
            NSFileCoordinator.removeFilePresenter(presenter)
            VaultFilePresenterRegistry.shared.unregister(presenter)
        }
        presenter = nil
    }

    private func vaultRootURL(for ledgerURLs: Set<URL>) -> URL? {
        if let generalURL = ledgerURLs.first(where: { $0.lastPathComponent == "General.tasks.md" }) {
            return generalURL.deletingLastPathComponent().standardizedFileURL
        }
        guard var candidate = ledgerURLs.first?.deletingLastPathComponent().standardizedFileURL else {
            return nil
        }
        for url in ledgerURLs.dropFirst() {
            let path = url.standardizedFileURL.path
            while !path.hasPrefix(candidate.path + "/"), candidate.path != "/" {
                candidate.deleteLastPathComponent()
            }
        }
        return candidate
    }
}

/// Shared with SystemFileCoordinator so an app-owned coordinated write can exclude
/// the exact presenter that represents its ledger. Registry access is synchronized
/// because coordination happens on BackgroundVaultWorker's queue.
nonisolated final class VaultFilePresenterRegistry: @unchecked Sendable {
    static let shared = VaultFilePresenterRegistry()

    private let lock = NSLock()
    private var presenters: [URL: any NSFilePresenter] = [:]
    private var activeWriteScopes: [URL: Int] = [:]

    func register(_ presenter: any NSFilePresenter, forRootURL rootURL: URL) {
        lock.lock()
        presenters[rootURL.standardizedFileURL] = presenter
        lock.unlock()
    }

    func register(_ presenter: any NSFilePresenter, for url: URL) {
        register(presenter, forRootURL: url)
    }

    func unregister(_ presenter: any NSFilePresenter) {
        lock.lock()
        defer { lock.unlock() }
        let registeredRoots = presenters.compactMap { rootURL, registered in
            registered === presenter ? rootURL : nil
        }
        for rootURL in registeredRoots {
            presenters[rootURL] = nil
        }
    }

    func unregister(_ presenter: any NSFilePresenter, for url: URL) {
        unregister(presenter)
    }

    func presenter(for url: URL) -> (any NSFilePresenter)? {
        lock.lock()
        defer { lock.unlock() }
        let requestedPath = url.standardizedFileURL.path
        return presenters
            .filter { rootURL, _ in
                requestedPath == rootURL.path || requestedPath.hasPrefix(rootURL.path + "/")
            }
            .max { lhs, rhs in lhs.key.path.count < rhs.key.path.count }?
            .value
    }

    func beginAppWrite(at url: URL) {
        lock.lock()
        let standardizedURL = url.standardizedFileURL
        activeWriteScopes[standardizedURL, default: 0] += 1
        lock.unlock()
    }

    func endAppWrite(at url: URL) {
        lock.lock()
        let standardizedURL = url.standardizedFileURL
        if let count = activeWriteScopes[standardizedURL], count > 1 {
            activeWriteScopes[standardizedURL] = count - 1
        } else {
            activeWriteScopes[standardizedURL] = nil
        }
        lock.unlock()
    }

    func isAppWriteInFlight(for url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let path = url.standardizedFileURL.path
        return activeWriteScopes.keys.contains { scope in
            path == scope.path || path.hasPrefix(scope.path + "/")
        }
    }
}

nonisolated private final class VaultDirectoryPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    private let rootURL: URL
    private let stateLock = NSLock()
    private var ledgerURLs: Set<URL>
    private var eventHandler: (VaultFilePresentationEvent) -> Void
    let presentedItemOperationQueue: OperationQueue

    init(
        rootURL: URL,
        ledgerURLs: Set<URL>,
        eventHandler: @escaping (VaultFilePresentationEvent) -> Void
    ) {
        self.rootURL = rootURL.standardizedFileURL
        self.ledgerURLs = ledgerURLs
        self.eventHandler = eventHandler
        presentedItemOperationQueue = OperationQueue()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
        presentedItemOperationQueue.name = "com.architecture.next.vault-directory-presenter"
        super.init()
    }

    var presentedItemURL: URL? { rootURL }

    func update(
        ledgerURLs: Set<URL>,
        eventHandler: @escaping (VaultFilePresentationEvent) -> Void
    ) {
        stateLock.lock()
        self.ledgerURLs = ledgerURLs
        self.eventHandler = eventHandler
        stateLock.unlock()
    }

    func presentedSubitemDidChange(at url: URL) {
        emit(.changed(url.standardizedFileURL), ifHandling: url)
    }

    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        let standardizedOldURL = oldURL.standardizedFileURL
        let standardizedNewURL = newURL.standardizedFileURL
        guard
            !VaultFilePresenterRegistry.shared.isAppWriteInFlight(for: standardizedOldURL),
            !VaultFilePresenterRegistry.shared.isAppWriteInFlight(for: standardizedNewURL)
        else { return }
        stateLock.lock()
        let shouldEmit = ledgerURLs.contains(standardizedOldURL) || ledgerURLs.contains(standardizedNewURL)
        let handler = eventHandler
        stateLock.unlock()
        guard shouldEmit else { return }
        handler(.moved(from: standardizedOldURL, to: standardizedNewURL))
    }

    func accommodatePresentedSubitemDeletion(
        at url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        emit(.deleted(url.standardizedFileURL), ifHandling: url)
        completionHandler(nil)
    }

    private func emit(_ event: VaultFilePresentationEvent, ifHandling url: URL) {
        guard !VaultFilePresenterRegistry.shared.isAppWriteInFlight(for: url) else { return }
        stateLock.lock()
        let shouldEmit = ledgerURLs.contains(url.standardizedFileURL)
        let handler = eventHandler
        stateLock.unlock()
        guard shouldEmit else { return }
        handler(event)
    }

    // Workspace mutations are persisted immediately. There is no separate dirty buffer
    // to flush before another writer receives access.
    func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        writer(nil)
    }

    func savePresentedItemChanges(completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
    }
}
