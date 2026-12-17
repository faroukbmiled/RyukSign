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
			let handler = AppFileHandler(file: ipa, download: download)
			
			do {
				try await handler.copy()
				try await handler.extract()
				try await handler.move()
				let app = try await handler.addToDatabase()
				try? await handler.clean()
				await MainActor.run {
					completion(.success(app))
				}
			} catch {
				try? await handler.clean()
				await MainActor.run {
					completion(.failure(error))
				}
			}
		}
	}
	
	static func signPackageFile(
		_ app: AppInfoPresentable,
		using options: Options,
		icon: UIImage?,
		certificate: CertificatePair?,
		escapeReview: EscapeScanGate.Review = .ask,
		completion: @escaping (Result<Signed, Error>) -> Void
	) {
		Task.detached {
			let log = SigningLog.shared
			log.reset()
			log.info(.localized("Preparing to sign %@", arguments: app.name ?? .localized("app")))

			let keepAlive = BackgroundTaskManager(
				taskName: "Signing",
				expirationTitle: .localized("Signing continuing"),
				expirationBody: .localized("The signing will continue when you reopen the app")
			)
			await MainActor.run { keepAlive.start() }
			defer { Task { @MainActor in keepAlive.stop() } }

			let handler = SigningHandler(app: app, options: options, escapeReview: escapeReview)
			handler.appCertificate = certificate
			handler.appIcon = icon

			do {
				try await handler.copy()
				try await handler.modify()
				try? await handler.clean()

				guard let signed = handler.signedApp else {
					throw SigningFileHandlerError.appNotFound
				}

				log.success(.localized("Signed successfully"))
				await MainActor.run {
					InstallHistory.shared.record(signed, .signed)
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
	
	static func movePairing(_ url: URL) {
		let fileManager = FileManager.default
		let dest = URL.documentsDirectory.appendingPathComponent("pairingFile.plist")
		
		try? fileManager.removeFileIfNeeded(at: dest)
		
		try? fileManager.copyItem(at: url, to: dest)
		
		HeartbeatManager.shared.start(true)
	}
	
	static func downloadSSLCertificates(completion: @escaping (Bool) -> Void) {
		let generator = UINotificationFeedbackGenerator()
		generator.prepare()

		_fetchSSLCertificates { success in
			if success { generator.notificationOccurred(.success) }
			completion(success)
		}
	}

	static func refreshSSLCertificatesIfStale() {
		DispatchQueue.global(qos: .utility).async {
			let checkedAt = UserDefaults.standard.object(forKey: _sslCheckedKey) as? Date ?? .distantPast
			let expiry = ServerInstaller.certificatePair().map { ServerInstaller.certificateExpiry($0.crt) } ?? .distantPast
			guard
				Date().timeIntervalSince(checkedAt) > 24 * 60 * 60
				|| expiry < Date().addingTimeInterval(14 * 24 * 60 * 60)
			else {
				return
			}

			_fetchSSLCertificates { success in
				if !success { FileLogger.error("SSL certificate refresh failed", category: "install") }
			}
		}
	}

	private static let _sslCheckedKey = "RyukSign.sslCheckedAt"

	private static func _fetchSSLCertificates(completion: @escaping (Bool) -> Void) {
		NBFetchService().fetch(from: "https://ryuksign-install.ryuksign.workers.dev/pack.json") { (result: Result<ServerView.ServerPackModel, Error>) in
			guard
				case .success(let pack) = result,
				ServerInstaller.certificateExpiry(pem: pack.cert) > Date()
			else {
				completion(false)
				return
			}

			do {
				let directory = FileManager.default.serverCertificates
				try FileManager.default.createDirectoryIfNeeded(at: directory)
				try pack.key
					.write(to: directory.appendingPathComponent("server.pem"), atomically: true, encoding: .utf8)
				try [pack.cert, pack.ca].joined(separator: "\n")
					.write(to: directory.appendingPathComponent("server.crt"), atomically: true, encoding: .utf8)
				try pack.info.domains.commonName
					.write(to: directory.appendingPathComponent("commonName.txt"), atomically: true, encoding: .utf8)
				UserDefaults.standard.set(Date(), forKey: _sslCheckedKey)
				completion(true)
			} catch {
				completion(false)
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
					Toast.error(.localized("Invalid URL"), duration: .sticky)
				}
			}
			competion(.failure(error))
			return
		}

		let userAgent = UserAgentSettings.validated(userAgent)
		let headers = userAgent.map { ["User-Agent": $0] } ?? UserAgentSettings.headers(forSource: nil)

		NBFetchService().fetch(from: url, headers: headers) { (result: Result<ASRepository, Error>) in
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
							Toast.error(.localized("Repository already added."), duration: .sticky)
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
				
				title = cert.nickname ?? decoded?.Name ?? .localized("Unknown")
				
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
					let repository: ASRepository? = await withCheckedContinuation { continuation in
						service.fetch(from: item.request, headers: item.headers) { (result: Result<ASRepository, Error>) in
							switch result {
							case .success(let repository):
								continuation.resume(returning: repository)
							case .failure(let error):
								Logger.misc.error("Failed to fetch \(item.url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
								continuation.resume(returning: nil)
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
