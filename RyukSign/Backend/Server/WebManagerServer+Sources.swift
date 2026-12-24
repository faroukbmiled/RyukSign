//
//  WebManagerServer+Sources.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import AltSourceKit
import Vapor

private struct SourceInfo: Content {
	let id: String
	let name: String
	let url: String
	let icon: String?
	let apps: Int?
	let favorite: Bool
	let premium: Bool
}

private struct SourceText: Content {
	let text: String
}

extension WebManagerServer {
	func _configureSources(_ app: Application) {
		app.get("api", "sources") { _ async -> Response in
			let infos = await MainActor.run {
				Storage.shared.getSources().map { source in
					SourceInfo(
						id: source.identifier ?? "",
						name: source.name ?? String.localized("Unknown"),
						url: source.sourceURL?.absoluteString ?? "",
						icon: source.iconURL?.absoluteString,
						apps: SourcesViewModel.shared.sources[source]?.apps.count,
						favorite: SourceCollections.shared.isFavorite(source),
						premium: source.sourceURL.map(RyukSignAPI.isPremiumSource) ?? false
					)
				}
			}
			return Self.json(infos)
		}

		app.on(.POST, "api", "sources", "parse") { req async -> Response in
			guard let body = try? req.content.decode(SourceText.self) else { return Response(status: .badRequest) }
			let links = ASDeobfuscator(with: body.text).decode()
				.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: " ,;\t\"'")) }
				.filter { URL(string: $0).map { ["http", "https"].contains($0.scheme?.lowercased()) && $0.host != nil } ?? false }
			var seen: Set<String> = []
			return Self.json(links.filter { seen.insert($0).inserted })
		}

		app.on(.POST, "api", "sources") { req async -> Response in
			guard let body = try? req.content.decode(SourceText.self) else { return Response(status: .badRequest) }
			let result: Result<String, Error> = await withCheckedContinuation { continuation in
				DispatchQueue.main.async {
					FR.handleSource(body.text, showAlerts: false) { continuation.resume(returning: $0) }
				}
			}
			switch result {
			case .success(let name): return Self.text(name, .created)
			case .failure(let error): return Self.text(error.localizedDescription, .badRequest)
			}
		}

		app.on(.POST, "api", "sources", "refresh") { _ async -> Response in
			await SourcesViewModel.shared.fetchSources(MainActor.run { Storage.shared.getSources() }, refresh: true)
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "sources", "favorite") { req async -> Response in
			let ids = Set(Self.ids(req))
			await MainActor.run {
				let sources = Self._sources(ids)
				let collections = SourceCollections.shared
				let addsAll = !sources.allSatisfy(collections.isFavorite)
				sources.filter { collections.isFavorite($0) != addsAll }.forEach(collections.toggleFavorite)
			}
			return Response(status: .noContent)
		}

		app.on(.POST, "api", "sources", "delete") { req async -> Response in
			let ids = Set(Self.ids(req))
			await MainActor.run {
				Storage.shared.trashSources(Self._sources(ids).filter { !($0.sourceURL.map(RyukSignAPI.isPremiumSource) ?? false) })
			}
			return Response(status: .noContent)
		}
	}

	@MainActor
	private static func _sources(_ ids: Set<String>) -> [AltSource] {
		Storage.shared.getSources().filter { ids.contains($0.identifier ?? "") }
	}
}
