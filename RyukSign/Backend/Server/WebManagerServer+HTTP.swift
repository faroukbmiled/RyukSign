//
//  WebManagerServer+HTTP.swift
//  RyukSign
//

import SwiftUI
import AltSourceKit
import Vapor

private struct StateInfo: Content {
	let counts: [String: Int]
	let revision: String
	let free: Int64
	let canSign: Bool
	let install: InstallInfo?
}

private struct InstallInfo: Content {
	let name: String
	let status: String
	let progress: Double
	let failed: Bool
	let done: Bool
	let needsDevice: Bool
	let waiting: Bool
}

struct WebItems: Content {
	let ids: [String]
}

extension WebManagerServer {
	func _configureHTTP(_ app: Application) {
		app.get { _ async -> Response in
			var headers = HTTPHeaders()
			headers.contentType = .html
			headers.replaceOrAdd(name: .cacheControl, value: "no-store")
			return Response(status: .ok, headers: headers, body: .init(string: await Self._page()))
		}

		app.get("icon.png") { _ async -> Response in
			Self.png(await MainActor.run { AppIconView.altImage(UIApplication.shared.alternateIconName) })
		}

		app.get("api", "state") { _ async -> Response in
			Self.json(await Self._state())
		}

		app.on(.POST, "upload", ":name", body: .stream) { [weak self] req -> EventLoopFuture<Response> in
			guard let self else {
				return req.eventLoop.makeSucceededFuture(Response(status: .internalServerError))
			}
			let name = self.sanitizedFilename(req.parameters.get("name") ?? "upload.bin")
			let destination = self.inbox.appendingPathComponent(name)
			return self.streamToFile(req, destination: destination, route: true, successStatus: .ok)
		}

		_configureApps(app)
		_configureTweaks(app)
		_configureCertificates(app)
		_configureSources(app)
		_configureDocuments(app)
	}

	@MainActor
	private static func _state() -> StateInfo {
		let storage = Storage.shared
		let apps = storage.getAllApps()
		let certificates = storage.getAllCertificates()
		let sources = storage.getSources()
		let tweaks = TweakManager.shared.tweaks.filter(\.isEnabled)

		var hasher = Hasher()
		apps.forEach { hasher.combine($0.uuid) }
		certificates.forEach { hasher.combine($0.uuid) }
		sources.forEach { hasher.combine($0.identifier) }
		tweaks.forEach { hasher.combine($0.id) }
		hasher.combine(storage.selectedCertificate?.uuid)
		hasher.combine(SourceCollections.shared.favoriteSources)
		hasher.combine(SourcesViewModel.shared.sources.count)

		return StateInfo(
			counts: ["apps": apps.count, "tweaks": tweaks.count, "certs": certificates.count, "sources": sources.count],
			revision: String(hasher.finalize()),
			free: FileManager.default.availableImportantCapacity(at: .documentsDirectory) ?? 0,
			canSign: AutoSignManager.canSign,
			install: _install()
		)
	}

	@MainActor
	private static func _install() -> InstallInfo? {
		let queue = InstallQueue.shared
		guard let name = queue.current?.base.name else { return nil }
		guard let installer = queue.installer else {
			return InstallInfo(name: name, status: .localized("Open RyukSign on your device to continue."), progress: 0, failed: false, done: false, needsDevice: true, waiting: true)
		}

		let model = installer.viewModel
		let awaitsPrompt: Bool = switch model.status {
		case .ready, .sendingManifest: !model.isIDevice
		default: false
		}
		return InstallInfo(
			name: name,
			status: installer.isAwaitingVPN ? LoopbackVPN.connectingTitle : awaitsPrompt ? .localized("Approve it on your device.") : model.failure?.message ?? model.statusLabel,
			progress: model.overallProgress,
			failed: model.isFailed,
			done: model.isCompleted && !model.isFailed,
			needsDevice: awaitsPrompt,
			waiting: !queue.upcoming.isEmpty
		)
	}

	// MARK: - Page

	private static let _template: String = {
		Bundle.main.url(forResource: "WebManager", withExtension: "html")
			.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "<h1>RyukSign</h1>"
	}()

	// One count per plural category, so the page can pick the form its language needs
	private static let _pluralSamples = [0, 1, 2, 3, 6, 11, 100]

	private static func _translations(of key: String) -> [String] {
		let format = String.localized(key)
		guard format.contains("%#@") else { return [format] }
		return _pluralSamples.map { count in
			String(format: format, locale: .current, count).replacingOccurrences(of: count.formatted(), with: "%lld")
		}
	}

	// The page lists its own strings, so the app's catalog translates them
	private static let _strings: String = {
		guard
			let start = _template.range(of: "<script id=\"strings\" type=\"application/json\">"),
			let end = _template.range(of: "</script>", range: start.upperBound..<_template.endIndex),
			let keys = try? JSONDecoder().decode([String].self, from: Data(_template[start.upperBound..<end.lowerBound].utf8)),
			let data = try? JSONEncoder().encode(Dictionary(keys.map { ($0, _translations(of: $0)) }) { $1 })
		else { return "{}" }
		return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
	}()

	@MainActor
	private static func _page() -> String {
		let language = Bundle.main.preferredLocalizations.first ?? "en"
		let isRTL = Locale.Language(identifier: language).characterDirection == .rightToLeft
		return _template
			.replacingOccurrences(of: "{{lang}}", with: language)
			.replacingOccurrences(of: "{{dir}}", with: isRTL ? "rtl" : "ltr")
			.replacingOccurrences(of: "{{accent}}", with: "#" + Color.userTint.toHex().replacingOccurrences(of: "#", with: ""))
			.replacingOccurrences(of: "\"{{translations}}\"", with: _strings)
	}

	// MARK: - Helpers

	static func json<T: Content>(_ value: T) -> Response {
		let data = (try? JSONEncoder().encode(value)) ?? Data("[]".utf8)
		var headers = HTTPHeaders()
		headers.contentType = .json
		return Response(status: .ok, headers: headers, body: .init(data: data))
	}

	static func text(_ message: String, _ status: HTTPResponseStatus) -> Response {
		Response(status: status, body: .init(string: message))
	}

	static func png(_ image: UIImage?) -> Response {
		guard let data = image?.pngData() else { return Response(status: .notFound) }
		var headers = HTTPHeaders()
		headers.contentType = .png
		headers.replaceOrAdd(name: .cacheControl, value: "private, max-age=3600")
		return Response(status: .ok, headers: headers, body: .init(data: data))
	}

	static func attempt(_ work: () async throws -> Void) async -> Response {
		do {
			try await work()
			return Response(status: .noContent)
		} catch {
			return text(error.localizedDescription, .badRequest)
		}
	}

	static func ids(_ req: Request) -> [String] {
		(try? req.content.decode(WebItems.self))?.ids ?? []
	}

	/// Downloads are plain links, so their selection travels as a JSON array in the query
	static func queryIDs(_ req: Request) -> [String] {
		guard let raw = try? req.query.get(String.self, at: "ids") else { return [] }
		return (try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? []
	}

	static func download(_ req: Request, files: [URL], named name: String, onCompleted: @escaping @Sendable () -> Void = {}) async -> Response {
		guard let first = files.first else {
			onCompleted()
			return Response(status: .notFound)
		}
		if files.count == 1, (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
			return _stream(req, file: first, onCompleted: onCompleted)
		}

		let staging = FileManager.default.uniqueTemporaryDirectory("WebExport")
		let archive = staging.appendingPathComponent("\(name).zip")
		do {
			try FileManager.default.createDirectoryIfNeeded(at: staging)
			try await Task.detached(priority: .userInitiated) {
				try ZipWriter.write(files, to: archive, password: nil, level: FileCompression.Level.fast.zlib) { _ in }
			}.value
		} catch {
			try? FileManager.default.removeItem(at: staging)
			onCompleted()
			return text(error.localizedDescription, .internalServerError)
		}
		onCompleted()
		return _stream(req, file: archive) { try? FileManager.default.removeItem(at: staging) }
	}

	private static func _stream(_ req: Request, file: URL, onCompleted: @escaping @Sendable () -> Void) -> Response {
		let response = req.fileio.streamFile(at: file.path) { _ in
			activity.countDownload(-1)
			onCompleted()
		}
		// Vapor only reports the end of files it really sends
		if [.ok, .partialContent].contains(response.status) { activity.countDownload(1) } else { onCompleted() }
		let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "download"
		response.headers.replaceOrAdd(name: .contentDisposition, value: "attachment; filename*=UTF-8''\(name)")
		return response
	}

	static func dateString(_ date: Date?) -> String {
		date.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? ""
	}
}
