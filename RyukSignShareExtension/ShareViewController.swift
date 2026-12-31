import UIKit
import UniformTypeIdentifiers

/// "Import to Library" share extension.
///
/// Copies every shared file into the app-group inbox
/// (`SharedImports/` inside `group.ryuk2.anoxclan.com`) and then tries to
/// open WasmSign, which imports the inbox into the Library / Tweak Manager
/// on launch and on every foreground. If opening the host app is refused
/// by the system, the files still import next time WasmSign is opened —
/// nothing is lost.
final class ShareViewController: UIViewController {
    static let appGroup = "group.ryuk2.anoxclan.com"
    static let inboxFolder = "SharedImports"

    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var didStart = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let title = UILabel()
        title.text = "Import to Library"
        title.font = .preferredFont(forTextStyle: .headline)
        title.textAlignment = .center

        statusLabel.text = "Preparing…"
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0

        spinner.startAnimating()

        let stack = UIStackView(arrangedSubviews: [spinner, title, statusLabel])
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        Task { await importSharedFiles() }
    }

    private func importSharedFiles() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }

        guard !providers.isEmpty else {
            finish(message: "No files were shared.")
            return
        }

        guard let inbox = Self.inboxURL() else {
            finish(message: "Could not access the shared container. Open WasmSign once, then try again.")
            return
        }

        var imported = 0
        var failed: [String] = []

        for (index, provider) in providers.enumerated() {
            statusLabel.text = "Copying file \(index + 1) of \(providers.count)…"
            do {
                let name = try await copy(provider, into: inbox)
                imported += 1
                _ = name
            } catch {
                failed.append(provider.suggestedName ?? "file \(index + 1)")
            }
        }

        if imported == 0 {
            finish(message: "Import failed for: \(failed.joined(separator: ", "))")
            return
        }

        statusLabel.text = imported == 1
            ? "Saved. Opening WasmSign…"
            : "Saved \(imported) files. Opening WasmSign…"
        openHostApp()
        // Give the open attempt a moment, then dismiss either way. The
        // inbox is imported on launch/foreground even if opening fails.
        try? await Task.sleep(nanoseconds: 600_000_000)
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Copies one attachment into the inbox, preserving its filename.
    /// Handles file URLs (Files/Telegram/etc.) and raw data providers.
    private func copy(_ provider: NSItemProvider, into inbox: URL) async throws -> String {
        // Prefer a real file URL so large IPAs are copied, not loaded in RAM.
        let fileTypes = [
            "thewonderofyou.Feather.ipa",
            "com.apple.itunes.ipa",
            "thewonderofyou.Feather.tipa",
            "thewonderofyou.Feather.dylib",
            "thewonderofyou.Feather.deb",
            UTType.zip.identifier,
            UTType.data.identifier,
            UTType.item.identifier,
        ]
        for type in fileTypes where provider.hasItemConformingToTypeIdentifier(type) {
            if let name = try? await copyFileRepresentation(provider, type: type, into: inbox) {
                return name
            }
        }
        // Fallback: first registered type, loaded as data.
        guard let type = provider.registeredTypeIdentifiers.first else {
            throw NSError(domain: "RyukSignShare", code: 1)
        }
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? NSError(domain: "RyukSignShare", code: 2)) }
            }
        }
        var fallbackName = provider.suggestedName ?? "SharedFile"
        if (fallbackName as NSString).pathExtension.isEmpty,
           let ext = UTType(type)?.preferredFilenameExtension {
            fallbackName += ".\(ext)"
        }
        let name = uniqueName(fallbackName, in: inbox)
        try data.write(to: inbox.appendingPathComponent(name), options: .atomic)
        return name
    }

    private func copyFileRepresentation(_ provider: NSItemProvider, type: String, into inbox: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
                guard let self, let url else {
                    continuation.resume(throwing: error ?? NSError(domain: "RyukSignShare", code: 3))
                    return
                }
                // The provided URL is only valid inside this closure.
                let suggested = provider.suggestedName
                var base = (suggested?.isEmpty == false ? suggested! : url.lastPathComponent)
                // Routing is by extension (.dylib/.deb → Tweaks
                // Saved, IPA → Library): restore it when the
                // sharing app dropped it from the suggested name.
                if (base as NSString).pathExtension.isEmpty {
                    let known = [
                        "thewonderofyou.Feather.ipa": "ipa",
                        "com.apple.itunes.ipa": "ipa",
                        "thewonderofyou.Feather.tipa": "tipa",
                        "thewonderofyou.Feather.dylib": "dylib",
                        "thewonderofyou.Feather.deb": "deb",
                        UTType.zip.identifier: "zip",
                    ]
                    if let ext = known[type] ?? (url.pathExtension.isEmpty ? nil : url.pathExtension) {
                        base += ".\(ext)"
                    }
                }
                let name = self.uniqueName(base, in: inbox)
                do {
                    try FileManager.default.copyItem(at: url, to: inbox.appendingPathComponent(name))
                    continuation.resume(returning: name)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func uniqueName(_ name: String, in folder: URL) -> String {
        let fm = FileManager.default
        var candidate = name
        var counter = 1
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        while fm.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            counter += 1
            candidate = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
        }
        return candidate
    }

    static func inboxURL() -> URL? {
        guard let container = containerURL() else { return nil }
        let inbox = container.appendingPathComponent(inboxFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        return inbox
    }

    private func openHostApp() {
        guard let url = URL(string: "ryuksign://import-shared") else { return }
        // Share extensions cannot use extensionContext.open for the host
        // app; walk the responder chain to UIApplication instead.
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }

    private func finish(message: String) {
        spinner.stopAnimating()
        statusLabel.text = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// The group this signed copy was actually granted. The
    /// hardcoded group is only valid when the signing profile
    /// grants it; paid certificates grant their own group id and
    /// containerURL returns nil otherwise. Read the signed
    /// entitlements from our own executable and prefer the
    /// hardcoded group when present (existing data), matching
    /// the host app's choice exactly.
    static func containerURL() -> URL? {
        let granted = grantedAppGroups()
        let candidates = granted.contains(appGroup) ? [appGroup] : granted.sorted()
        for group in candidates {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return url
            }
        }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    private static func grantedAppGroups() -> [String] {
        guard let executable = Bundle.main.executableURL,
              let data = try? Data(contentsOf: executable, options: .mappedIfSafe)
        else { return [] }
        func u32(_ offset: Int, bigEndian: Bool) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            let b = [UInt8](data[offset..<offset + 4])
            return bigEndian
                ? UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
                : UInt32(b[3]) << 24 | UInt32(b[2]) << 16 | UInt32(b[1]) << 8 | UInt32(b[0])
        }
        // Thin arm64 Mach-O (what we ship); fat binaries not expected here.
        guard u32(0, bigEndian: false) == 0xfeedfacf,
              let ncmds = u32(16, bigEndian: false) else { return [] }
        var cmd = 32
        for _ in 0..<ncmds {
            guard let cmdId = u32(cmd, bigEndian: false),
                  let cmdSize = u32(cmd + 4, bigEndian: false), cmdSize >= 8 else { return [] }
            if cmdId == 0x1d, let off = u32(cmd + 8, bigEndian: false) {
                let sig = Int(off)
                guard u32(sig, bigEndian: true) == 0xfade0cc0,
                      let count = u32(sig + 8, bigEndian: true) else { return [] }
                for i in 0..<Int(count) {
                    let index = sig + 12 + i * 8
                    guard u32(index, bigEndian: true) == 5,
                          let blobOff = u32(index + 4, bigEndian: true) else { continue }
                    let blob = sig + Int(blobOff)
                    guard u32(blob, bigEndian: true) == 0xfade7171,
                          let length = u32(blob + 4, bigEndian: true), length > 8,
                          blob + Int(length) <= data.count else { return [] }
                    let plist = data.subdata(in: blob + 8..<blob + Int(length))
                    let dict = (try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil)) as? [String: Any]
                    return dict?["com.apple.security.application-groups"] as? [String] ?? []
                }
                return []
            }
            cmd += Int(cmdSize)
        }
        return []
    }
}
