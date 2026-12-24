//
//  WebManagerServer+Library.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit
import Vapor

private struct AppInfo: Content {
	let id: String
	let name: String
	let version: String
	let identifier: String
	let ts: Double
	var size: Int64 = 0
	let signed: Bool
	let offloaded: Bool
}

private struct TweakInfo: Content {
	let id: String
	let name: String
	let files: Int
	let added: String
	let ts: Double
	let size: Int64
}

private struct CertInfo: Content {
	let id: String
	let name: String
	let expiration: String
	let days: Int?
	let ts: Double
	let revoked: Bool
	let selected: Bool
}

private struct CertUpload: Content {
	var p12: File
	var provision: File
	var password: String
	var nickname: String?
}

private struct SignRequest: Content {
	let id: String
	let install: Bool
	let force: Bool
}

private struct HeldInfo: Content {
	struct Binary: Content {
		let name: String
		let findings: [String]
	}

	let binaries: [Binary]
}

// MARK: - Apps
extension WebManagerServer {
	func _configureApps(_ app: Application) {
		app.get("api", "apps") { _ async -> Response in
			var apps = await MainActor.run {
				Storage.shared.getAllApps().map { app in
					(directory: Storage.shared.getAppDirectory(for: app), info: AppInfo(
						id: app.uuid ?? "",
						name: app.name ?? String.localized("Unknown"),
						version: app.version ?? "",
						identifier: app.identifier ?? "",
						ts: app.date?.timeIntervalSince1970 ?? 0,
						signed: app.isSigned,
						offloaded: AppOffload.shared.contains(app)
					))
				}
			}
			for index in apps.indices {
				apps[index].info.size = apps[index].directory.map(FileManager.default.allocatedSize) ?? 0
			}
			return Self.json(apps.map(\.info))
		}

		app.get("api", "apps", ":id", "icon") { req async -> Response in
			let directory = await MainActor.run {
				Storage.shared.app(withUuid: req.parameters.get("id") ?? "").flatMap(Storage.shared.getAppDirectory)
			}
			guard let directory else { return Response(status: .notFound) }
			let icon = await Task.detached(priority: .userInitiated) {
				iconTest(directory)?.preparingThumbnail(of: CGSize(width: 120, height: 120))
			}.value
			return Self.png(icon)
		}

		app.get("api", "apps", "download") { req async -> Response in
			let apps = await MainActor.run {
				Self.queryIDs(req).compactMap(Storage.shared.app(withUuid:)).filter { !AppOffload.shared.contains($0) }.compactMap { app in
					Storage.shared.getAppDirectory(for: app).map { (directory: $0, name: "\(app.name ?? "App")_\(app.version ?? "").ipa") }
				}
			}
			let staging = FileManager.default.uniqueTemporaryDirectory("AppExport")
			do {
				try FileManager.default.createDirectoryIfNeeded(at: staging)
				let files = try await Task.detached(priority: .userInitiated) {
					try apps.map { app in
						let file = FileOperations.uniqueURL(staging.appendingPathComponent(FileOperations.sanitized(app.name) ?? "App.ipa"))
						try AppArchiver.archive(appDir: app.directory, to: file, compression: ArchiveHandler.compressionLevel)
						return file
					}
				}.value
				return await Self.download(req, files: files, named: "Apps") { try? FileManager.default.removeItem(at: staging) }
			} catch {
				try? FileManager.default.removeItem(at: staging)
				return Self.text(error.localizedDescription, .internalServerError)
			}
		}

		app.on(.POST, "api", "apps", "delete") { req async -> Response in
			let ids = Self.ids(req)
			await MainActor.run { Storage.shared.deleteApps(ids.compactMap(Storage.shared.app(withUuid:))) }
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "apps", "install") { req async -> Response in
			let ids = Self.ids(req)
			await MainActor.run {
				ids.compactMap(Storage.shared.app(withUuid:)).forEach { InstallQueue.shared.enqueue($0) }
			}
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "apps", "sign") { req async -> Response in
			guard let body = try? req.content.decode(SignRequest.self) else { return Response(status: .badRequest) }
			do {
				try await Self._sign(body)
				return Response(status: .noContent)
			} catch let held as EscapeScanGate.Held {
				let response = Self.json(HeldInfo(binaries: held.report.flagged.map { binary in
					.init(name: binary.name, findings: binary.findings.filter { !$0.rule.isWeak }.map(\.rule.title))
				}))
				response.status = .conflict
				return response
			} catch {
				return Self.text(error.localizedDescription, .badRequest)
			}
		}
	}

	@MainActor
	private static func _sign(_ request: SignRequest) async throws {
		guard let app = Storage.shared.app(withUuid: request.id) else { throw Abort(.notFound) }
		let deletesOriginal = !app.isSigned && OptionsManager.shared.options.post_deleteAppAfterSigned
		_ = try await AutoSignManager.shared.sign(app, installs: request.install, deletesOriginal: deletesOriginal, skipsEscapeScan: request.force).get()
	}
}

// MARK: - Tweaks
extension WebManagerServer {
	func _configureTweaks(_ app: Application) {
		app.get("api", "tweaks") { _ async -> Response in
			let infos = await MainActor.run {
				TweakManager.shared.tweaks.filter(\.isEnabled).map { tweak in
					TweakInfo(
						id: tweak.id.uuidString,
						name: tweak.name,
						files: tweak.activeVersion?.components.count ?? 0,
						added: Self.dateString(tweak.dateAdded),
						ts: tweak.dateAdded.timeIntervalSince1970,
						size: tweak.activeVersion.map { version in
							TweakManager.shared.fileURLs(forTweak: tweak.id, version: version)
								.reduce(0) { $0 + FileManager.default.allocatedSize(at: $1) }
						} ?? 0
					)
				}
			}
			return Self.json(infos)
		}

		app.get("api", "tweaks", "download") { req async -> Response in
			let ids = Set(Self.queryIDs(req))
			let files = await MainActor.run {
				TweakManager.shared.tweaks
					.filter { ids.contains($0.id.uuidString) }
					.compactMap { tweak in tweak.activeVersion.flatMap { TweakManager.shared.exportableURL(for: tweak, version: $0) } }
			}
			return await Self.download(req, files: files, named: "Tweaks")
		}

		app.on(.POST, "api", "tweaks", "delete") { req async -> Response in
			let ids = Self.ids(req).compactMap(UUID.init(uuidString:))
			await MainActor.run { TweakManager.shared.trashTweaks(Set(ids)) }
			return Response(status: .noContent)
		}
	}
}

// MARK: - Certificates
extension WebManagerServer {
	func _configureCertificates(_ app: Application) {
		app.get("api", "certs") { _ async -> Response in
			let infos = await MainActor.run {
				let selected = Storage.shared.selectedCertificate?.uuid
				return Storage.shared.getAllCertificates().map { cert in
					CertInfo(
						id: cert.uuid ?? "",
						name: cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? String.localized("Certificate"),
						expiration: Self.dateString(cert.expiration),
						days: cert.expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 },
						ts: cert.date?.timeIntervalSince1970 ?? 0,
						revoked: cert.revoked,
						selected: cert.uuid == selected
					)
				}
			}
			return Self.json(infos)
		}

		app.get("api", "certs", "download") { req async -> Response in
			let files = await MainActor.run {
				Self.queryIDs(req).compactMap { Storage.shared.certificate(for: $0) }.compactMap(CertificateExporter.makeZip)
			}
			return await Self.download(req, files: files, named: "Certificates")
		}

		app.on(.POST, "api", "certs", "select") { req async -> Response in
			guard let id = Self.ids(req).first, await MainActor.run(body: { Storage.shared.certificate(for: id) != nil }) else {
				return Response(status: .notFound)
			}
			UserDefaults.standard.set(id, forKey: Storage.selectedCertificateKey)
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "certs", "delete") { req async -> Response in
			let ids = Self.ids(req)
			await MainActor.run {
				ids.compactMap { Storage.shared.certificate(for: $0) }.forEach { Storage.shared.deleteCertificate(for: $0) }
			}
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "certs") { req async -> Response in
			guard let upload = try? req.content.decode(CertUpload.self) else { return Response(status: .badRequest) }
			return await Self.attempt { try await Self._import(upload) }
		}
	}

	private struct CertificateError: LocalizedError {
		var errorDescription: String? { .localized("Wrong password, or the files don't belong together.") }
	}

	private static func _import(_ upload: CertUpload) async throws {
		let directory = FileManager.default.uniqueTemporaryDirectory("CertUpload")
		let p12 = directory.appendingPathComponent("certificate.p12")
		let provision = directory.appendingPathComponent("certificate.mobileprovision")
		defer { try? FileManager.default.removeItem(at: directory) }

		try FileManager.default.createDirectoryIfNeeded(at: directory)
		try Data(buffer: upload.p12.data).write(to: p12)
		try Data(buffer: upload.provision.data).write(to: provision)

		guard FR.checkPasswordForCertificate(for: p12, with: upload.password, using: provision) else { throw CertificateError() }

		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			DispatchQueue.main.async {
				FR.handleCertificateFiles(p12URL: p12, provisionURL: provision, p12Password: upload.password, certificateName: upload.nickname ?? "") { error in
					if let error { continuation.resume(throwing: error) } else { continuation.resume() }
				}
			}
		}
	}
}
