//
//  WebManagerServer+Documents.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import Vapor

private struct DocumentInfo: Content {
	let id: String
	let name: String
	let size: Int64?
	let items: Int?
	let ts: Double
	let isProtected: Bool
	let isImportable: Bool
}

private struct DocumentRequest: Content {
	let path: String
	let name: String
}

private struct DocumentMove: Content {
	let ids: [String]
	let to: String
}

private enum DocumentError: LocalizedError {
	case protected

	var errorDescription: String? { .localized("RyukSign needs this folder, so it can't be changed.") }
}

extension WebManagerServer {
	private static let _root = URL.documentsDirectory.standardizedFileURL

	private static func _document(_ path: String?) -> URL? {
		let components = (path ?? "").split(separator: "/").map(String.init)
		guard !components.contains(".."), !components.contains("."), !StorageManager.internalFiles.contains(components.first ?? "") else { return nil }
		return components.reduce(_root) { $0.appendingPathComponent($1) }
	}

	private static func _folder(_ path: String?) -> URL? {
		_document(path).flatMap { StorageManager.canHoldFiles($0) ? $0 : nil }
	}

	private static func _path(of url: URL) -> String {
		String(url.standardizedFileURL.path.dropFirst(_root.path.count + 1))
	}

	private static func _editable(_ paths: [String]) async throws -> [URL] {
		let urls = paths.compactMap(_document)
		guard urls.count == paths.count, !urls.contains(_root) else { throw DocumentError.protected }
		let isProtected = await MainActor.run { urls.contains(where: StorageManager.shared.isProtected) }
		guard !isProtected else { throw DocumentError.protected }
		return urls
	}

	func _configureDocuments(_ app: Application) {
		app.get("api", "documents") { req async -> Response in
			guard let url = Self._document(try? req.query.get(String.self, at: "path")) else { return Response(status: .badRequest) }
			let entries = await StorageManager.shared.listing(of: url)
				.filter { url != Self._root || !StorageManager.internalFiles.contains($0.name) }
			return Self.json(entries.map { entry in
				DocumentInfo(
					id: Self._path(of: entry.url),
					name: entry.name,
					size: entry.isDirectory ? nil : entry.size,
					items: entry.isDirectory ? entry.childCount : nil,
					ts: entry.date.timeIntervalSince1970,
					isProtected: entry.isProtected,
					isImportable: !entry.isDirectory && entry.fileExtension != "zip" && WebManagerRouter.destination(for: entry.url) != .inbox
				)
			})
		}

		app.get("api", "documents", "download") { req async -> Response in
			let files = Self.queryIDs(req).compactMap(Self._document).filter { $0 != Self._root }
			let name = files.count == 1 ? files[0].lastPathComponent : "Files"
			return await Self.download(req, files: files, named: name)
		}

		app.on(.POST, "api", "documents", "upload", body: .stream) { [weak self] req -> EventLoopFuture<Response> in
			guard
				let self,
				let folder = Self._folder(try? req.query.get(String.self, at: "path")),
				let name = try? req.query.get(String.self, at: "name")
			else { return req.eventLoop.makeSucceededFuture(Response(status: .badRequest)) }
			let destination = FileOperations.uniqueURL(folder.appendingPathComponent(self.sanitizedFilename(name)))
			return self.streamToFile(req, destination: destination, route: false, report: false, successStatus: .created)
		}

		app.on(.POST, "api", "documents", "folder") { req async -> Response in
			guard let body = try? req.content.decode(DocumentRequest.self) else { return Response(status: .badRequest) }
			return await Self.attempt {
				guard let folder = Self._folder(body.path) else { throw DocumentError.protected }
				_ = try FileOperations.createFolder(named: body.name, in: folder)
			}
		}

		app.on(.POST, "api", "documents", "rename") { req async -> Response in
			guard let body = try? req.content.decode(DocumentRequest.self) else { return Response(status: .badRequest) }
			return await Self.attempt {
				for url in try await Self._editable([body.path]) { _ = try FileOperations.rename(url, to: body.name) }
			}
		}

		app.on(.POST, "api", "documents", "move") { req async -> Response in
			guard let body = try? req.content.decode(DocumentMove.self) else { return Response(status: .badRequest) }
			return await Self.attempt {
				guard let target = Self._folder(body.to) else { throw DocumentError.protected }
				try await FileOperations.transfer(Self._editable(body.ids), to: target, copying: false)
			}
		}

		app.on(.POST, "api", "documents", "import") { req async -> Response in
			Self.ids(req).compactMap(Self._document)
				.filter { WebManagerRouter.destination(for: $0) != .inbox }
				.compactMap(Self.stagedCopy)
				.forEach(WebManagerRouter.route)
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "documents", "delete") { req async -> Response in
			await Self.attempt {
				for url in try await Self._editable(Self.ids(req)) { try FileManager.default.removeItem(at: url) }
			}
		}
	}
}
