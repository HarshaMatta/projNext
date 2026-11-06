import Foundation
#if os(macOS)
import AppKit
#endif

@MainActor
final class BookmarkStorageService: BookmarkStoring {
    private let defaults: UserDefaults
    private let legacyDefaults: UserDefaults?
    private let storageKey: String
    private var activeScopedURL: URL?
    
    #if os(macOS)
    var alertPresenter: ((NSAlert) -> NSApplication.ModalResponse)?
    #endif

    init(
        defaults: UserDefaults? = nil,
        storageKey: String = "Next.vaultBookmarkData"
    ) {
        self.defaults = defaults ?? AppRuntimeEnvironment.bookmarkDefaults
        // An injected suite is an explicit storage boundary, not a hint to read/write the app user's preferences.
        self.legacyDefaults = defaults == nil && !AppRuntimeEnvironment.isHostedUnitTest ? .standard : nil
        self.storageKey = storageKey
    }

    deinit {
        activeScopedURL?.stopAccessingSecurityScopedResource()
    }

    func restoreBookmarkedVaultIfAvailable(
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling
    ) {
        guard let bookmarkData = defaults.data(forKey: storageKey) ?? legacyDefaults?.data(forKey: storageKey) else { return }

        do {
            var isStale = false
            let resolvedURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: bookmarkResolutionOptions,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )

            guard !isStale else {
                // Remove the stale bookmark so the next launch shows fresh onboarding
                defaults.removeObject(forKey: storageKey)
                state.emitBanner("Vault access expired. Please link the folder again.")
                presentReauthenticationAlert(state: state, isStale: true)
                return
            }

            startAccessingVault(at: resolvedURL, state: state)
            prepareVaultAndReload(at: resolvedURL, state: state, worker: worker, scheduler: scheduler, failureMessage: "Unable to restore linked vault")
        } catch {
            defaults.removeObject(forKey: storageKey)
            state.emitBanner("Unable to restore linked vault")
            presentReauthenticationAlert(state: state, isStale: false)
        }
    }

    private func presentReauthenticationAlert(state: WorkspaceStateApplying, isStale: Bool) {
        #if os(macOS)
        let isTesting = NSClassFromString("XCTestCase") != nil
        let alert = NSAlert()
        alert.messageText = isStale ? "Vault Access Expired" : "Unable to Restore Vault"
        alert.informativeText = isStale 
            ? "Please re-authenticate to restore access to your vault folder."
            : "Unable to restore access to your vault. Please authorize the folder again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Re-authenticate")
        alert.addButton(withTitle: "Cancel")
        
        let response: NSApplication.ModalResponse
        if let presenter = alertPresenter {
            response = presenter(alert)
        } else if !isTesting {
            response = alert.runModal()
        } else {
            response = .alertSecondButtonReturn
        }
        
        if response == .alertFirstButtonReturn {
            NotificationCenter.default.post(name: Notification.Name("next.mac.openVault"), object: nil)
        }
        #endif
    }

    func linkWorkspaceFolder(
        at url: URL,
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling
    ) {
        do {
            startAccessingVault(at: url, state: state)
            try persistBookmark(for: url)
            prepareVaultAndReload(at: url, state: state, worker: worker, scheduler: scheduler, failureMessage: "Unable to link selected folder")
        } catch {
            state.emitBanner("Unable to link selected folder")
        }
    }

    func stopAccessingActiveVault() {
        activeScopedURL?.stopAccessingSecurityScopedResource()
        activeScopedURL = nil
    }

    private func startAccessingVault(at url: URL, state: WorkspaceStateApplying) {
        stopAccessingActiveVault()
        _ = url.startAccessingSecurityScopedResource()
        activeScopedURL = url
        state.applyLinkedVault(rootURL: url)
    }

    private func persistBookmark(for url: URL) throws {
        let bookmarkData = try url.bookmarkData(
            options: bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(bookmarkData, forKey: storageKey)
        legacyDefaults?.set(bookmarkData, forKey: storageKey)
    }

    private func prepareVaultAndReload(
        at rootURL: URL,
        state: WorkspaceStateApplying,
        worker: any VaultWorkering,
        scheduler: any RolloverScheduling,
        failureMessage: String
    ) {
        Task(priority: .background) { @MainActor in
            do {
                try await worker.ensureVaultStructure(at: rootURL)
                guard state.currentRootFolderURL == rootURL else { return }
                state.reloadVaultContents()
                scheduler.schedule { [weak state] in
                    state?.reloadVaultContents()
                }
            } catch {
                state.emitBanner(failureMessage)
            }
        }
    }

    private var bookmarkCreationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        [.withSecurityScope]
        #else
        []
        #endif
    }

    private var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        [.withSecurityScope, .withoutUI]
        #else
        []
        #endif
    }
}
