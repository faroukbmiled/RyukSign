//
//  GitHubTokensView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct GitHubTokensView: View {
	@ObservedObject private var _tokens = GitHubTokens.shared

	@State private var _value = ""
	@State private var _isChecking = false
	@State private var _renaming: GitHubToken?
	@State private var _name = ""

	private var _trimmed: String { _value.trimmingCharacters(in: .whitespacesAndNewlines) }

	var body: some View {
		NBList(.localized("GitHub Tokens"), displayMode: .inline) {
			if !_tokens.all.isEmpty { _savedSection }
			_addSection

			Section {
				RowButton(.localized("Create a Token"), systemImage: "key", accessory: "arrow.up.right") {
					UIApplication.shared.open(GitHubToken.createURL)
				}
			} footer: {
				Text(.localized("Opens GitHub with everything filled in. Only choose the repositories it can read."))
			}
		}
		.dismissableKeyboard()
		.animation(.default, value: _tokens.all)
		.animation(.default, value: _trimmed.isEmpty)
		.alert(.localized("Rename"), isPresented: Binding(get: { _renaming != nil }, set: { if !$0 { _renaming = nil } }), presenting: _renaming) { token in
			TextField(.localized("Name"), text: $_name)
			Button(.localized("Cancel"), role: .cancel) {}
			Button(.localized("Save")) {
				let name = _name.trimmingCharacters(in: .whitespacesAndNewlines)
				if !name.isEmpty { _tokens.rename(token, to: name) }
			}
		}
	}

	private var _savedSection: some View {
		Section {
			ForEach(_tokens.all) { token in
				_TokenRow(token: token, isDefault: token.id == _tokens.all.first?.id)
					.swipeActions { _actions(token) }
					.contextMenu { _actions(token) }
			}
		} footer: {
			if _tokens.all.count > 1 {
				Text(.localized("Private repositories find the token that opens them. To pick one yourself, hold a source."))
			}
		}
	}

	private var _addSection: some View {
		Section {
			SecureField(.localized("Paste Token"), text: $_value)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
			if !_trimmed.isEmpty {
				Button(action: _add) {
					HStack {
						Text(.localized("Add"))
						Spacer()
						if _isChecking { ProgressView() }
					}
				}
				.disabled(_isChecking)
			}
		} footer: {
			Text(.localized("For private repositories, nightly builds and a higher request limit. Only sent to GitHub."))
		}
	}

	@ViewBuilder
	private func _actions(_ token: GitHubToken) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) { _delete(token) }
			.tint(.red)
		Button(.localized("Rename"), systemImage: "pencil") {
			_name = token.name
			_renaming = token
		}
		if token.id != _tokens.all.first?.id {
			Button(.localized("Use by Default"), systemImage: "star") { _tokens.makeDefault(token) }
				.tint(.accentColor)
		}
	}

	private func _delete(_ token: GitHubToken) {
		let (tokens, sources) = (_tokens.all, _tokens.sources)
		_tokens.remove(token)
		Toast.undo(.localized("Deleted %@", arguments: token.name), systemImage: "trash", restore: { _tokens.restore(tokens, sources: sources) }, commit: {})
	}

	private func _add() {
		let value = _trimmed
		guard !_tokens.all.contains(where: { $0.value == value }) else {
			return Toast.info(.localized("This token is already added."))
		}
		_isChecking = true
		Task {
			defer { _isChecking = false }
			do {
				var token = GitHubToken(name: "", value: value)
				token.name = try await token.account().name
				_tokens.add(token)
				_value = ""
			} catch {
				Toast.error(error.localizedDescription)
			}
		}
	}
}

// MARK: - Row
private struct _TokenRow: View {
	let token: GitHubToken
	let isDefault: Bool

	@State private var _account: Result<GitHubToken.Account, Error>?

	var body: some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(token.name)
					if isDefault {
						Image(systemName: "star.fill")
							.font(.caption)
							.foregroundStyle(.yellow)
							.accessibilityLabel(String.localized("Default"))
					}
				}
				Text(_caption)
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			Spacer()
			switch _account {
			case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
			case .failure: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
			case nil: ProgressView()
			}
		}
		.task {
			if case .success = _account { return }
			do {
				_account = .success(try await token.account())
			} catch {
				if !Task.isCancelled { _account = .failure(error) }
			}
		}
	}

	private var _caption: String {
		switch _account {
		case .success(let account):
			[
				account.name == token.name ? nil : account.name,
				account.expiration.map { .localized("Expires %@", arguments: $0.formatted(date: .abbreviated, time: .omitted)) } ?? .localized("Never expires")
			].compactMap { $0 }.joined(separator: " · ")
		case .failure(let error): error.localizedDescription
		case nil: .localized("Checking…")
		}
	}
}

// MARK: - Picker
struct GitHubTokenPicker<Title: View>: View {
	@ObservedObject private var _tokens = GitHubTokens.shared

	let source: String
	var onChange: () -> Void = {}
	@ViewBuilder let title: Title

	var body: some View {
		if _tokens.all.count > 1 {
			Picker(selection: Binding(
				get: { _tokens.sources[source] },
				set: {
					_tokens.use($0, for: source)
					onChange()
				}
			)) {
				Text(.localized("Automatic")).tag(UUID?.none)
				ForEach(_tokens.all) { Text($0.name).tag(UUID?.some($0.id)) }
			} label: {
				title
			}
			.pickerStyle(.menu)
		}
	}
}
