import Foundation

/// Registers one presenter per loaded task ledger so external changes identify the
/// exact file that must be re-parsed. The store owns this manager for the linked-vault lifetime.
final class VaultFilePresenterManager: VaultFilePresentationManaging {
    private var presenters: [URL: VaultFilePresenter] = [:]

    func present(
        ledgerURLs: Set<URL>,
        eventHandler: @escaping (VaultFilePresentationEvent) -> Void
    ) {
        let standardizedURLs = Set(ledgerURLs.map(\.standardizedFileURL))

        for (url, presenter) in presenters where !standardizedURLs.contains(url) {
            NSFileCoordinator.removeFilePresenter(presenter)
            VaultFilePresenterRegistry.shared.unregister(presenter, for: url)
            presenters[url] = nil
        }

        for url in standardizedURLs where presenters[url] == nil && FileManager.default.fileExists(atPath: url.path) {
            let presenter = VaultFilePresenter(url: url, eventHandler: eventHandler)
            presenters[url] = presenter
            VaultFilePresenterRegistry.shared.register(presenter, for: url)
            NSFileCoordinator.addFilePresenter(presenter)
        }
    }

    func stopPresenting() {
        for (url, presenter) in presenters {
            NSFileCoordinator.removeFilePresenter(presenter)
            VaultFilePresenterRegistry.shared.unregister(presenter, for: url)
        }
        presenters.removeAll()
    }
}

/// Shared with SystemFileCoordinator so an app-owned coordinated write can exclude
/// the exact presenter that represents its ledger. Registry access is synchronized
/// because coordination happens on BackgroundVaultWorker's queue.
nonisolated final class VaultFilePresenterRegistry: @unchecked Sendable {
    static let shared = VaultFilePresenterRegistry()

    private let lock = NSLock()
    private var presenters: [URL: any NSFilePresenter] = [:]

    func register(_ presenter: any NSFilePresenter, for url: URL) {
        lock.lock()
        presenters[url.standardizedFileURL] = presenter
        lock.unlock()
    }

    func unregister(_ presenter: any NSFilePresenter, for url: URL) {
        lock.lock()
        defer { lock.unlock() }
        let standardizedURL = url.standardizedFileURL
        guard let registered = presenters[standardizedURL], registered === presenter else { return }
        presenters[standardizedURL] = nil
    }

    func presenter(for url: URL) -> (any NSFilePresenter)? {
        lock.lock()
        defer { lock.unlock() }
        return presenters[url.standardizedFileURL]
    }
}

private final class VaultFilePresenter: NSObject, NSFilePresenter {
    private var itemURL: URL
    private let eventHandler: (VaultFilePresentationEvent) -> Void
    let presentedItemOperationQueue: OperationQueue

    init(url: URL, eventHandler: @escaping (VaultFilePresentationEvent) -> Void) {
        itemURL = url
        self.eventHandler = eventHandler
        presentedItemOperationQueue = OperationQueue()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
        presentedItemOperationQueue.name = "com.architecture.next.vault-file-presenter"
        super.init()
    }

    var presentedItemURL: URL? { itemURL }

    func presentedItemDidChange() {
        eventHandler(.changed(itemURL))
    }

    func presentedItemDidMove(to newURL: URL) {
        let previousURL = itemURL
        itemURL = newURL.standardizedFileURL
        eventHandler(.moved(from: previousURL, to: itemURL))
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
        eventHandler(.deleted(itemURL))
        completionHandler(nil)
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
