import Foundation

/// Imports files handed over by the "Import to Library" share extension.
///
/// The extension copies shared files into `SharedImports/` in the app-group
/// container; this drains that inbox on launch and on every foreground:
/// IPA/TIPA (and app-wrapping ZIPs) go to the Library through the normal
/// archive pipeline (visible in Downloads), dylib/deb/framework/bundle and
/// tweak ZIPs go to the Tweak Manager. Each file is removed from the inbox
/// once handed off, so nothing imports twice.
enum SharedImportInbox {
    static let appGroup = "group.ryuk2.anoxclan.com"
    static let inboxFolder = "SharedImports"

    private static var isDraining = false

    @MainActor
    static func drain() {
        guard !isDraining else { return }
        isDraining = true
        // Scan + stage copies OFF main: listing the app-group
        // inbox and copying a shared IPA (hundreds of MB) on
        // the main actor froze resume whenever a file was
        // waiting. Only the handoff below runs on main.
        Task.detached(priority: .utility) {
            let staged = _stagePending()
            await MainActor.run {
                defer { isDraining = false }
                _handOff(staged)
            }
        }
    }

    /// Nonisolated: directory scan, staging copies and zip
    /// inspection only — no UI, no managers.
    private static func _stagePending()
        -> [(file: URL, staged: URL, staging: URL, wrapsApps: Bool)] {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return [] }
        let inbox = container.appendingPathComponent(inboxFolder, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: inbox, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )) ?? []
        let pending = files.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        var result: [(file: URL, staged: URL, staging: URL, wrapsApps: Bool)] = []
        for file in pending {
            // Stage into the app sandbox first: the archive pipeline and
            // tweak manager move/consume their input, and the app-group
            // copy must survive until the handoff is accepted.
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("SharedImport_\(UUID().uuidString)", isDirectory: true)
            let staged = staging.appendingPathComponent(file.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: file, to: staged)
            } catch {
                continue // leave in inbox, retry next foreground
            }
            let wraps = file.pathExtension.lowercased() == "zip"
                && ZipListing.wrapsApps(staged)
            result.append((file, staged, staging, wraps))
        }
        return result
    }

    @MainActor
    private static func _handOff(
        _ items: [(file: URL, staged: URL, staging: URL, wrapsApps: Bool)]) {
        var apps = 0
        var tweaks = 0
        for item in items {
            let file = item.file
            let staged = item.staged
            let staging = item.staging
            let ext = file.pathExtension.lowercased()
            switch ext {
            case "ipa", "tipa":
                _ = DownloadManager.shared.startArchive(
                    from: staged,
                    id: "FeatherManualDownload_\(UUID().uuidString)"
                ) { error in
                    if let error {
                        UIAlertController.showErrorWithCopy(
                            title: .localized("Import Failed"),
                            message: error.localizedDescription
                        )
                    }
                }
                apps += 1
                try? FileManager.default.removeItem(at: file)
            case "zip" where item.wrapsApps:
                _ = DownloadManager.shared.startArchive(
                    from: staged,
                    id: "FeatherManualDownload_\(UUID().uuidString)"
                )
                apps += 1
                try? FileManager.default.removeItem(at: file)
            case "zip":
                Task {
                    if let result = try? await TweakExtractor.extract(fromZip: staged) {
                        await MainActor.run {
                            for candidate in result.candidates where !candidate.url.path.contains(".app/") {
                                _ = TweakManager.shared.addTweak(
                                    name: candidate.url.deletingPathExtension().lastPathComponent,
                                    from: candidate.url
                                )
                            }
                            try? FileManager.default.removeItem(at: result.workDir)
                            try? FileManager.default.removeItem(at: staging)
                        }
                    }
                }
                tweaks += 1
                try? FileManager.default.removeItem(at: file)
            case "dylib", "deb", "framework", "bundle":
                if TweakManager.shared.addTweak(
                    name: staged.deletingPathExtension().lastPathComponent,
                    from: staged
                ) != nil {
                    tweaks += 1
                }
                try? FileManager.default.removeItem(at: staging)
                try? FileManager.default.removeItem(at: file)
            default:
                // Unknown type: keep it visible in Files instead of dropping
                // it silently — move to Documents and tell the user.
                if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let destination = documents.appendingPathComponent(file.lastPathComponent)
                    try? FileManager.default.removeItem(at: destination)
                    try? FileManager.default.moveItem(at: file, to: destination)
                } else {
                    try? FileManager.default.removeItem(at: file)
                }
                try? FileManager.default.removeItem(at: staging)
            }
        }

        if apps > 0 {
            TabSelectionObserver.shared.open(.library)
            Toast.success(
                apps == 1 ? String.localized("Importing to Library") : String.localized("Importing %lld apps to Library", arguments: apps),
                systemImage: "square.and.arrow.down.fill"
            )
        } else if tweaks > 0 {
            Toast.success(String.localized("Added to Tweak Manager"), systemImage: "wrench.and.screwdriver.fill")
        }
    }
}
