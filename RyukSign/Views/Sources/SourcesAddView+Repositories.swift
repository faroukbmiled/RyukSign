//
//  SourcesAddView+Repositories.swift
//  RyukSign
//

import SwiftUI
import NimbleViews
import AltSourceKit
import OSLog
import UIKit.UIImpactFeedbackGenerator

extension SourcesAddView {
	// MARK: - Fetch Ryuk Repos List
	func _fetchRyukReposList() async {
		await MainActor.run {
			ryukReposFetchError = nil
		}

		do {
			let (data, response) = try await URLSession.shared.data(from: RyukSignAPI.reposListURL)

			guard let httpResponse = response as? HTTPURLResponse,
				httpResponse.statusCode == 200 else {
				await MainActor.run {
					ryukReposFetchError = .localized("Failed to fetch repository list. Server returned an error.")
					Logger.misc.error("Failed to fetch Ryuk repos: Invalid response")
				}
				return
			}

			let raw = try JSONSerialization.jsonObject(with: data, options: [])

			guard let strings = raw as? [String] else {
				await MainActor.run {
					ryukReposFetchError = .localized("Unexpected JSON format in repos.json")
				}
				return
			}

			let urls = strings.compactMap { URL(string: $0) }

			await MainActor.run {
				ryukRepos = urls
				ryukReposCount = urls.count
				ryukReposFetchError = nil
				Logger.misc.info("Successfully fetched \(urls.count) Ryuk repos")
			}

		} catch {
			await MainActor.run {
				if (error as NSError).code == NSURLErrorNotConnectedToInternet ||
					(error as NSError).code == NSURLErrorTimedOut ||
					(error as NSError).code == NSURLErrorNetworkConnectionLost {
					ryukReposFetchError = .localized("No internet connection. Please check your network and try again.")
				} else {
					ryukReposFetchError = .localized("Failed to load repositories: %@", arguments: error.localizedDescription)
				}
				ryukReposCount = 0
				Logger.misc.error("Failed to fetch Ryuk repos: \(error.localizedDescription)")
			}
		}
	}

	// MARK: - Ryuk Repos Handler
	func _addRyukRepos() {
		guard _userAgent.isValid else {
			_isAddingRyukRepos = false
			return
		}
		guard !ryukRepos.isEmpty else {
			_isAddingRyukRepos = false
			Toast.error(.localized("No Ryuk repositories available"), duration: .sticky)
			return
		}

		let userAgent = _userAgent
		Task {
			let fetched = await FR.fetchRepositories(from: ryukRepos, userAgent: userAgent)
			let dict = Dictionary(fetched, uniquingKeysWith: { first, _ in first })

			await MainActor.run {
				if dict.isEmpty {
					_isAddingRyukRepos = false
					Toast.error(.localized("Failed to fetch repository data. Please check your connection and try again."), duration: .sticky)
				} else {
					Storage.shared.addSources(repos: dict, userAgent: userAgent) { error in
						if let error {
							_isAddingRyukRepos = false
							Toast.error(error.localizedDescription, duration: .sticky)
							return
						}
						Toast.success(.localized("Successfully added %lld Ryuk repositories", arguments: dict.count))
						_isAddingRyukRepos = false
						_refreshFilteredRecommendedSourcesData()
						dismiss()
					}
				}
			}
		}
	}

	func _addFeaturedSource(_ url: URL) {
		guard _userAgent.isValid, !_isSavingSource else { return }
		_isSavingSource = true
		let userAgent = _userAgent
		Task {
			let fetched = await FR.fetchRepositories(from: [url], userAgent: userAgent)
			await MainActor.run {
				_isSavingSource = false
				guard let repository = fetched.first?.data else {
					Toast.error(.localized("Failed to fetch repository data. Please check your connection and try again."), duration: .sticky)
					return
				}
				Storage.shared.addSource(url, repository: repository, userAgent: userAgent) { error in
					_refreshFilteredRecommendedSourcesData()
					if let error {
						Toast.error(error.localizedDescription, duration: .sticky)
					} else {
						Toast.success(.localized("Successfully added %@", arguments: repository.name ?? .localized("Repository")))
					}
				}
			}
		}
	}

	func _fetchRecommendedRepositories() async {
		let userAgent = _userAgent
		let fetched = userAgent.isValid ? await FR.fetchRepositories(from: recommendedSources, userAgent: userAgent) : []
		await MainActor.run {
			guard !Task.isCancelled, userAgent == _userAgent else { return }
			recommendedSourcesData = fetched
			_refreshFilteredRecommendedSourcesData()
		}
	}

	func _fetchImportedRepositories(
		_ code: String?,
		competion: @escaping (Bool, Int) -> Void
	) {
		guard let code, _userAgent.isValid else {
			competion(false, 0)
			return
		}

		let handler = ASDeobfuscator(with: code)
		let repoUrls = handler.decode().compactMap { URL(string: $0) }
		guard !repoUrls.isEmpty else {
			competion(false, 0)
			return
		}

		let userAgent = _userAgent
		Task {
			let fetched = await FR.fetchRepositories(from: repoUrls, userAgent: userAgent)

			let dict = Dictionary(fetched, uniquingKeysWith: { first, _ in first })

			await MainActor.run {
				if dict.isEmpty {
					competion(false, 0)
				} else {
					Storage.shared.addSources(repos: dict, userAgent: userAgent) { error in
						competion(error == nil, error == nil ? dict.count : 0)
					}
				}
			}
		}
	}

	// MARK: - Premium RyukSign API

	func _validatePremiumAPIKey() {
		guard _userAgent.isValid else { return }
		let apiKey = _premiumAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

		guard apiKey.hasPrefix("RYK-"), apiKey.count >= 16 else {
			_premiumErrorMessage = RyukSignAPI.errorMessage(.localized("Invalid key format. Keys should be in format: RYK-XXXX-XXXX-XXXX"))
			_showPremiumError = true
			return
		}

		_showPremiumKeyPrompt = false

		let userAgent = _userAgent
		_runPremiumTask {
			try await PremiumManager.shared.redeem(key: apiKey, userAgent: userAgent)
		} onSuccess: { count in
			Toast.success(.localized("Added %lld premium repositories", arguments: count))
			_refreshFilteredRecommendedSourcesData()
			dismiss()
		}
	}

	func _restorePremium() {
		guard _userAgent.isValid else { return }
		guard RyukSignAPI.getSavedPremiumURLs() != nil || RyukSignAPI.isPremium else {
			RyukSignAPI.clearPremiumIdentity()
			_premiumAPIKey = ""
			_showPremiumKeyPrompt = true
			return
		}

		let userAgent = _userAgent
		_runPremiumTask {
			try await PremiumManager.shared.restore(userAgent: userAgent)
		} onSuccess: { count in
			Toast.success(.localized("Restored %lld premium repositories", arguments: count))
			_refreshFilteredRecommendedSourcesData()
		}
	}

	func _resetPremium() {
		PremiumManager.shared.reset()
		Toast.success(.localized("Premium activation has been reset"))
		_refreshFilteredRecommendedSourcesData()
	}

	private func _runPremiumTask(
		_ work: @escaping () async throws -> Int,
		onSuccess: @escaping (Int) -> Void
	) {
		_isValidatingAPIKey = true

		Task { @MainActor in
			defer {
				_isValidatingAPIKey = false
				_premiumAPIKey = ""
			}

			do {
				onSuccess(try await work())
			} catch {
				_premiumErrorMessage = RyukSignAPI.errorMessage(error.localizedDescription)
				_showPremiumError = true
				UINotificationFeedbackGenerator().notificationOccurred(.error)
			}
		}
	}
}
