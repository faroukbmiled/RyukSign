//
//  GitHubTokens.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

@MainActor
final class GitHubTokens: ObservableObject {
	static let shared = GitHubTokens()

	private nonisolated static let _sourcesKey = "RyukSign.gitHubTokenSources"

	@Published private(set) var all = GitHubTokens._stored
	@Published private(set) var sources = GitHubTokens._storedSources

	private nonisolated static var _stored: [GitHubToken] {
		IdentityVault.read(.gitHubTokens).flatMap { try? JSONDecoder().decode([GitHubToken].self, from: Data($0.utf8)) } ?? []
	}

	private nonisolated static var _storedSources: [String: UUID] {
		(UserDefaults.standard.dictionary(forKey: _sourcesKey) as? [String: String])?.compactMapValues { UUID(uuidString: $0) } ?? [:]
	}

	// MARK: Lookup

	nonisolated static func token(for source: String) -> GitHubToken? { candidates(for: source).first }

	nonisolated static func candidates(for source: String) -> [GitHubToken] {
		let tokens = _stored
		let own = _storedSources[source]
		return tokens.filter { $0.id == own } + tokens.filter { $0.id != own }
	}

	// MARK: Changes

	func add(_ token: GitHubToken) {
		_save(all + [token])
	}

	func rename(_ token: GitHubToken, to name: String) {
		_save(all.map { $0.id == token.id ? GitHubToken(id: $0.id, name: name, value: $0.value) : $0 }, reloads: false)
	}

	func makeDefault(_ token: GitHubToken) {
		_save([token] + all.filter { $0.id != token.id })
	}

	func remove(_ token: GitHubToken) {
		_saveSources(sources.filter { $0.value != token.id })
		_save(all.filter { $0.id != token.id })
	}

	func restore(_ tokens: [GitHubToken], sources: [String: UUID]) {
		_saveSources(sources)
		_save(tokens)
	}

	func use(_ token: UUID?, for source: String) {
		var sources = sources
		sources[source] = token
		_saveSources(sources)
	}

	private func _save(_ tokens: [GitHubToken], reloads: Bool = true) {
		all = tokens
		if !tokens.isEmpty, let data = try? JSONEncoder().encode(tokens) {
			IdentityVault.write(.gitHubTokens, String(decoding: data, as: UTF8.self))
		} else {
			IdentityVault.delete(.gitHubTokens)
		}

		let sources = Storage.shared.getSources().filter { $0.sourceURL.flatMap(GitHubSource.init) != nil }
		if reloads, !sources.isEmpty { Task { await SourcesViewModel.shared.reload(sources) } }
	}

	private func _saveSources(_ sources: [String: UUID]) {
		self.sources = sources
		UserDefaults.standard.set(sources.mapValues(\.uuidString), forKey: Self._sourcesKey)
	}
}
