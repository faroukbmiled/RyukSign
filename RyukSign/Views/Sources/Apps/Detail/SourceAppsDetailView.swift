//
//  SourceAppsDetailView.swift
//  RyukSign
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@ObservedObject var downloadManager = DownloadManager.shared
	@ObservedObject private var appNavigationManager = AppNavigationManager.shared
	@ObservedObject private var _collections = SourceCollections.shared
	@ObservedObject private var _watchlist = WatchlistManager.shared
    @Environment(\.dismiss) private var dismiss
	@State private var _downloadProgress: Double = 0
	@State var cancellable: AnyCancellable? // Combine
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0
	@State private var _appStoreScreenshots: [URL] = []
	@State private var _appStoreBannerURL: URL?
	@State private var _metadata = AppMetadataLookup.Metadata()
	@State private var _moreFromSource: [ASRepository.App] = []
	@State private var _moreFromDeveloper: [RelatedApp] = []
	@State private var _watchNotificationsDenied = false

	/// An app from another (or the same) source, for "More by …" rows.
	struct RelatedApp: Identifiable, Sendable {
		let source: ASRepository
		let app: ASRepository.App
		var id: String { (source.id ?? source.name ?? "") + "/" + app.currentUniqueId }
	}

	/// "More from <source>" without repeating apps already shown in
	/// "More by <developer>". When the developer is the source itself
	/// (e.g. TubeVault), the two sections were identical — this leaves
	/// only one of them.
	/// Identity for dedupe: bundle ID, else normalized name.
	/// (currentUniqueId embeds a per-decode UUID for versions[]
	/// catalogs, so it cannot dedupe across sections/sources.)
	private static func _dedupeKey(_ app: ASRepository.App) -> String {
		app.id ?? app.currentName.lowercased()
	}

	private var _moreFromSourceDeduped: [ASRepository.App] {
		let shown = Set(_moreFromDeveloper.map { Self._dedupeKey($0.app) })
		guard !shown.isEmpty else { return Array(_moreFromSource.prefix(15)) }
		return Array(_moreFromSource.filter { !shown.contains(Self._dedupeKey($0)) }.prefix(15))
	}

	/// Source screenshots, falling back to the App Store listing's.
	private var _displayScreenshotURLs: [URL] {
		let own = app.currentScreenshotURLs
		return own.isEmpty ? _appStoreScreenshots : own
	}

	/// Top banner: the app's original App Store artwork, falling
	/// back to the app's own screenshot — never a blurred color
	/// gradient and never a blown-up square icon.
	private var _bannerURL: URL? {
		_appStoreBannerURL ?? app.currentScreenshotURLs.first
	}
	
	var currentDownload: Download? {
		downloadManager.getDownload(by: app.currentUniqueId)
	}
	
	var source: ASRepository
	var app: ASRepository.App
	/// Picks this app instead of downloading it
	var choice: SourceChoice? = nil
	
    var body: some View {
		ScrollView {
			if #available(iOS 18, *) {
				_header().flexibleHeaderContent()
			} else {
				// Fixed-height banner slot (no pop-in when the
				// artwork lands), same top gradient as iOS 18.
				ZStack {
					Color(.secondarySystemBackground)
					if let bannerURL = _bannerURL {
						LazyImage(url: bannerURL) { state in
							if let image = state.image {
								image.resizable()
									.aspectRatio(contentMode: .fill)
							}
						}
					}
					LinearGradient(colors: [.black.opacity(0.35), .clear],
								   startPoint: .top, endPoint: .center)
				}
				.frame(maxWidth: .infinity)
				.frame(height: 220)
				.clipped()
			}
			Color.clear.frame(height: 0)
				.task(id: app.currentUniqueId) {
					_appStoreBannerURL = nil
					_appStoreScreenshots = []
					guard let bundleId = app.id else { return }
					async let banner = AppStoreHelper.bannerURL(for: bundleId)
					if app.currentScreenshotURLs.isEmpty {
						_appStoreScreenshots = await AppStoreHelper.screenshots(for: bundleId)
					}
					_appStoreBannerURL = await banner
				}
			
			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 10) {
					if let iconURL = app.iconURL {
						LazyImage(url: iconURL) { state in
							if let image = state.image {
								image.appIconStyle(size: 111, isCircle: false)
							} else {
								standardIcon
							}
						}
					} else {
						standardIcon
					}

					VStack(alignment: .leading, spacing: 2) {
						Text(app.currentName)
							.font(.title2)
							.fontWeight(.semibold)
							.foregroundColor(.primary)
						Text(app.currentDescription ?? .localized("An awesome application"))
							.font(.subheadline)
							.foregroundColor(.secondary)

						Spacer()

						HStack(spacing: 8) {
							Group {
								if let choice {
									SelectSourceButton(choice: choice)
								} else {
									DownloadButtonView(app: app, source: source)
								}
							}
							.layoutPriority(1)

							if let bundleId = app.id {
								Button {
									AppStoreHelper.openAppStore(for: bundleId) { result in
										if case .failure(let error) = result {
											DispatchQueue.main.async {
												let alert = UIAlertController(
													title: .localized("App Store Error"),
													message: error.localizedDescription,
													preferredStyle: .alert
												)
												alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))

												if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
												   let viewController = windowScene.windows.first?.rootViewController {
													viewController.present(alert, animated: true)
												}
											}
										}
									}
								} label: {
									ViewThatFits(in: .horizontal) {
										HStack(spacing: 4) {
											Image(systemName: "bag")
											Text(.localized("App Store"))
												.lineLimit(1)
										}
										Image(systemName: "bag")
									}
									.font(.headline.bold())
									.foregroundStyle(Color.accentColor)
									.padding(.horizontal, 16)
									.padding(.vertical, 6)
									.background(Color(uiColor: .quaternarySystemFill))
									.clipShape(Capsule())
								}
								.buttonStyle(.borderless)
							}
						}
					}
					.lineLimit(2)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				
				Divider()
				_infoPills(app: app)
				Divider()

                let screenshotURLs = _displayScreenshotURLs
                if !screenshotURLs.isEmpty {
                    NBSection(.localized("Screenshots")) {
                        _screenshots(screenshotURLs: screenshotURLs)
                    }
                    
                    Divider()
                }
				
				if
					let currentVer = app.currentVersion,
					let whatsNewDesc = app.currentAppVersion?.localizedDescription
				{
					NBSection(.localized("What's New")) {
						AppVersionInfo(
							version: currentVer,
							date: app.currentDate?.date,
							description: whatsNewDesc
						)
                        if let versions = app.versions {
                            NavigationLink(
                                destination: VersionHistoryView(app: app, source: source, versions: versions)
                                    .navigationTitle(.localized("Version History"))
                                    .navigationBarTitleDisplayMode(.large)
                            ) {
                                Text(.localized("Version History"))
                            }
                        }
					}
					
					Divider()
				}
				
				if let appDesc = app.cleanedLocalizedDescription {
					NBSection(.localized("Description")) {
						VStack(alignment: .leading, spacing: 2) {
							ExpandableText(text: appDesc, lineLimit: 3)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}

					ForEach(app.descriptionLinks) { link in
						Button {
							link.tag.open(link.url)
						} label: {
							HStack {
								Image(systemName: link.tag.symbol)
									.foregroundColor(.accentColor)
								Text(link.tag.title)
									.foregroundColor(.primary)
								Spacer()
								Image(systemName: "arrow.up.right")
									.foregroundColor(.secondary)
									.font(.caption)
							}
						}
						.buttonStyle(.plain)
					}

					Divider()
				}
                
                NBSection(.localized("Information")) {
                    VStack(spacing: 12) {
                        if let sourceName = source.name {
                            _infoRow(title: .localized("Source"), value: sourceName)
                        }

						if let developer = app.developer {
							_infoRow(title: .localized("Developer"), value: developer)
						}

						if let size = app.size {
							_infoRow(title: .localized("Size"), value: size.formattedByteCount)
						}

						if let category = app.category {
                            _infoRow(title: .localized("Category"), value: category.capitalized)
						}

						if let version = app.currentVersion {
							_infoRow(title: .localized("Version"), value: version)
						}

						if let date = app.currentDate?.date {
							_infoRow(title: .localized("Updated"), value: DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none))
						}

						_infoRow(
							title: .localized("Minimum iOS"),
							value: _minimumOSVersion.map { "iOS \($0)" } ?? .localized("Not specified")
						)

						_compatibilityRow

						if !_languageNames.isEmpty {
							VStack(alignment: .leading, spacing: 4) {
								Text(.localized("Languages"))
									.foregroundStyle(.secondary)
								Text(_languageNames.joined(separator: ", "))
							}
							.frame(maxWidth: .infinity, alignment: .leading)
							Divider()
						}

						if let bundleId = app.id {
							_infoRow(title: .localized("Identifier"), value: bundleId)
						}

						if let bundleId = app.id {
							Button {
								AppStoreHelper.openAppStore(for: bundleId) { result in
									if case .failure(let error) = result {
										DispatchQueue.main.async {
											let alert = UIAlertController(
												title: .localized("App Store Error"),
												message: error.localizedDescription,
												preferredStyle: .alert
											)
											alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))

											if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
											   let viewController = windowScene.windows.first?.rootViewController {
												viewController.present(alert, animated: true)
											}
										}
									}
								}
							} label: {
								HStack {
									Image(systemName: "bag")
										.foregroundColor(.accentColor)
									Text(.localized("View on App Store"))
										.foregroundColor(.primary)
									Spacer()
									Image(systemName: "arrow.up.right")
										.foregroundColor(.secondary)
										.font(.caption)
								}
							}
							.buttonStyle(.plain)
						}
					}
                }
				
				if !_moreFromDeveloper.isEmpty, let developer = app.developer {
					NBSection(.localized("More by %@", arguments: developer)) {
						_relatedRow(_moreFromDeveloper)
					}
					Divider()
				}

				if !_moreFromSourceDeduped.isEmpty {
					NBSection(.localized("More from %@", arguments: source.name ?? .localized("this source"))) {
						_relatedRow(_moreFromSourceDeduped.map { RelatedApp(source: source, app: $0) })
					}
					Divider()
				}

				if let appPermissions = app.appPermissions {
					NBSection(.localized("Permissions")) {
						Group {
							if let entitlements = appPermissions.entitlements {
								NBTitleWithSubtitleView(
									title: .localized("Entitlements"),
									subtitle: entitlements.map(\.name).joined(separator: "\n")
								)
							} else {
								Text(.localized("No Entitlements listed."))
									.font(.subheadline)
									.foregroundStyle(.secondary)
							}
							if let privacyItems = appPermissions.privacy {
								ForEach(privacyItems, id: \.self) { item in
									NBTitleWithSubtitleView(
										title: item.name,
										subtitle: item.usageDescription
									)
								}
							} else {
								Text(.localized("No Privacy Permissions listed."))
									.font(.subheadline)
									.foregroundStyle(.secondary)
							}
						}
						.padding()
						.background(
							RoundedRectangle(cornerRadius: 18, style: .continuous)
								.fill(Color(.quaternarySystemFill))
						)
					}
					Divider()
				}

				_watchRow
			}
			.padding([.horizontal, .bottom])
			.padding(.top, {
				if #available(iOS 18, *) {
					8
				} else {
					0
				}
			}())
		}
		.flexibleHeaderScrollView()
		.shouldSetInset()
		.toolbar {
			NBToolbarButton(
				_collections.isFavorite(app, in: source) ? .localized("Unfavorite") : .localized("Favorite"),
				systemImage: _collections.isFavorite(app, in: source) ? "star.fill" : "star",
				placement: .topBarTrailing
			) {
				_collections.toggleFavorite(app, in: source)
			}
			NBToolbarButton(
				.localized("Share"),
				systemImage: "square.and.arrow.up",
				placement: .topBarTrailing
			) {
				let sharedString = """
				\(app.currentName) - \(app.currentVersion ?? "0")
				\(app.currentDescription ?? .localized("An awesome application"))
				---
				\(source.website?.absoluteString ?? source.name ?? "")
				"""
				UIActivityViewController.show(activityItems: [sharedString])
			}
		}
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			let screenshotURLs = _displayScreenshotURLs
			if !screenshotURLs.isEmpty {
				ScreenshotPreviewView(
					screenshotURLs: screenshotURLs,
					initialIndex: _selectedScreenshotIndex
				)
			}
		}
		.task(id: app.currentUniqueId) {
			await _loadRelatedAndMetadata()
		}
		.onChange(of: appNavigationManager.pendingAppNavigation) { pending in
            // if a new navigation is waiting, pop back so SourceAppsView can handle it
            if pending != nil {
                dismiss()
            }
        }
    }
	
	var standardIcon: some View {
		Image("App_Unknown").appIconStyle(size: 111, isCircle: false)
	}
	
	/// Neutral banner placeholder while artwork loads (or when
	/// none exists) — never a blown-up placeholder icon.
	var standardHeader: some View {
		Color(.secondarySystemBackground)
			.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
	}
}

// MARK: - SourceAppsDetailView (Extension): Builders
extension SourceAppsDetailView {
	@available(iOS 18.0, *)
	@ViewBuilder
	private func _header() -> some View {
		ZStack {
			if let bannerURL = _bannerURL {
				LazyImage(url: bannerURL) { state in
					if let image = state.image {
						image.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
							.clipped()
					} else {
						standardHeader
					}
				}
			} else {
				standardHeader
			}

			// Light top gradient only, so the toolbar buttons stay
			// readable over the real banner artwork.
			LinearGradient(
				gradient: Gradient(colors: [
					Color.black.opacity(0.45),
					Color.black.opacity(0)
				]),
				startPoint: .top,
				endPoint: .center
			)
		}
	}
	
	@ViewBuilder
	private func _infoPills(app: ASRepository.App) -> some View {
		let pillItems = _buildPills(from: app)
		HStack(spacing: 6) {
			ForEach(pillItems.indices, id: \.hashValue) { index in
				let pill = pillItems[index]
				NBPillView(
					title: pill.title,
					icon: pill.icon,
					color: pill.color,
					index: index,
					count: pillItems.count
				)
			}
		}
	}
	
	// MARK: Watchlist

	@ViewBuilder
	private var _watchRow: some View {
		let watching = _watchlist.isWatching(app, in: source)
		VStack(alignment: .leading, spacing: 4) {
			Button {
				Task {
					let authorized = await _watchlist.toggle(app, in: source)
					_watchNotificationsDenied = authorized == false
				}
			} label: {
				HStack(spacing: 12) {
					Image(systemName: watching ? "bell.fill" : "bell")
						.foregroundStyle(Color.accentColor)
						.frame(width: 36, height: 36)
						.background(Color.accentColor.opacity(0.15),
									in: RoundedRectangle(cornerRadius: 10, style: .continuous))
					VStack(alignment: .leading, spacing: 2) {
						Text(.localized("Notify me when this app updates"))
							.font(.headline)
							.foregroundColor(.primary)
						Text(watching
							? .localized("You'll get a notification when a newer version lands.")
							: .localized("Get a notification when a newer version lands in this source."))
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					Spacer()
					if watching {
						Image(systemName: "checkmark.circle.fill")
							.foregroundStyle(.green)
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			if watching && _watchNotificationsDenied {
				Label(.localized("Notifications are off for WasmSign — turn them on in iOS Settings to get the alert."),
					  systemImage: "exclamationmark.triangle.fill")
					.font(.caption)
					.foregroundStyle(.orange)
			} else if watching && !UpdateNotifications.isEnabled {
				Label(.localized("Update notifications are turned off in Settings, so this watch won't alert you yet."),
					  systemImage: "exclamationmark.triangle.fill")
					.font(.caption)
					.foregroundStyle(.orange)
			}
		}
	}

	// MARK: Minimum iOS / compatibility / languages

	/// Source-declared minimum iOS, falling back to the App Store listing.
	private var _minimumOSVersion: String? {
		if let min = app.currentAppVersion?.minOSVersion {
			return min.patchVersion == 0
				? "\(min.majorVersion).\(min.minorVersion)"
				: min.description
		}
		return _metadata.minimumOSVersion
	}

	private var _languageNames: [String] {
		AppMetadataLookup.languageNames(for: _metadata.languages)
	}

	@ViewBuilder
	private var _compatibilityRow: some View {
		let deviceVersion = UIDevice.current.systemVersion
		HStack {
			Text(.localized("Compatibility"))
				.foregroundStyle(.secondary)
			Spacer()
			if let minimum = _minimumOSVersion {
				if Self._version(deviceVersion, isAtLeast: minimum) {
					Label(String.localized("Works on this device (iOS %@)", arguments: deviceVersion),
						  systemImage: "checkmark.circle.fill")
						.foregroundStyle(.green)
				} else {
					Label(String.localized("Needs iOS %@ — this device is on iOS %@", arguments: minimum, deviceVersion),
						  systemImage: "exclamationmark.triangle.fill")
						.foregroundStyle(.orange)
				}
			} else {
				Label(.localized("Unknown — the source doesn't say"),
					  systemImage: "questionmark.circle")
					.foregroundStyle(.secondary)
			}
		}
		.font(.subheadline)
		Divider()
	}

	private static func _version(_ version: String, isAtLeast minimum: String) -> Bool {
		let lhs = version.split(separator: ".").compactMap { Int($0) }
		let rhs = minimum.split(separator: ".").compactMap { Int($0) }
		for i in 0..<max(lhs.count, rhs.count) {
			let a = i < lhs.count ? lhs[i] : 0
			let b = i < rhs.count ? rhs[i] : 0
			if a != b { return a > b }
		}
		return true
	}

	// MARK: Related apps

	@ViewBuilder
	private func _relatedRow(_ related: [RelatedApp]) -> some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(alignment: .top, spacing: 14) {
				ForEach(related) { item in
					NavigationLink {
						SourceAppsDetailView(source: item.source, app: item.app)
					} label: {
						VStack(spacing: 6) {
							if let iconURL = item.app.iconURL {
								LazyImage(url: iconURL) { state in
									if let image = state.image {
										image.appIconStyle(size: 64, isCircle: false)
									} else {
										Image("App_Unknown").appIconStyle(size: 64, isCircle: false)
									}
								}
							} else {
								Image("App_Unknown").appIconStyle(size: 64, isCircle: false)
							}
							Text(item.app.currentName)
								.font(.caption.weight(.semibold))
								.foregroundColor(.primary)
								.lineLimit(2)
								.multilineTextAlignment(.center)
							if let version = item.app.currentVersion {
								Text("v\(version)")
									.font(.caption2)
									.foregroundStyle(.secondary)
							}
						}
						.frame(width: 84)
					}
					.buttonStyle(.plain)
				}
			}
			.padding(.horizontal)
			.compatScrollTargetLayout()
		}
		.compatScrollTargetBehavior()
		.padding(.horizontal, -16)
	}

	private func _loadRelatedAndMetadata() async {
		// More from this source: same category first, then newest.
		let ownID = app.currentUniqueId
		let ownCategory = app.category?.lowercased()
		_moreFromSource = Array(
			source.apps
				.filter { $0.currentUniqueId != ownID }
				.sorted {
					let aSame = $0.category?.lowercased() == ownCategory && ownCategory != nil
					let bSame = $1.category?.lowercased() == ownCategory && ownCategory != nil
					if aSame != bSame { return aSame }
					return ($0.currentDate?.date ?? .distantPast) > ($1.currentDate?.date ?? .distantPast)
				}
				.prefix(30)
		)

		// More by this developer across every loaded source. Scanned once
		// per app page off the main thread — catalogs can be huge.
		if let developer = app.developer?.trimmingCharacters(in: .whitespaces), !developer.isEmpty {
			let repos = Array(SourcesViewModel.shared.sources.values)
			let ownSourceID = source.id
			let ownSourceName = source.name
			_moreFromDeveloper = await Task.detached(priority: .utility) {
				var seen = Set<String>()
				var out: [RelatedApp] = []
				for repo in repos {
					for candidate in repo.apps
					where candidate.developer?.caseInsensitiveCompare(developer) == .orderedSame {
						// Skip this very app in this very source; the same
						// app from another source is still a useful row.
						if candidate.currentUniqueId == ownID,
						   repo.id == ownSourceID, repo.name == ownSourceName {
							continue
						}
						// One row per app, whichever source wins.
						let key = candidate.id ?? candidate.currentName.lowercased()
						guard seen.insert(key).inserted else { continue }
						out.append(RelatedApp(source: repo, app: candidate))
					}
				}
				return Array(
					out.sorted {
						($0.app.currentDate?.date ?? .distantPast) > ($1.app.currentDate?.date ?? .distantPast)
					}
					.prefix(15)
				)
			}.value
		}

		if let bundleID = app.id {
			_metadata = await AppMetadataLookup.metadata(for: bundleID)
		}
	}

	private func _buildPills(from app: ASRepository.App) -> [NBPillItem] {
		var pills: [NBPillItem] = []

		if let version = app.currentVersion {
			pills.append(NBPillItem(title: version, icon: "tag", color: Color.accentColor))
		}

		if let minimum = _minimumOSVersion {
			pills.append(NBPillItem(title: "iOS \(minimum)+", icon: "iphone", color: .secondary))
		}
		
		if let size = app.size {
			pills.append(NBPillItem(title: size.formattedByteCount, icon: "archivebox", color: .secondary))
		}
		
		return pills
	}
	
	@ViewBuilder
	private func _infoRow(title: String, value: String) -> some View {
		LabeledContent(title, value: value)
			.contextMenu {
				Button {
					UIPasteboard.general.string = value
				} label: {
					Label(.localized("Copy"), systemImage: "doc.on.doc")
				}
			}
		Divider()
	}
	
	@ViewBuilder
	private func _screenshots(screenshotURLs: [URL]) -> some View {
		// App Store-style snap carousel, bleeding to the screen edges;
		// tapping a card opens the fullscreen viewer at that screenshot.
		AppStoreScreenshotCarousel(screenshotURLs: screenshotURLs) { index in
			_selectedScreenshotIndex = index
			_isScreenshotPreviewPresented = true
		}
		.padding(.horizontal, -16)
	}
}

// MARK: - ASRepository.App Link Tag Helpers
extension ASRepository.App {
	var descriptionLinks: [TaggedLink] {
		LinkTagParser.links(in: localizedDescription)
	}

	var cleanedLocalizedDescription: String? {
		LinkTagParser.strip(from: localizedDescription)
	}
}
