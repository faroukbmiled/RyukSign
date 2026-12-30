//
//  SourcesAddView.swift
//  RyukSign
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import NimbleViews
import AltSourceKit
import NimbleJSON
import OSLog
import UIKit.UIImpactFeedbackGenerator

// MARK: - View
struct SourcesAddView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _filteredRecommendedSourcesData: [(url: URL, data: ASRepository)] = []
	func _refreshFilteredRecommendedSourcesData() {
		let filtered = recommendedSourcesData
			.filter { (url, data) in
				let id = data.id ?? url.absoluteString
				return !Storage.shared.sourceExists(id)
			}
			.sorted { lhs, rhs in
				let lhsName = lhs.data.name ?? ""
				let rhsName = rhs.data.name ?? ""
				return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
			}
		_filteredRecommendedSourcesData = filtered
	}

	@State var recommendedSourcesData: [(url: URL, data: ASRepository)] = []
	let recommendedSources: [URL] = [
		"https://raw.githubusercontent.com/faroukbmiled/RyukSign/refs/heads/main/app-repo.json",
		"https://source.ryuksign.com/",
		"https://raw.githubusercontent.com/claration/Feather/refs/heads/main/app-repo.json",
		"https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json",
		"https://github.com/chachillie/Flycast-iOS/raw/main/flycast-ios.json",
		"https://xitrix.github.io/iTorrent/AltStore.json",
		"https://altstore.oatmealdome.me/",
		"https://raw.githubusercontent.com/LiveContainer/LiveContainer/refs/heads/main/apps.json",
		"https://pokemmo.com/altstore",
		"https://provenance-emu.com/apps.json",
		"https://community-apps.sidestore.io/sidecommunity.json",
		"https://alt.getutm.app",
		"https://raw.githubusercontent.com/paigely/Navic/refs/heads/master/app-repo.json",
		"https://stikdebug.xyz/index.json",
		"https://apps.manicemu.site/altstore",
		"https://alt.crystall1ne.dev"
	].map { URL(string: $0)! }

	// MARK: - Ryuk Repos Collection
	@State var ryukRepos: [URL] = []
	@State var ryukReposCount: Int = 0
	@State var ryukReposFetchError: String? = nil

	// MARK: - Premium RyukSign API
	@State private var _showResetConfirmation = false
	@State private var _showRestorePrompt = false
	@ObservedObject var _premium = PremiumManager.shared

	@State private var _isImporting = false
	@State var _isAddingRyukRepos = false
	@State private var _isSavingSource = false
	@State private var _sourceURL = ""
	@State private var _userAgent: String?
	@ObservedObject private var _gitHubTokens = GitHubTokens.shared
	@State private var _showRyukErrorAlert = false

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Add Source"), displayMode: .inline) {
			formContent
				.toolbar { toolbarContent }
				.animation(.default, value: GitHubSource(text: _sourceURL) != nil)
				.animation(.default, value: _filteredRecommendedSourcesData.map { $0.data.id ?? "" })
				.alert("Failed to Load Ryuk Repos", isPresented: $_showRyukErrorAlert) {
					Button("OK", role: .cancel) { }
					Button("Retry") {
						Task {
							await _fetchRyukReposList()
						}
					}
				} message: {
					Text(ryukReposFetchError ?? .localized("An unknown error occurred"))
				}
				.alert("Reset Premium?", isPresented: $_showResetConfirmation) {
					Button("Reset", role: .destructive) {
						_resetPremium()
					}
					Button("Cancel", role: .cancel) { }
				} message: {
					Text("This will remove all RyukSign premium repositories and clear your activation. You will need a new key to reactivate.")
				}
				.alert("Premium Found", isPresented: $_showRestorePrompt) {
					Button("Restore") {
						_restorePremium()
					}
					Button("No Thanks", role: .destructive) {
						RyukSignAPI.clearPremiumIdentity()
					}
				} message: {
					Text("A previous RyukSign premium activation was found on this device. Would you like to restore your premium repositories?")
				}
				.task {
					RyukSignAPI.migrateIfNeeded()
					_premium.refresh()
					Task { await _premium.refreshTerm() }
					await _fetchRecommendedRepositories()
					await _fetchRyukReposList()
				}
		}
	}

	@ViewBuilder
	var formContent: some View {
		Form {
			sourceURLSection
			importExportSection
			premiumRyukSignSection
			ryukReposSection
			displaySection
			featuredSection
		}
		.dismissableKeyboard()
	}

	@ViewBuilder
	var sourceURLSection: some View {
		NBSection(.localized("Source URL")) {
			TextField(.localized("AltStore or GitHub URL"), text: $_sourceURL)
				.keyboardType(.URL)
				.textInputAutocapitalization(.never)
			if let gitHub = GitHubSource(text: _sourceURL) {
				Toggle(.localized("Pre-releases"), isOn: _binding(\.prereleases, of: gitHub))
				Toggle(.localized("Nightly Builds"), isOn: _binding(\.nightlies, of: gitHub))
					.disabled(_gitHubTokens.all.isEmpty)
				if _gitHubTokens.all.count > 1 {
					GitHubTokenPicker(source: gitHub.id) { Text(.localized("GitHub Token")) }
				} else {
					NavigationLink {
						GitHubTokensView()
					} label: {
						LabeledContent(.localized("GitHub Token"), value: _gitHubTokens.all.first?.name ?? .localized("None"))
					}
				}
			}
			NavigationLink {
				Form {
					UserAgentOverrideSections(value: $_userAgent)
				}
				.navigationTitle(.localized("User-Agent"))
			} label: {
				LabeledContent(String.localized("User-Agent"), value: _userAgent == nil ? String.localized("Default") : .localized("Custom"))
			}
		} footer: {
			if GitHubSource(text: _sourceURL) != nil {
				Text(.localized("Nightly builds come from GitHub Actions. They and private repositories need a token."))
			} else {
				Text((try? AttributedString(markdown: .localized("Add an AltStore repository, or a GitHub repository with IPAs in its releases.") + " [\(String.localized("Learn more about how to setup a repository..."))](https://faq.altstore.io/developers/make-a-source)")) ?? AttributedString())
			}
		}
	}

	private func _binding(_ option: WritableKeyPath<GitHubSource, Bool>, of gitHub: GitHubSource) -> Binding<Bool> {
		Binding(
			get: { gitHub[keyPath: option] },
			set: { isOn in
				var gitHub = gitHub
				gitHub[keyPath: option] = isOn
				_sourceURL = gitHub.url.absoluteString
			}
		)
	}

	@ViewBuilder
	var importExportSection: some View {
		Section {
			Button(.localized("Import"), systemImage: "square.and.arrow.down") {
				_isImporting = true
				_fetchImportedRepositories(UIPasteboard.general.string) { success, count in
					_isImporting = false
					if success {
						Toast.success(count == 1 ? .localized("Successfully imported 1 source") : .localized("Successfully imported %lld sources", arguments: count))
					} else {
						Toast.error(.localized("No valid sources found in clipboard"), duration: .sticky)
					}
				}
			}

			Button(.localized("Export"), systemImage: "doc.on.doc") {
				let sources = Storage.shared.getSources()
				if sources.isEmpty {
					Toast.error(.localized("No sources to export"), duration: .sticky)
				} else {
					UIPasteboard.general.string = sources.map {
						$0.sourceURL!.absoluteString
					}.joined(separator: "\n")
					Toast.success(sources.count == 1 ? .localized("Successfully exported 1 source to clipboard") : .localized("Successfully exported %lld sources to clipboard", arguments: sources.count))
				}
			}
		} footer: {
			Text(.localized("Supports importing from KravaSign/MapleSign and ESign."))
		}
	}

	@ViewBuilder
	var premiumRyukSignSection: some View {
		Section {
			if _premium.isActive {
				NavigationLink {
					PremiumSettingsView()
				} label: {
					HStack {
						Image(systemName: "crown.fill")
							.foregroundColor(.yellow)
						VStack(alignment: .leading, spacing: 2) {
							Text("Premium RyukSign")
								.font(.headline)
								.foregroundColor(.primary)
							Text(_premium.termText ?? .localized("Premium activated"))
								.font(.caption)
								.foregroundColor(_premium.isEndingSoon ? .orange : .green)
						}
						Spacer()
						Image(systemName: _premium.isEndingSoon ? "clock.badge.exclamationmark.fill" : "checkmark.seal.fill")
							.foregroundColor(_premium.isEndingSoon ? .orange : .green)
					}
				}
				.swipeActions(edge: .trailing) {
					Button("Reset", role: .destructive) {
						_showResetConfirmation = true
					}
				}
			} else {
				Button(action: {
					if RyukSignAPI.hasStoredPremiumButNotLocal {
						_showRestorePrompt = true
					} else {
						_redeemPremium()
					}
				}) {
					HStack {
						Image(systemName: "crown.fill")
							.foregroundColor(.yellow)
						VStack(alignment: .leading, spacing: 2) {
							Text("Premium RyukSign")
								.font(.headline)
								.foregroundColor(.primary)
							Text("Redeem API key for premium repos")
								.font(.caption)
								.foregroundColor(.secondary)
						}
						Spacer()
						if _premium.isWorking {
							ProgressView()
								.scaleEffect(0.8)
						} else {
							Image(systemName: "key.fill")
								.foregroundColor(.secondary)
								.font(.caption)
						}
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(PlainButtonStyle())
				.disabled(_premium.isWorking)

				Button(action: {
					UIApplication.shared.open(RyukSignAPI.shopURL)
				}) {
					HStack {
						Image(systemName: "cart.fill")
							.foregroundColor(.blue)
						VStack(alignment: .leading, spacing: 2) {
							Text("Get a Key")
								.font(.headline)
								.foregroundColor(.primary)
							Text("$7 a year · one key per device")
								.font(.caption)
								.foregroundColor(.secondary)
						}
						Spacer()
						Image(systemName: "arrow.up.right")
							.foregroundColor(.secondary)
							.font(.caption)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(PlainButtonStyle())
			}
		} footer: {
			if _premium.isActive {
				Text("Tap to manage premium options, or swipe left to reset.")
			} else {
				Text("One key per device. Changing phones? Reset your key on the dashboard.")
			}
		}
	}

	@ViewBuilder
	var ryukReposSection: some View {
		Section {
			Button(action: {
				if ryukRepos.isEmpty {
					Task {
						await _fetchRyukReposList()
						if !ryukRepos.isEmpty {
							_isAddingRyukRepos = true
							_addRyukRepos()
						}
					}
				} else {
					_isAddingRyukRepos = true
					_addRyukRepos()
				}
			}) {
				HStack {
					Image(systemName: "bolt.fill")
						.foregroundColor(.orange)
					VStack(alignment: .leading, spacing: 2) {
						Text("Ryuk Repos")
							.font(.headline)
							.foregroundColor(.primary)
						if ryukReposCount > 0 {
							Text("Add \(ryukReposCount) Ryuk crafted repositories")
								.font(.caption)
								.foregroundColor(.secondary)
						} else if ryukReposFetchError != nil {
							Text("Tap to retry loading repositories")
								.font(.caption)
								.foregroundColor(.red)
						} else {
							Text("Loading repositories...")
								.font(.caption)
								.foregroundColor(.secondary)
						}
					}
					Spacer()
					if _isAddingRyukRepos || (ryukReposCount == 0 && ryukReposFetchError == nil) {
						ProgressView()
							.scaleEffect(0.8)
					} else if ryukReposFetchError != nil {
						Image(systemName: "exclamationmark.triangle")
							.foregroundColor(.red)
							.font(.caption)
					} else {
						Image(systemName: "chevron.right")
							.foregroundColor(.secondary)
							.font(.caption)
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(PlainButtonStyle())
			.disabled(_premium.isActive || _isAddingRyukRepos || (ryukReposCount == 0 && ryukReposFetchError == nil))
			.opacity(_premium.isActive ? 0.4 : 1.0)
		} footer: {
			if _premium.isActive {
				Text("Already included in your premium repositories.")
			} else if let error = ryukReposFetchError {
				Text(error)
					.foregroundColor(.red)
			} else {
				Text("Add a collection of popular repositories crafted by Ryuk.")
			}
		}
	}

	@ViewBuilder
	var displaySection: some View {
		Section {
			SourcesHomePicker()
		} footer: {
			Text(.localized("Default View is what the Sources tab opens to."))
		}
	}

	@ViewBuilder
	var featuredSection: some View {
		if !_filteredRecommendedSourcesData.isEmpty {
			NBSection(.localized("Featured")) {
				ForEach(_filteredRecommendedSourcesData, id: \.url) { (url, source) in
					HStack(spacing: 2) {
						FRIconCellView(
							title: source.name ?? .localized("Unknown"),
							subtitle: url.absoluteString,
							iconUrl: source.currentIconURL
						)
						Button {
							Storage.shared.addSource(url, repository: source) { error in
								_refreshFilteredRecommendedSourcesData()
								if let error = error {
									Toast.error(error.localizedDescription, duration: .sticky)
								} else {
									let sourceName = source.name ?? .localized("Repository")
									Toast.success(.localized("Successfully added %@", arguments: sourceName))
								}
							}
						} label: {
							NBButton(.localized("Add"), systemImage: "arrow.down", style: .text)
						}
					}
				}
			} footer: {
				Text(.localized("Open an [issue](https://github.com/claration/Feather/issues) on GitHub if you want your source to be featured."))
			}
		}
	}

	@ToolbarContentBuilder
	var toolbarContent: some ToolbarContent {
		NBToolbarButton(role: .cancel)

		if !_isImporting && !_isAddingRyukRepos && !_isSavingSource {
			NBToolbarButton(
				.localized("Save"),
				style: .text,
				placement: .confirmationAction,
				isDisabled: _userAgent.map { UserAgentSettings.validated($0) == nil } ?? false
			) {
				if _sourceURL.isEmpty {
					dismiss()
					return
				}

				_isSavingSource = true
				FR.handleSource(_sourceURL, showAlerts: false, userAgent: _userAgent) { result in
					_isSavingSource = false
					switch result {
					case .success(let sourceName):
						Toast.success(.localized("Successfully added %@", arguments: sourceName))
						dismiss()
					case .failure(let error):
						Toast.error(error.localizedDescription, duration: .sticky)
					}
				}
			}
		} else {
			ToolbarItem(placement: .confirmationAction) {
				ProgressView()
			}
		}
	}

}
