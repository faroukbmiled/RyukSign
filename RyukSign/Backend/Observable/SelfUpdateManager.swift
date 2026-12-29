//
//  SelfUpdateManager.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Combine
import CoreData
import UIKit
import IDeviceSwift
import NimbleExtensions
import OSLog
import UserNotifications

enum SelfUpdateMethod: Int {
	case server = 0
	case idevice = 1
}

struct SelfUpdateRelease: Identifiable, Equatable {
	let id: Int
	let tag: String
	let version: String
	let title: String
	let notes: String
	let publishedAt: Date?
	let downloadURL: URL?
	let releaseURL: URL?
	let isPrerelease: Bool
	let assetSize: Int64
	let isSemver: Bool

	enum Change {
		case update, reinstall, downgrade
	}

	var isBuild: Bool { tag.hasPrefix("build-") }

	var change: Change {
		if isBuild { return Change.update }
		return switch SelfUpdateManager.compare(version, Bundle.main.version) {
		case .orderedDescending: Change.update
		case .orderedSame: Change.reinstall
		case .orderedAscending: Change.downgrade
		}
	}
}

struct PostUpdateInfo: Identifiable, Equatable {
	let version: String
	let notes: String
	var id: String { version }
}

enum SelfUpdatePhase: Equatable {
	case idle
	case downloading(Double)
	case importing
	case signing
	case installing
	case done
	case signedReady
	case failed(String)
}

final class SelfUpdateManager: NSObject, ObservableObject {
	static let shared = SelfUpdateManager()

	@Published private(set) var latest: SelfUpdateRelease?
	@Published private(set) var latestSemver: SelfUpdateRelease?
	@Published private(set) var available: SelfUpdateRelease?
	@Published private(set) var isChecking = false
	@Published var phase: SelfUpdatePhase = .idle
	@Published var installProgress: Double = 0
	@Published var prompted: SelfUpdateRelease?
	@Published var postUpdate: PostUpdateInfo?

	private let _repo = "MustafaMohammed12/WasmSign"
	private let _perPage = 30

	private enum Keys {
		static let autoCheck = "Feather.selfUpdateAutoCheck"
		static let ignored = "Feather.selfUpdateIgnored"
		static let lastCheck = "Feather.selfUpdateLastCheck"
		static let method = "Feather.selfUpdateMethod"
		static let baselineTag = "RyukSign.selfUpdateBaselineTag"
		static let notifiedTag = "RyukSign.selfUpdateNotifiedTag"
		static let lastRunVersion = "wasm.selfUpdate.lastRunVersion"
		static let pendingVersion = "wasm.selfUpdate.pendingVersion"
		static let pendingNotes = "wasm.selfUpdate.pendingNotes"
		static let preDownload = "wasm.selfUpdate.preDownload"
	}

	private var _downloadContinuation: CheckedContinuation<URL, Error>?
	private var _progressHandler: ((Double) -> Void)?
	private var _flow: Task<Void, Never>?
	private var _isShown = false
	private var _downloadEntry: Download?
	private var _downloadTask: URLSessionDownloadTask?
	private var _lastSignedUpdate: Signed?
	private var _importedUpdate: AppInfoPresentable?
	private var _updatePackage: URL?
	private var _connectionTask: Task<Void, Error>?
	private var _preDownloadTask: Task<URL?, Never>?
	private var _preDownloadTag: String?

	private override init() {
		super.init()
		UserDefaults.standard.register(defaults: [Keys.autoCheck: true, Keys.method: SelfUpdateMethod.idevice.rawValue, Keys.preDownload: true])
	}

	// MARK: - Settings

	var isAutoCheckEnabled: Bool {
		get { UserDefaults.standard.bool(forKey: Keys.autoCheck) }
		set { UserDefaults.standard.set(newValue, forKey: Keys.autoCheck) }
	}

	/// Download the update IPA in the background as soon as an
	/// update is found, so tapping Update only signs/installs.
	/// On by default (user-approved); turning it off cancels any
	/// pre-download and deletes the file.
	var isPreDownloadEnabled: Bool {
		get { UserDefaults.standard.bool(forKey: Keys.preDownload) }
		set {
			UserDefaults.standard.set(newValue, forKey: Keys.preDownload)
			Task { @MainActor in if newValue { self.maybePreDownload() } else { self.cancelPreDownload() } }
		}
	}

	var ignoredVersions: Set<String> {
		Set(UserDefaults.standard.stringArray(forKey: Keys.ignored) ?? [])
	}

	func resolvedCertificate() -> CertificatePair? {
		Storage.shared.certificate(for: UserDefaults.standard.string(forKey: Storage.selfUpdateCertificateKey))
			?? Storage.shared.selectedCertificate
	}

	var method: SelfUpdateMethod {
		get {
			// Default is local iDevice; Server uses the built-in
			// local OTA server and needs no pairing file.
			SelfUpdateMethod(rawValue: UserDefaults.standard.integer(forKey: Keys.method)) ?? .idevice
		}
		set { UserDefaults.standard.set(newValue.rawValue, forKey: Keys.method); objectWillChange.send() }
	}

	/// Original Feather/RyukSign Server method: no external signing
	/// server exists. The update is signed on-device, then served by
	/// the app's built-in local OTA server (Fully Local TLS, or Semi
	/// Local with a hosted manifest) and iOS installs it from the
	/// itms-services prompt. The certificate never leaves the device.
	var isServerConfigured: Bool { true }

	var hasPairing: Bool {
		InstallConnection.current.isPaired
	}

	var canSelfInstall: Bool {
		switch method {
		case .server: return isServerConfigured
		case .idevice: return hasPairing
		}
	}

	func ignore(_ version: String) {
		if available?.version == version || available?.tag == version { Task { @MainActor in self.cancelPreDownload() } }
		var set = ignoredVersions
		set.insert(version)
		UserDefaults.standard.set(Array(set), forKey: Keys.ignored)
		recomputeAvailable()
	}

	func unignore(_ version: String) {
		var set = ignoredVersions
		set.remove(version)
		UserDefaults.standard.set(Array(set), forKey: Keys.ignored)
		recomputeAvailable()
	}

	// MARK: - Check

	@MainActor
	func checkOnLaunch() async {
		preparePostUpdateIfNeeded()
		guard isAutoCheckEnabled else { return }
		await check()
		if postUpdate == nil { prompted = available }
	}

	/// Watusi-style post-update card: first launch on a new version
	/// (not a fresh install) shows what changed, once.
	@MainActor
	func preparePostUpdateIfNeeded() {
		// Update files never live in the Library: sweep any copy
		// a previous version left behind (e.g. the process was
		// replaced before its own cleanup could run).
		purgeLibraryUpdateCopies()
		let defaults = UserDefaults.standard
		let current = Bundle.main.version
		guard let last = defaults.string(forKey: Keys.lastRunVersion) else {
			defaults.set(current, forKey: Keys.lastRunVersion)
			return
		}
		guard last != current, postUpdate == nil else { return }
		let notes = defaults.string(forKey: Keys.pendingVersion) == current
			? (defaults.string(forKey: Keys.pendingNotes) ?? "") : ""
		postUpdate = PostUpdateInfo(version: current, notes: notes)
	}

	func markPostUpdateSeen() {
		let defaults = UserDefaults.standard
		defaults.set(Bundle.main.version, forKey: Keys.lastRunVersion)
		defaults.removeObject(forKey: Keys.pendingVersion)
		defaults.removeObject(forKey: Keys.pendingNotes)
		postUpdate = nil
	}

	/// Delete this run's update files (downloaded import + signed
	/// copy + install package) from the Library and disk, right
	/// away. Records go first via Storage; files are removed
	/// synchronously here because the app may close for the
	/// update immediately after, before an async sweep could run.
	@MainActor
	func deleteUpdateFiles() {
		let apps: [AppInfoPresentable] = [_importedUpdate, _lastSignedUpdate].compactMap { $0 }
		let directories = apps.compactMap { Storage.shared.getUuidDirectory(for: $0) }
		_importedUpdate = nil
		_lastSignedUpdate = nil
		if !apps.isEmpty { Storage.shared.deleteApps(apps) }
		directories.forEach { try? FileManager.default.removeItem(at: $0) }
		if let package = _updatePackage {
			_updatePackage = nil
			// ArchiveHandler's FeatherInstall_<uuid> work directory.
			try? FileManager.default.removeItem(at: package.deletingLastPathComponent())
		}
		if !apps.isEmpty {
			FileLogger.log("Update files deleted from Library", category: "update")
		}
	}

	/// Any Library entry that is WasmSign itself is an update
	/// leftover; it is deleted on sight, never kept.
	@MainActor
	func purgeLibraryUpdateCopies() {
		guard let bundleId = Bundle.main.bundleIdentifier else { return }
		let tracked = Set([_importedUpdate?.uuid, _lastSignedUpdate?.uuid].compactMap { $0 })
		let leftovers = Storage.shared.getAllApps().filter {
			($0.identifier == bundleId || $0.originalIdentifier == bundleId)
				&& !tracked.contains($0.uuid ?? "")
		}
		guard !leftovers.isEmpty else { return }
		let directories = leftovers.compactMap { Storage.shared.getUuidDirectory(for: $0) }
		Storage.shared.deleteApps(leftovers)
		directories.forEach { try? FileManager.default.removeItem(at: $0) }
		FileLogger.log("Purged \(leftovers.count) leftover update cop\(leftovers.count == 1 ? "y" : "ies") from Library", category: "update")
	}

	/// Notification tap: refresh, then show the floating update card.
	@MainActor
	func promptFromNotification() async {
		await check()
		prompted = available ?? latest
	}

	/// Background wake: same fork-release check, but the local
	/// notification only fires when update notifications are enabled
	/// (the caller already gates on the background toggle).
	@MainActor
	func checkInBackground() async {
		guard isAutoCheckEnabled else { return }
		await check()
		guard let available, UpdateNotifications.isEnabled else { return }
		let defaults = UserDefaults.standard
		guard defaults.string(forKey: Keys.notifiedTag) != available.tag else { return }
		let content = UNMutableNotificationContent()
		content.title = .localized("WasmSign Update Available")
		let date = available.publishedAt?.formatted(date: .abbreviated, time: .shortened) ?? ""
		content.body = .localized("%@ is available (%@). Open WasmSign to update.", arguments: available.version, date)
		content.sound = .default
		NotificationRouter.configure(content, kind: .selfUpdate, route: .selfUpdate)
		// Only remember the tag after the post succeeds, so a
		// failed/unauthorized attempt can retry next wake.
		do {
			try await UNUserNotificationCenter.current().add(
				UNNotificationRequest(identifier: "ryuksign-update.\(available.tag)", content: content, trigger: nil))
			defaults.set(available.tag, forKey: Keys.notifiedTag)
		} catch {
			Logger.misc.error("Self-update notification failed: \(error.localizedDescription)")
		}
	}

	@MainActor
	func check() async {
		guard !isChecking else { return }
		isChecking = true
		defer { isChecking = false }

		do {
			let releases = try await fetchReleases(page: 1)
			latest = releases.first { $0.downloadURL != nil } ?? releases.first
			latestSemver = releases.first { $0.isSemver && !$0.isPrerelease }
			UserDefaults.standard.set(Date(), forKey: Keys.lastCheck)
			recomputeAvailable()
			maybePreDownload()
		} catch {
			Logger.misc.error("Self-update check failed: \(error.localizedDescription)")
		}
	}

	private func recomputeAvailable() {
		guard let candidate = latest, candidate.downloadURL != nil,
		      !ignoredVersions.contains(candidate.tag),
		      !ignoredVersions.contains(candidate.version)
		else { available = nil; return }

		if candidate.isBuild {
			// Fork builds are tagged build-YYYYMMDD-HHMM-<sha>, not
			// semver, so "newer" is decided by build identity/date.
			let defaults = UserDefaults.standard
			let embeddedCommit = Bundle.main.object(forInfoDictionaryKey: "RyukSignBuildCommit") as? String
			let embeddedDate = (Bundle.main.object(forInfoDictionaryKey: "RyukSignBuildDate") as? String)
				.flatMap(Self.parseBuildDate)
			if let embeddedCommit, !embeddedCommit.isEmpty,
			   candidate.tag.hasSuffix("-" + embeddedCommit) {
				defaults.set(candidate.tag, forKey: Keys.baselineTag)
				available = nil
				return
			}
			if let embeddedDate, let published = candidate.publishedAt {
				// Same-commit release is handled above; any other
				// release published after this build started is newer.
				available = published > embeddedDate ? candidate : nil
				return
			}
			// Builds installed before build identity was embedded:
			// seed the baseline once instead of false-prompting for
			// the build already installed; the next release prompts.
			guard let baseline = defaults.string(forKey: Keys.baselineTag) else {
				defaults.set(candidate.tag, forKey: Keys.baselineTag)
				available = nil
				return
			}
			available = candidate.tag > baseline ? candidate : nil
			return
		}

		guard Self.isSemver(Bundle.main.version) else { available = nil; return }
		let isNewer = SelfUpdateManager.compare(candidate.version, Bundle.main.version) == .orderedDescending
		available = isNewer ? candidate : nil
	}

	static func parseBuildDate(_ raw: String) -> Date? {
		let f = DateFormatter()
		f.locale = Locale(identifier: "en_US_POSIX")
		f.timeZone = TimeZone(secondsFromGMT: 0)
		f.dateFormat = "yyyyMMddHHmm"
		return f.date(from: raw)
	}

	// MARK: - Background pre-download

	private var _preDownloadDirectory: URL {
		FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("SelfUpdatePreDownload", isDirectory: true)
	}

	private func _preDownloadFile(for release: SelfUpdateRelease) -> URL {
		_preDownloadDirectory.appendingPathComponent("\(release.tag).ipa")
	}

	private func _isValidPreDownload(_ file: URL, for release: SelfUpdateRelease) -> Bool {
		guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
		      size.int64Value > 0 else { return false }
		return release.assetSize <= 0 || size.int64Value == release.assetSize
	}

	/// Start (or keep) the background download for the available
	/// update. The file lives in Caches, never in the Library,
	/// and is deleted after use, on ignore, or when superseded.
	@MainActor
	func maybePreDownload() {
		guard isPreDownloadEnabled, phase == .idle, let release = available, let url = release.downloadURL else {
			if available == nil { cancelPreDownload() }
			return
		}
		if _preDownloadTag == release.tag, _preDownloadTask != nil { return }
		let file = _preDownloadFile(for: release)
		if _isValidPreDownload(file, for: release) {
			_preDownloadTag = release.tag
			_preDownloadTask = Task { file }
			return
		}
		cancelPreDownload()
		_preDownloadTag = release.tag
		_preDownloadTask = Task { [weak self] in
			guard let self else { return nil }
			do {
				let downloaded = try await self.download(from: url)
				try Task.checkCancellation()
				try? FileManager.default.createDirectory(at: self._preDownloadDirectory, withIntermediateDirectories: true)
				try? FileManager.default.removeItem(at: file)
				try FileManager.default.moveItem(at: downloaded, to: file)
				guard self._isValidPreDownload(file, for: release) else {
					try? FileManager.default.removeItem(at: file)
					return nil
				}
				FileLogger.log("Update \(release.version) pre-downloaded in background", category: "update")
				return file
			} catch {
				FileLogger.log("Update pre-download stopped: \(Self.describe(error))", category: "update")
				return nil
			}
		}
	}

	@MainActor
	func cancelPreDownload() {
		_preDownloadTask?.cancel()
		_preDownloadTask = nil
		_preDownloadTag = nil
		try? FileManager.default.removeItem(at: _preDownloadDirectory)
	}

	/// Hand the pre-downloaded IPA to the update flow, waiting
	/// for an in-flight background download instead of starting
	/// a second one. Nil means download normally.
	@MainActor
	private func takePreDownloadedIPA(for release: SelfUpdateRelease) async -> URL? {
		guard isPreDownloadEnabled, _preDownloadTag == release.tag, let task = _preDownloadTask else { return nil }
		phase = .downloading(0)
		guard let file = await task.value, _isValidPreDownload(file, for: release) else {
			_preDownloadTask = nil
			_preDownloadTag = nil
			return nil
		}
		// Consumed: the flow deletes it after import/failure.
		_preDownloadTask = nil
		_preDownloadTag = nil
		phase = .downloading(1)
		return file
	}

	// MARK: - Releases fetch (paginated)

	func fetchReleases(page: Int) async throws -> [SelfUpdateRelease] {
		var comps = URLComponents(string: "https://api.github.com/repos/\(_repo)/releases")!
		comps.queryItems = [
			URLQueryItem(name: "per_page", value: String(_perPage)),
			URLQueryItem(name: "page", value: String(page))
		]
		var request = URLRequest(url: comps.url!, timeoutInterval: 20)
		request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		if let token = GitHubTokenStore.token {
			request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		}

		let (data, response) = try await URLSession.shared.data(for: request)
		guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
			throw NSError(domain: "SelfUpdate", code: (response as? HTTPURLResponse)?.statusCode ?? -1,
						  userInfo: [NSLocalizedDescriptionKey: String.localized("Couldn't reach GitHub releases.")])
		}

		let raw = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
		return raw.compactMap(Self.parse)
	}

	private static func parse(_ json: [String: Any]) -> SelfUpdateRelease? {
		guard
			let id = json["id"] as? Int,
			let tag = json["tag_name"] as? String
		else { return nil }

		let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
		guard version.first?.isNumber == true || tag.hasPrefix("build-") else { return nil }
		guard (json["draft"] as? Bool) != true else { return nil }

		let assets = json["assets"] as? [[String: Any]] ?? []
		// Prefer the current asset name; old releases (<= v5.7) shipped
		// RyukSign.ipa, so keep reading those, then any .ipa as fallback.
		let ipa = assets.first { ($0["name"] as? String) == "WasmSign.ipa" }
			?? assets.first { ($0["name"] as? String) == "RyukSign.ipa" }
			?? assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".ipa") == true }
		let downloadURL = (ipa?["browser_download_url"] as? String).flatMap(URL.init)
		let assetSize = (ipa?["size"] as? NSNumber)?.int64Value ?? 0

		var published: Date?
		if let str = json["published_at"] as? String {
			published = ISO8601DateFormatter().date(from: str)
		}

		return SelfUpdateRelease(
			id: id,
			tag: tag,
			version: version,
			title: (json["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tag,
			notes: (json["body"] as? String) ?? "",
			publishedAt: published,
			downloadURL: downloadURL,
			releaseURL: (json["html_url"] as? String).flatMap(URL.init),
			isPrerelease: (json["prerelease"] as? Bool) ?? false,
			assetSize: assetSize,
			isSemver: Self.isSemver(version)
		)
	}

	static func isSemver(_ version: String) -> Bool {
		version.range(of: #"^\d+(\.\d+)+$"#, options: .regularExpression) != nil
	}

	// MARK: - Version compare

	static func compare(_ a: String, _ b: String) -> ComparisonResult {
		func parts(_ s: String) -> [Int] {
			s.split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0) ?? 0 }
		}
		let l = parts(a), r = parts(b)
		for i in 0..<max(l.count, r.count) {
			let lv = i < l.count ? l[i] : 0
			let rv = i < r.count ? r[i] : 0
			if lv != rv { return lv < rv ? .orderedAscending : .orderedDescending }
		}
		return .orderedSame
	}

	// MARK: - Install

	/// One cancellable task per run, cancelling on sheet dismiss stops the poll republishing
	@MainActor
	func beginUpdate(to release: SelfUpdateRelease) {
		purgeLibraryUpdateCopies()
		UserDefaults.standard.set(release.version, forKey: Keys.pendingVersion)
		UserDefaults.standard.set(release.notes, forKey: Keys.pendingNotes)
		_flow?.cancel()
		_flow = Task { await performUpdate(to: release) }
	}

	/// Whether the sheet is up. Hiding it lets a running install finish
	@MainActor
	func setShown(_ isShown: Bool) {
		_isShown = isShown
		if !isShown, phase != .installing { endFlow() }
	}

	@MainActor
	private func _finish(_ result: SelfUpdatePhase) {
		if case .failed(let message) = result, !_isShown { Toast.error(message) }
		phase = _isShown ? result : .idle
	}

	@MainActor
	func endFlow() {
		_flow?.cancel()
		_flow = nil
		phase = .idle
		installProgress = 0
	}

	@MainActor
	func performUpdate(to release: SelfUpdateRelease) async {
		guard let certificate = resolvedCertificate() else {
			phase = .failed(String.localized("No signing certificate selected. Choose one in Update settings."))
			return
		}

		// Installation options stay exactly as set in Settings:
		// an update never rewrites the chosen installation method.

		installProgress = 0
		FileLogger.log("Update \(release.version) [\(method == .server ? "server" : "idevice")] cert=\(certificate.nickname ?? Storage.shared.getProvisionFileDecoded(for: certificate)?.Name ?? "?")", category: "update")

		let keepAlive = BackgroundTaskManager(
			taskName: "SelfUpdate",
			expirationTitle: .localized("Update continuing"),
			expirationBody: .localized("The update will continue when you reopen the app")
		)
		keepAlive.start()
		defer { keepAlive.stop() }

		do {
			if method == .server {
				do {
					let installed = try await installViaServer(release: release, certificate: certificate)
					guard !Task.isCancelled else { return }
					if installed { _finish(.done); return }
					throw NSError(domain: "SelfUpdate", code: -8, userInfo: [NSLocalizedDescriptionKey: String.localized("iOS didn't start the server install.")])
				} catch {
					// No silent method switch: the update uses the
					// method chosen in Settings or it stops. The
					// update files are deleted either way; a retry
					// downloads them again.
					FileLogger.error("Server update failed: \(Self.describe(error))", category: "update")
					throw error
				}
			} else {
				// Local flow: download (visible in Downloads) ->
				// sign with remembered certificate/settings -> install.
				// The import/signed copies are deleted as soon as
				// the install is handed off (or the flow stops);
				// they never stay in the Library.
				let installed = try await installLocally(release: release, fallbackCertificate: certificate)
				guard installed else { deleteUpdateFiles(); return }
				_finish(.done)
			}
		} catch {
			// Failed or cancelled: update files go immediately.
			deleteUpdateFiles()
			// Whoever cancelled already reset the phase, maybe for the next run
			guard !Task.isCancelled else { return }
			let isBlocked = method == .idevice ? await LoopbackVPN.isBlockedOnMobileData() : false
			let reason = isBlocked ? LoopbackVPN.mobileDataMessage : Self.describe(error)
			Logger.misc.error("Self-update failed: \(reason)")
			FileLogger.error("Failed: version=\(release.version) — \(reason)", category: "update")
			_finish(.failed(reason))
		}
	}

	/// IDeviceSwift errors hide their text behind no LocalizedError, so reflect out the real message.
	static func describe(_ error: Error) -> String {
		var message: String?
		var code: Int?
		for child in Mirror(reflecting: error).children {
			if child.label == "_message", let value = child.value as? String, !value.isEmpty { message = value }
			if child.label == "_code", let value = child.value as? Int32 { code = Int(value) }
		}
		guard let message else { return error.localizedDescription }
		if let code, code != 0, code != -7001 { return "\(message) (\(code))" }
		return message
	}

	@MainActor
	private func installViaServer(release: SelfUpdateRelease, certificate: CertificatePair) async throws -> Bool {
		// Replicates the original Feather Server install: sign
		// on-device, archive, serve manifest+payload from the
		// built-in local server, open the itms-services link and
		// let iOS prompt/install. No pairing file needed; the
		// signing certificate is never uploaded anywhere.
		let signed = try await prepareSignedUpdate(release: release, fallbackCertificate: certificate)
		phase = .installing
		let viewModel = InstallerStatusViewModel(isIdevice: false)
		let handler = ArchiveHandler(app: signed, viewModel: viewModel)
		try await handler.move()
		let package = try await handler.archive()
		_updatePackage = package
		try Task.checkCancellation()

		let server = try ServerInstaller(app: signed, viewModel: viewModel)
		server.packageUrl = package
		if let failure = server.startupError { throw failure }
		// Manifest hosting and the reachability self-check are
		// independent network waits; run them together instead
		// of one after the other.
		async let manifest: URL? = server.getServerMethod() == 1
			? ManifestService.resolve(for: signed, payload: server.payloadEndpoint)
			: nil
		async let checkFailure: Error? = server.selfCheck()
		server.manifestUrl = await manifest
		if let failure = await checkFailure { throw failure }
		try Task.checkCancellation()

		let link = server.getServerMethod() == 1 ? server.iTunesLinkExternal : server.iTunesLink
		guard let link, let url = URL(string: link) else {
			throw NSError(domain: "SelfUpdate", code: -6, userInfo: [NSLocalizedDescriptionKey: String.localized("Could not build the installation link, check your connection and try again.")])
		}
		FileLogger.log("Server update \(release.version): opening OTA install link", category: "update")
		guard await UIApplication.shared.open(url) else {
			// Fall back to the server's own redirect page.
			guard await UIApplication.shared.open(server.pageEndpoint) else { return false }
			return await pollInstallProgress(keepingAlive: server, viewModel: viewModel)
		}
		return await pollInstallProgress(keepingAlive: server, viewModel: viewModel)
	}

	/// False when the install never starts, like after a dismissed prompt.
	/// The payload is only fetched after the user taps Install on the
	/// iOS prompt, so a fully delivered payload means the install is
	/// handed off: close the app completely (foreground and background)
	/// so iOS replaces it instead of waiting on the running copy. The
	/// local server must stay alive until then — closing earlier would
	/// cut the download installd is pulling from it.
	@MainActor
	private func pollInstallProgress(keepingAlive server: ServerInstaller? = nil, viewModel: InstallerStatusViewModel? = nil) async -> Bool {
		_ = server // local OTA server must outlive the install prompt
		guard let bundleId = Bundle.main.bundleIdentifier else { return false }
		var started = false
		var deliveredAt: Date?
		let pollStart = Date()
		while Date().timeIntervalSince(pollStart) < 600 && !Task.isCancelled {
			let raw = UIApplication.installProgress(for: bundleId) ?? 0
			if raw > 0 { started = true }
			if deliveredAt == nil, (viewModel?.uploadProgress ?? 0) >= 1 {
				deliveredAt = Date()
				FileLogger.log("Update payload delivered to iOS, closing app so the update applies", category: "update")
			}
			_setInstallProgress(started ? min(1, max(0, (raw - 0.6) / 0.3)) : 0)
			// Short grace for installd to settle (or re-request a
			// range) before the process goes away for good.
			if let deliveredAt, Date().timeIntervalSince(deliveredAt) > 1 {
				_closeForUpdate()
				return true
			}
			if started && raw == 0 {
				_setInstallProgress(1)
				_closeForUpdate()
				return true
			}
			if !started && deliveredAt == nil && Date().timeIntervalSince(pollStart) > 40 { return false }
try? await Task.sleep(nanoseconds: 100_000_000)
		}
		return started
	}

	/// Terminate the process entirely so the updated copy is what
	/// launches next; iOS finishes the replacement on the home screen.
	@MainActor
	private func _closeForUpdate() {
		// Payload is already with iOS (delivered + grace, or the
		// iDevice install returned), so the Library copies and
		// package can go now, before the process closes.
		deleteUpdateFiles()
		UserDefaults.standard.synchronize()
		UIApplication.shared.suspend()
	}

	private func _setInstallProgress(_ value: Double) {
		if installProgress != value { installProgress = value }
	}

	/// Full in-app flow. Returns true when iOS installation was
	/// handed off. Without pairing there is nothing to hand off
	/// to, and the signed copy is not kept in the Library, so
	/// this fails honestly and the files are deleted.
	@MainActor
	private func installLocally(release: SelfUpdateRelease, fallbackCertificate: CertificatePair) async throws -> Bool {
		guard hasPairing else {
			throw NSError(domain: "SelfUpdate", code: -9, userInfo: [NSLocalizedDescriptionKey: String.localized("IDevice updates need a pairing file. Set it up in Installation settings, or switch the update method to Server, then try again.")])
		}
		// Bring the tunnel/connection up while the IPA downloads
		// and signs, instead of only starting it after packaging.
		_connectionTask = Task { try await Self._connectForInstall() }
		defer { _connectionTask = nil }
		let signed = try await prepareSignedUpdate(release: release, fallbackCertificate: fallbackCertificate)
		return try await installSignedViaIDevice(signed)
	}

	@MainActor
	private func prepareSignedUpdate(release: SelfUpdateRelease, fallbackCertificate: CertificatePair) async throws -> Signed {
		guard let url = release.downloadURL else {
			throw NSError(domain: "SelfUpdate", code: -1,
						  userInfo: [NSLocalizedDescriptionKey: String.localized("This release has no downloadable IPA.")])
		}

		if let preDownloaded = await takePreDownloadedIPA(for: release) {
			try Task.checkCancellation()
			return try await importAndSign(ipa: preDownloaded, release: release, fallbackCertificate: fallbackCertificate)
		}

		phase = .downloading(0)
		let entry = DownloadManager.shared.startExternalDownload(
			id: "selfupdate-\(release.tag)",
			fileName: "WasmSign-\(release.version).ipa",
			totalBytes: release.assetSize,
			pause: { [weak self] in self?._downloadTask?.suspend() },
			resume: { [weak self] in self?._downloadTask?.resume() },
			cancel: { [weak self] in self?.endFlow() }
		)
		_downloadEntry = entry
		let ipa: URL
		do {
			ipa = try await download(from: url)
		} catch {
			DownloadManager.shared.finishExternalDownload(entry, error: error)
			_downloadEntry = nil
			throw error
		}
		DownloadManager.shared.finishExternalDownload(entry, recordHistory: false)
		_downloadEntry = nil
		try Task.checkCancellation()

		return try await importAndSign(ipa: ipa, release: release, fallbackCertificate: fallbackCertificate)
	}

	@MainActor
	private func importAndSign(ipa: URL, release: SelfUpdateRelease, fallbackCertificate: CertificatePair) async throws -> Signed {
		// Import only as a signing step: the entry is tracked and
		// deleted with the signed copy as soon as the install is
		// handed off or the flow stops. It never stays in the
		// Library.
		phase = .importing
		let imported: AppInfoPresentable
		do {
			imported = try await withCheckedThrowingContinuation { (c: CheckedContinuation<AppInfoPresentable, Error>) in
				FR.handlePackageFile(ipa) { c.resume(with: $0) }
			}
		} catch {
			try? FileManager.default.removeItem(at: ipa)
			throw error
		}
		_importedUpdate = imported
		try? FileManager.default.removeItem(at: ipa)
		try Task.checkCancellation()

		// Remembered certificate/settings for RyukSign itself win over
		// the global selection, so the update installs in place.
		let store = LastSigningSettingsStore.shared
		let certificate = Storage.shared.certificate(for: store.certificateUUID(for: imported))
			?? fallbackCertificate
		var options: Options
		if let saved = store.settings(for: imported), saved.enabled {
			options = store.applicableOptions(from: saved)
		} else {
			options = OptionsManager.shared.options
		}
		options.appIdentifier = Bundle.main.bundleIdentifier
		options.appVersion = release.isBuild ? Bundle.main.version : release.version
		options.escapeScan = false
		options.removeExtensions = false
		// Identity must survive the update or iOS gives the new build a
		// fresh container and the Telegram session (and all app data)
		// appears wiped. FR.signPackageFile enforces this too.
		options.ppqProtection = .disabled
		options.keychainIsolation = false
		options.removeAppGroups = false

		phase = .signing
		let signed = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Signed, Error>) in
			FR.signPackageFile(imported, using: options, icon: nil, certificate: certificate) { result in
				c.resume(with: result)
			}
		}
		_lastSignedUpdate = signed
		store.save(options: options, certificateUUID: certificate.uuid, icon: nil, for: imported)
		try Task.checkCancellation()
		return signed
	}

	@MainActor
	private func installSignedViaIDevice(_ signed: Signed) async throws -> Bool {
		guard hasPairing else { return false }
		phase = .installing
		let viewModel = InstallerStatusViewModel(isIdevice: true)
		let progress = viewModel.objectWillChange
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?._setInstallProgress(viewModel.overallProgress) }
		defer { progress.cancel() }
		let handler = ArchiveHandler(app: signed, viewModel: viewModel)
		try await handler.move()
		let package = try await handler.archive()
		_updatePackage = package

		if let connection = _connectionTask {
			try await connection.value
		} else {
			try await Self._connectForInstall()
		}

		try await BuiltInTunnel.shared.keepingAwake {
			try await InstallationProxy(viewModel: viewModel).install(at: package, suspend: true)
		}
		// Installed over ourselves: close completely so the new
		// version is what opens next, not this running copy.
		FileLogger.log("Update installed via iDevice, closing app so the update applies", category: "update")
		_closeForUpdate()
		return true
	}

	private static func _connectForInstall() async throws {
		if InstallConnection.current == .direct {
			try await InstallConnection.connectDirectly()
		} else if LoopbackVPN.shouldAutoConnect, !(await LoopbackVPN.ensureConnected()) {
			throw NSError(domain: "SelfUpdate", code: -7, userInfo: [NSLocalizedDescriptionKey: LoopbackVPN.notConnectedMessage])
		}
	}

	// MARK: - Download

	private func download(from url: URL) async throws -> URL {
		let configuration = URLSessionConfiguration.default
		configuration.waitsForConnectivity = false
		configuration.timeoutIntervalForRequest = 30
		let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
		_progressHandler = { [weak self] progress in
			Task { @MainActor in
				// Per-chunk publishing re-rendered root/Home/
				// Settings at network rate; whole percents only.
				guard let self, case .downloading(let current) = self.phase else { return }
				if progress >= 1 || Int(progress * 100) != Int(current * 100) {
					self.phase = .downloading(progress)
				}
			}
		}
		// Created first, a session that was already cancelled can't make tasks
		let task = session.downloadTask(with: url)
		task.priority = URLSessionTask.highPriority
		_downloadTask = task
		return try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { continuation in
				_downloadContinuation = continuation
				task.resume()
			}
		} onCancel: {
			task.cancel()
		}
	}
}

extension SelfUpdateManager: URLSessionDownloadDelegate {
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
					didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
		guard totalBytesExpectedToWrite > 0 else { return }
		_progressHandler?(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
		if let entry = _downloadEntry {
			DownloadManager.shared.updateExternalProgress(entry, bytesDownloaded: totalBytesWritten, totalBytes: totalBytesExpectedToWrite)
		}
	}

	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		let dest = FileManager.default.temporaryDirectory
			.appendingPathComponent("SelfUpdate-\(downloadTask.taskIdentifier).ipa")
		try? FileManager.default.removeItem(at: dest)
		do {
			try FileManager.default.moveItem(at: location, to: dest)
			_downloadContinuation?.resume(returning: dest)
		} catch {
			_downloadContinuation?.resume(throwing: error)
		}
		_downloadContinuation = nil
		session.invalidateAndCancel()
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let error else { return }
		_downloadContinuation?.resume(throwing: error)
		_downloadContinuation = nil
		session.invalidateAndCancel()
	}
}

private extension Data {
	mutating func append(_ string: String) {
		append(Data(string.utf8))
	}
}
