//
//  GitHubTokenView.swift
//  RyukSign
//
//  Settings page for the optional GitHub token (concept adapted from
//  PPSign, GPL-3.0). The token lives in Keychain only.
//

import SwiftUI
import NimbleViews

struct GitHubTokenView: View {
	@State private var _input = ""
	@State private var _saved = GitHubTokenStore.isConfigured
	@State private var _verifying = false
	@State private var _status: String?
	@State private var _statusIsError = false
	@Environment(\.openURL) private var _openURL

	var body: some View {
		NBList(String.localized("GitHub Token")) {
			NBSection(String.localized("Token")) {
				if _saved {
					LabeledContent {
						Text(verbatim: String.localized("Saved in Keychain"))
							.foregroundColor(.secondary)
					} label: {
						Label(String.localized("Token"), systemImage: "key.fill")
					}
				}
				SecureField(_saved
					? String.localized("Paste a new token to replace it")
					: String.localized("Paste your GitHub token"), text: $_input)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				Button {
					Task { await _saveAndVerify() }
				} label: {
					HStack {
						Text(_verifying
							? String.localized("Verifying…")
							: String.localized("Save & Verify"))
						if _verifying { Spacer(); ProgressView() }
					}
				}
				.disabled(_verifying
					|| _input.trimmingCharacters(in: .whitespaces).isEmpty)
				if _saved {
					Button(role: .destructive) {
						GitHubTokenStore.token = nil
						_saved = false
						_input = ""
						_status = String.localized("Token removed. GitHub sources use the public 60 requests/hour limit again.")
						_statusIsError = false
					} label: {
						Text(verbatim: String.localized("Remove Token"))
					}
				}
				if let _status {
					Text(_status)
						.font(.wasm(.footnote))
						.foregroundColor(_statusIsError ? .red : .secondary)
				}
			} footer: {
				Text(verbatim: String.localized("Optional. A token raises the GitHub limit from 60 to 5,000 requests/hour and unlocks private repositories as sources. It is stored only in this iPhone's Keychain and sent only to api.github.com."))
			}

			NBSection(String.localized("Create a Token")) {
				Button {
					_openURL(GitHubTokenStore.createTokenURL)
				} label: {
					Label(String.localized("Create Token on GitHub"),
						  systemImage: "arrow.up.right.square")
				}
			} footer: {
				Text(verbatim: String.localized("Choose a fine-grained token, select the repositories you want as sources, and grant read-only Contents access. That is all WasmSign needs."))
			}
		}
	}

	private func _saveAndVerify() async {
		let candidate = _input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !candidate.isEmpty else { return }
		_verifying = true
		defer { _verifying = false }
		do {
			let result = try await GitHubTokenStore.verify(candidate)
			GitHubTokenStore.token = candidate
			_saved = true
			_input = ""
			_statusIsError = false
			if let remaining = result.rateRemaining, let limit = result.rateLimit {
				_status = String.localized("Connected as %@ · %lld of %lld GitHub requests left this hour.",
					arguments: result.login, remaining, limit)
			} else {
				_status = String.localized("Connected as %@.", arguments: result.login)
			}
		} catch {
			_statusIsError = true
			_status = error.localizedDescription
		}
	}
}
