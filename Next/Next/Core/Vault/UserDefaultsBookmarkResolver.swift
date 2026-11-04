import Foundation

nonisolated final class UserDefaultsBookmarkResolver: BookmarkResolving {
    private let defaults: UserDefaults
    private let legacyDefaults: UserDefaults?
    private let storageKey: String
    private let lock = NSLock()
    private var _cachedURL: URL?

    init(
        defaults: UserDefaults? = nil,
        storageKey: String = "Next.vaultBookmarkData"
    ) {
        self.defaults = defaults ?? AppRuntimeEnvironment.bookmarkDefaults
        self.legacyDefaults = defaults == nil && !AppRuntimeEnvironment.isHostedUnitTest ? .standard : nil
        self.storageKey = storageKey
    }

    func resolvedVaultURL() throws -> URL {
        // Return the cached URL if available (avoids repeated kernel-level bookmark resolution)
        lock.lock()
        let cached = _cachedURL
        lock.unlock()

        if let cached {
            // Re-validate that the cached bookmark hasn't gone stale since it was resolved.
            // This is inexpensive compared to full resolution and prevents silent failures.
            if let bookmarkData = defaults.data(forKey: storageKey) ?? legacyDefaults?.data(forKey: storageKey) {
                var isStale = false
                _ = try? URL(
                    resolvingBookmarkData: bookmarkData,
                    options: bookmarkResolutionOptions,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                if isStale {
                    lock.lock()
                    _cachedURL = nil
                    lock.unlock()
                    throw VaultBookmarkError.staleBookmark
                }
            }
            return cached
        }

        guard let bookmarkData = defaults.data(forKey: storageKey) ?? legacyDefaults?.data(forKey: storageKey) else {
            throw VaultBookmarkError.missingBookmark
        }

        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: bookmarkResolutionOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )

        guard !isStale else {
            throw VaultBookmarkError.staleBookmark
        }

        lock.lock()
        _cachedURL = url
        lock.unlock()

        return url
    }

    /// Call when the vault is re-linked so the next operation re-resolves from bookmark data.
    func invalidateCache() {
        lock.lock()
        _cachedURL = nil
        lock.unlock()
    }

    private var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        [.withSecurityScope, .withoutUI]
        #else
        []
        #endif
    }
}
