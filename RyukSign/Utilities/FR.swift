//
//  FR.swift
//  RyukSign
//
//  Created by samara on 22.04.2025.
//

import Foundation.NSURL
import UIKit.UIImage
import ZsignC
import NimbleJSON
import AltSourceKit
import IDeviceSwift
import OSLog

enum FR {
	static func handlePackageFile(
		_ ipa: URL,
		download: Download? = nil,
		completion: @escaping (Result<AppInfoPresentable, Error>) -> Void
	) {
		Task.detached {
			let result: Result<AppInfoPresentable, Error>
			do {
				let app = ZipListing.wrapsApps(ipa)
					? try await _importWrappedPackages(ipa, download: download)
					: try await _importPackage(ipa, download: download)
				result = .success(app)
			} catch {
				result = .failure(error)
			}
			await MainActor.run { completion(result) }
		}
	}

	private static func _importPackage(_ ipa: URL, download: Download?) async throws -> AppInfoPresentable {
		let handler = AppFileHandler(file: ipa, download: download)
		do {
			try await handler.copy()
			try await handler.extract()
			try await handler.move()
			let app = try await handler.addToDatabase()
			try? await handler.clean()
			return app
		} catch {
			try? await handler.clean()
			throw error
		}
	}

	/// Imports every app in the zip, the download follows the first one
	private static func _importWrappedPackages(_ zip: URL, download: Download?) async throws -> AppInfoPresentable {
		let fileManager = FileManager.default
		let workDir = fileManager.uniqueTemporaryDirectory("FeatherZipExtract")
		defer { try? fileManager.removeItem(at: workDir) }

		try fileManager.createDirectoryIfNeeded(at: workDir)
		try await AppArchiver.unzip(zip, to: workDir)

		var packages = (fileManager.enumerator(at: workDir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
			.filter(ZipListing.isApp)
			.sorted { $0.path < $1.path }
		guard !packages.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

		let app = try await _importPackage(packages.removeFirst(), download: download)
		for package in packages {
			do {
				_ = try await _importPackage(package, download: nil)
			} catch {
				FileLogger.error("import of \(package.lastPathComponent) failed: \(error.message)", category: "import")
			}
		}
		return app
	}
	
	static func signPackageFile(
		_ app: AppInfoPresentable,
		using options: Options,
		icon: UIImage?,
		certificate: CertificatePair?,
		escapeReview: EscapeScanGate.Review = .ask,
		completion: @escaping (Result<Signed, Error>) -> Void
	) {
		var options = options
		// Signing WasmSign itself must never change its identity: a new
		// bundle ID means a new app container, and keychain isolation /
		// app-group removal can orphan the Telegram session key. That
		// combination is what made updates demand a fresh Telegram
		// login. Pin every self-sign to the running app's identity.
		let ownIdentifiers: Set<String> = ["ryuk2.anoxclan.com", Bundle.main.bundleIdentifier ?? ""]
		let isSelf = ownIdentifiers.contains(app.originalIdentifier ?? "")
			|| ownIdentifiers.contains(app.identifier ?? "")
		if isSelf {
			options.appIdentifier = Bundle.main.bundleIdentifier
			options.ppqProtection = .disabled
			options.keychainIsolation = false
			options.removeAppGroups = false
			options.removeExtensions = false
			// Remembered settings from an older build renamed the app
			// to "Wasm" and replaced its icon with a blank placeholder,
			// which is what notifications then showed. Self-signing
			// always keeps the shipped name and icon.
			options.appName = "WasmSign"
			var overrides = options.infoPlistOverrideDict
			for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleIcons", "CFBundleIcons~ipad"] {
				overrides.removeValue(forKey: key)
			}
			options.infoPlistOverrideDict = overrides
			options.infoPlistRemovals = (options.infoPlistRemovals ?? []).filter {
				!["CFBundleName", "CFBundleDisplayName", "CFBundleIcons", "CFBundleIcons~ipad"].contains($0)
			}
		}
		Task.detached {
			let log = SigningLog.shared
			log.reset()
			log.info(String.localized("Preparing to sign %@", arguments: app.name ?? String.localized("app")))

			let keepAlive = BackgroundTaskManager(
				taskName: "Signing",
				expirationTitle: .localized("Signing continuing"),
				expirationBody: .localized("The signing will continue when you reopen the app")
			)
			await MainActor.run { keepAlive.start() }
			defer { Task { @MainActor in keepAlive.stop() } }

			let handler = SigningHandler(app: app, options: options, escapeReview: escapeReview)
			handler.appCertificate = certificate
			// Imported (unsigned) copies often have no originalIdentifier,
			// only identifier — checking originalIdentifier alone let the
			// remembered blank icon through and wiped the shipped icons.
			handler.appIcon = isSelf ? nil : icon

			do {
				try await handler.copy()
				try await handler.modify()
				try? await handler.clean()

				guard let signed = handler.signedApp else {
					throw SigningFileHandlerError.appNotFound
				}

				log.success(String.localized("Signed successfully"))
				await MainActor.run {
					// Whatever path signed it (manual, auto, batch), the
					// next update of this app preselects this certificate.
					LastSigningSettingsStore.shared.rememberCertificate(uuid: certificate?.uuid, for: app)
					InstallHistory.shared.record(signed, .signed)
					HeldApps.shared.remove(app.uuid)
					completion(.success(signed))
				}
			} catch {
				try? await handler.clean()
				log.error(error.localizedDescription)
				await MainActor.run {
					completion(.failure(error))
				}
			}
		}
	}
	
	static func handleCertificateFiles(
		p12URL: URL,
		provisionURL: URL,
		p12Password: String,
		certificateName: String = "",
		isDefault: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = CertificateFileHandler(
				key: p12URL,
				provision: provisionURL,
				password: p12Password,
				nickname: certificateName.isEmpty ? nil : certificateName,
				isDefault: isDefault
			)
			
			do {
				try await handler.copy()
				try await handler.addToDatabase()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func checkPasswordForCertificate(
		for key: URL,
		with password: String,
		using provision: URL
	) -> Bool {
		defer {
			password_check_fix_free(provision.path)
		}
		
		password_check_fix(provision.path)
		
		if (!p12_password_check(key.path, password)) {
			return false
		}
		
		return true
	}
	
	static func importPairing(_ url: URL) {
		do {
			let works = try HeartbeatManager.importPairing(Data(contentsOf: url))
			guard InstallConnection.current == .direct ? works.direct : works.vpn else {
				return Toast.error(String.localized("This pairing file doesn't work with this connection"))
			}
			HeartbeatManager.shared.start(true)
			Toast.success(String.localized("Pairing file imported"))
		} catch {
			Toast.error(error.localizedDescription)
		}
	}
	
	@MainActor
	static func importAppsFromFiles() {
		DocumentPicker.open([.ipa, .tipa, .zip], multiple: true, folder: .apps) { urls in
			for url in urls {
				DownloadManager.shared.startArchive(from: url, id: "FeatherManualDownload_\(UUID().uuidString)")
			}
		}
	}

	static func handleSource(
		_ urlString: String,
		showAlerts: Bool = true,
		userAgent: String? = nil,
		competion: @escaping (Result<String, Error>) -> Void
	) {
		guard let url = URL(string: urlString) else {
			let error = NSError(domain: "Feather", code: 0, userInfo: [NSLocalizedDescriptionKey: String.localized("Invalid URL")])
			if showAlerts {
				DispatchQueue.main.async {
					Toast.error(String.localized("Invalid URL"), duration: .sticky)
				}
			}
			competion(.failure(error))
			return
		}

		// GitHub repository URL -> source built from its Releases
		if let ref = GitHubSource.parse(url) {
			Task {
				do {
					let fetched = try await GitHubSource.fetchWithData(ref, token: GitHubTokenStore.token)
					let data = fetched.repository
					SourceCache.store(fetched.data, for: url)
					await MainActor.run {
						let id = data.id ?? url.absoluteString
						guard !Storage.shared.sourceExists(id) else {
							let error = NSError(domain: "Feather", code: 1, userInfo: [NSLocalizedDescriptionKey: String.localized("Repository already added.")])
							if showAlerts { Toast.error(String.localized("Repository already added."), duration: .sticky) }
							competion(.failure(error)); return
						}
						Storage.shared.addSource(url, repository: data, id: id) { _ in
							competion(.success(data.name ?? ref.slug))
						}
					}
				} catch {
					await MainActor.run {
						if showAlerts { Toast.error(error.localizedDescription, duration: .sticky) }
						competion(.failure(error))
					}
				}
			}
			return
		}

		let userAgent = UserAgentSettings.validated(userAgent)
		let headers = userAgent.map { ["User-Agent": $0] } ?? UserAgentSettings.headers(forSource: nil)

		NBFetchService().fetch(
			from: url, headers: headers,
			onResponseData: { data, etag, lastModified in
				// Cache on add: the first Home load then
				// paints this source instantly instead of
				// downloading its catalog a second time.
				Task.detached(priority: .utility) {
					SourceCache.store(data, for: RyukSignAPI.catalogURL(for: url), etag: etag, lastModified: lastModified)
				}
			}
		) { (result: Result<ASRepository, Error>) in
			DispatchQueue.main.async {
				switch result {
				case .success(let data):
					let id = data.id ?? url.absoluteString

					if !Storage.shared.sourceExists(id) {
						Storage.shared.addSource(url, repository: data, id: id) { _ in
							if let userAgent {
								UserAgentSettings.shared.setOverride(userAgent, for: id)
							}
							let sourceName = data.name ?? url.absoluteString
							competion(.success(sourceName))
						}
					} else {
						let error = NSError(domain: "Feather", code: 1, userInfo: [NSLocalizedDescriptionKey: String.localized("Repository already added.")])
						if showAlerts {
							Toast.error(String.localized("Repository already added."), duration: .sticky)
						}
						competion(.failure(error))
					}
				case .failure(let error):
					if showAlerts {
						Toast.error(error.localizedDescription, duration: .sticky)
					}
					competion(.failure(error))
				}
			}
		}
	}
	
	static func exportCertificateAndOpenUrl(using template: String) {
		// Helper that performs the export for a given certificate
		func performExport(for certificate: CertificatePair) {
			guard
				let certificateKeyFile = Storage.shared.getFile(.certificate, from: certificate),
				let certificateKeyFileData = try? Data(contentsOf: certificateKeyFile)
			else {
				return
			}
			
			let base64encodedCert = certificateKeyFileData.base64EncodedString()
			
			var allowedQueryParamAndKey = NSCharacterSet.urlQueryAllowed
			allowedQueryParamAndKey.remove(charactersIn: ";/?:@&=+$, ")
			
			guard let encodedCert = base64encodedCert.addingPercentEncoding(withAllowedCharacters: allowedQueryParamAndKey) else {
				return
			}
			
			let urlStr = template
				.replacingOccurrences(of: "$(BASE64_CERT)", with: encodedCert)
				.replacingOccurrences(of: "$(PASSWORD)", with: certificate.password ?? "")
			
			guard let callbackUrl = URL(string: urlStr) else {
				return
			}
			
			UIApplication.shared.open(callbackUrl)
		}
		
		let certificates = Storage.shared.getAllCertificates()
		guard !certificates.isEmpty else { return }
		
		DispatchQueue.main.async {
			var selectionActions: [UIAlertAction] = []
			
			for cert in certificates {
				var title: String
				let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
				
				title = cert.nickname ?? decoded?.Name ?? String.localized("Unknown")
				
				if let getTaskAllow = decoded?.Entitlements?["get-task-allow"]?.value as? Bool, getTaskAllow == true {
					title = "🐞 \(title)"
				}
				
				let selectAction = UIAlertAction(title: title, style: .default) { _ in
					performExport(for: cert)
				}
				selectionActions.append(selectAction)
			}
			
			UIAlertController.showAlertWithCancel(
				title: .localized("Export Certificate"),
				message: .localized("Do you want to export your certificate to an external app? That app will be able to sign apps using your certificate."),
				style: .alert,
				actions: selectionActions
			)
		}
	}

	/// Applies premium auth and catalog filtering to the sources that need it.
	static func fetchRepositories(from urls: [URL]) async -> [(url: URL, data: ASRepository)] {
		let requests: [(url: URL, request: URL, headers: [String: String])] = await MainActor.run {
			urls.map { ($0, RyukSignAPI.catalogURL(for: $0), RyukSignAPI.authHeaders(for: $0).merging(UserAgentSettings.headers(forSource: nil)) { $1 }) }
		}

		let service = NBFetchService()

		return await withTaskGroup(of: (URL, ASRepository?).self) { group in
			for item in requests {
				group.addTask {
					// Direct cache link: a fresh cached catalog
					// answers instantly (Add Sources used to
					// re-download every featured catalog on
					// every open); a stale one revalidates
					// conditionally and is the fallback when
					// the network fails — never wiped.
					let cached = SourceCache.data(for: item.request)
					let cachedRepo = cached.flatMap {
						try? JSONDecoder().decode(ASRepository.self, from: $0.data)
					}
					if let cached, let cachedRepo, !SourceCache.isStale(cached.date) {
						return (item.url, cachedRepo)
					}
					if let ref = GitHubSource.parse(item.url) {
						guard let fetched = try? await GitHubSource.fetchWithData(ref, token: GitHubTokenStore.token)
						else { return (item.url, cachedRepo) }
						let data = fetched.data
						Task.detached(priority: .utility) {
							SourceCache.store(data, for: item.request)
						}
						return (item.url, fetched.repository)
					}
					let validators = cachedRepo != nil
						? SourceCache.validators(for: item.request) : nil
					let repository: ASRepository? = await withCheckedContinuation { continuation in
						service.fetch(
							from: item.request, headers: item.headers,
							etag: validators?.etag,
							lastModified: validators?.lastModified,
							onResponseData: { data, etag, lastModified in
								Task.detached(priority: .utility) {
									SourceCache.store(data, for: item.request, etag: etag, lastModified: lastModified)
								}
							},
							onNotModified: { etag, lastModified in
								Task.detached(priority: .utility) {
									SourceCache.touch(for: item.request, etag: etag, lastModified: lastModified)
								}
							}
						) { (result: Result<ASRepository, Error>) in
							switch result {
							case .success(let repository):
								continuation.resume(returning: repository)
							case .failure(let error):
								if let fetchError = error as? NBFetchService.NBFetchServiceError,
								   case .notModified = fetchError {
									// Cached copy is current.
								} else {
									Logger.misc.error("Failed to fetch \(item.url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
								}
								continuation.resume(returning: cachedRepo)
							}
						}
					}
					return (item.url, repository)
				}
			}

			var results: [(url: URL, data: ASRepository)] = []
			for await (url, repository) in group {
				if let repository {
					results.append((url: url, data: repository))
				}
			}
			return results
		}
	}
}
