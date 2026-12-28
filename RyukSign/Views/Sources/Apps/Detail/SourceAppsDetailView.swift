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
	@Environment(\.colorScheme) private var _colorScheme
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
		ZStack(alignment: .top) {
		_pageBackground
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
				.frame(height: 300)
				.clipped()
				.mask(
					LinearGradient(
						stops: [.init(color: .black, location: 0),
								.init(color: .black, location: 0.72),
								.init(color: .clear, location: 1)],
						startPoint: .top, endPoint: .bottom)
				)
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
							.font(.title)
							.fontWeight(.bold)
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
									.foregroundStyle(Color.primary)
									.padding(.horizontal, 18)
									.frame(minHeight: 38)
									.wasmGlassButton(corner: 14)
								}
								.buttonStyle(.borderless)
							}
						}
					}
					.lineLimit(2)
					.frame(maxWidth: .infinity, alignment: .leading)
				}

				Divider()
				_infoStrip
				Divider()

				if !_events.isEmpty {
					NBSection(.localized("Events")) {
						ForEach(_events) { event in
							_eventCard(event)
						}
					}
					Divider()
				}

				if
					let currentVer = app.currentVersion ?? _metadata.version,
					let whatsNewDesc = app.currentAppVersion?.localizedDescription ?? _metadata.releaseNotes
				{
					NBSection(.localized("What's New")) {
						AppVersionInfo(
							version: currentVer,
							date: app.currentDate?.date ?? _metadata.releaseDate,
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

                let screenshotURLs = _displayScreenshotURLs
                if !screenshotURLs.isEmpty {
                    NBSection(.localized("Screenshots")) {
                        _screenshots(screenshotURLs: screenshotURLs)
                    }

                    Divider()
                }

				if let appDesc = app.cleanedLocalizedDescription ?? _metadata.appDescription {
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

				if let rating = _metadata.rating {
					NBSection(.localized("Ratings & Reviews")) {
						HStack(alignment: .firstTextBaseline, spacing: 12) {
							Text(String(format: "%.1f", rating))
								.font(.system(size: 56, weight: .bold, design: .rounded))
							VStack(alignment: .leading, spacing: 4) {
								_stars(rating)
								if let count = _metadata.ratingCount {
									Text(String.localized("%@ Ratings", arguments: Self._compactCount(count)))
										.font(.subheadline)
										.foregroundStyle(.secondary)
								}
								Text(.localized("From the App Store listing"))
									.font(.caption)
									.foregroundStyle(.secondary)
							}
							Spacer()
						}
					}
					Divider()
				}

                NBSection(.localized("Information")) {
                    VStack(spacing: 12) {
                        if let sourceName = source.name {
                            _infoRow(title: .localized("Source"), value: sourceName)
                        }

						if let developer = app.developer ?? _metadata.developer {
							_infoRow(title: .localized("Developer"), value: developer)
						}

						if let seller = _metadata.sellerName, seller != (app.developer ?? _metadata.developer) {
							_infoRow(title: .localized("Seller"), value: seller)
						}

						if let size = app.size {
							_infoRow(title: .localized("Size"), value: size.formattedByteCount)
						} else if let bytes = _metadata.fileSizeBytes {
							_infoRow(title: .localized("Size"), value: bytes.formattedByteCount)
						}

						if let category = app.category ?? _metadata.genre {
                            _infoRow(title: .localized("Category"), value: category.capitalized)
						}

						if let age = _metadata.ageRating {
							_infoRow(title: .localized("Age Rating"), value: age)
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
		.scrollContentBackground(.hidden)
		.shouldSetInset()
		}
		// One overlay anchored to the physical top of the screen.
		// As a ZStack sibling it inherited whatever top safe-area
		// inset the pushing tab had — from Search that inset still
		// includes the hidden navigation bar + search drawer, so
		// the bar (and its star/share pill) landed far below the
		// status bar, unlike every other entry point.
		.overlay(alignment: .top) { _topBar }
		.toolbar(.hidden, for: .navigationBar)
		// Hiding the navigation bar makes SwiftUI/UIKit disable the
		// native interactive pop gesture, so edge-swipe back died on
		// this page. Re-enable it underneath the hidden bar; UIKit
		// puts the gesture on the leading edge, so it follows the
		// layout direction (left edge in LTR, right edge in RTL).
		.background(InteractivePopEnabler())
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

	/// Whole-page background taken from the banner itself: the
	/// same artwork, decoded tiny and heavily blurred, under a
	/// wash of the app's tint and a readability scrim, so the
	/// banner melts into the page and every section below sits
	/// on the app's own colours (the movie-page look). Falls
	/// back to the blurred icon, then the tint alone — never a
	/// plain system background while artwork exists. Dark mode
	/// scrims toward black, light mode toward white, so primary
	/// and secondary text stay readable over any artwork.
	@ViewBuilder
	private var _pageBackground: some View {
		let light = _colorScheme != .dark
		let tint = app.tintColor ?? Color.indigo
		ZStack {
			LinearGradient(
				colors: [tint.opacity(light ? 0.55 : 0.95),
						 Color(.systemBackground)],
				startPoint: .top, endPoint: .bottom)
			if let url = _bannerURL ?? app.iconURL {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
							.frame(maxWidth: .infinity,
								   maxHeight: .infinity, alignment: .top)
							.transition(.opacity)
					}
				}
				.processors([.resize(width: 80)])
				.blur(radius: 14)
				.saturation(light ? 0.85 : 1.15)
				.opacity(light ? 0.65 : 0.95)
				.id(url)
			}
			LinearGradient(
				colors: [tint.opacity(light ? 0.18 : 0.30),
						 tint.opacity(light ? 0.06 : 0.12), .clear],
				startPoint: .top, endPoint: .bottom)
			LinearGradient(
				colors: light
					? [.white.opacity(0.30), .white.opacity(0.68),
					   .white.opacity(0.90)]
					: [.black.opacity(0.10), .black.opacity(0.42),
					   .black.opacity(0.74)],
				startPoint: .top, endPoint: .bottom)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipped()
		.drawingGroup()
		.ignoresSafeArea()
		.animation(.easeInOut(duration: 0.35), value: _bannerURL)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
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
		// The banner's bottom edge melts into the page
		// background (the same artwork, blurred) instead of
		// ending on a hard line.
		.mask(
			LinearGradient(
				stops: [.init(color: .black, location: 0),
						.init(color: .black, location: 0.72),
						.init(color: .clear, location: 1)],
				startPoint: .top, endPoint: .bottom)
		)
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

	// MARK: App Store clone pieces

	/// Glass back / star / share over the banner, like the App Store.
	@ViewBuilder
	private var _topBar: some View {
		HStack {
			Button { dismiss() } label: {
				Image(systemName: "chevron.backward")
					.font(.headline.bold())
					.foregroundStyle(.white)
					.frame(width: 44, height: 44)
					.wasmGlassButton(corner: 22)
			}
			.buttonStyle(.plain)
			.accessibilityLabel(.localized("Back"))
			Spacer()
			HStack(spacing: 4) {
				Button { _collections.toggleFavorite(app, in: source) } label: {
					Image(systemName: _collections.isFavorite(app, in: source) ? "star.fill" : "star")
						.font(.headline)
						.foregroundStyle(.white)
						.frame(width: 40, height: 44)
						.contentShape(Rectangle())
				}
				.accessibilityLabel(_collections.isFavorite(app, in: source) ? .localized("Unfavorite") : .localized("Favorite"))
				Button {
					let sharedString = """
					\(app.currentName) - \(app.currentVersion ?? "0")
					\(app.currentDescription ?? .localized("An awesome application"))
					---
					\(source.website?.absoluteString ?? source.name ?? "")
					"""
					UIActivityViewController.show(activityItems: [sharedString])
				} label: {
					Image(systemName: "square.and.arrow.up")
						.font(.headline)
						.foregroundStyle(.white)
						.frame(width: 40, height: 44)
						.contentShape(Rectangle())
				}
				.accessibilityLabel(.localized("Share"))
			}
			.padding(.horizontal, 8)
			.frame(height: 44)
			// Container surface: star/share inside are the buttons.
			.wasmGlassSurface(corner: 22)
		}
		.frame(height: 44)
		.padding(.horizontal, 16)
		.padding(.top, Self._statusBarHeight + 8)
		.frame(maxWidth: .infinity, alignment: .top)
		.fixedSize(horizontal: false, vertical: true)
		.ignoresSafeArea(edges: .top)
	}

	/// Physical status-bar height, independent of the pushing
	/// tab's safe area (Search's includes nav bar + drawer).
	private static var _statusBarHeight: CGFloat {
		UIApplication.shared.connectedScenes
			.compactMap { ($0 as? UIWindowScene)?.statusBarManager?.statusBarFrame.height }
			.first ?? 47
	}

	/// Source news pinned to this app = App Store "Events".
	/// Real source data only; empty when the source has none.
	private var _events: [ASRepository.News] {
		guard let id = app.id else { return [] }
		return (source.news ?? []).filter { $0.appID == id }
	}

	@ViewBuilder
	private func _eventCard(_ event: ASRepository.News) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			if let imageURL = event.imageURL ?? event.allImageURLs.first {
				LazyImage(url: imageURL) { state in
					if let image = state.image {
						image.resizable().aspectRatio(contentMode: .fill)
					} else {
						Color(.secondarySystemBackground)
					}
				}
				.frame(height: 200)
				.frame(maxWidth: .infinity)
				.clipped()
				.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
			}
			Text(event.title).font(.headline)
			if !event.caption.isEmpty {
				Text(event.caption)
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
		}
		.onTapGesture {
			if let url = event.url { UIApplication.shared.open(url) }
		}
	}

	/// Single App Store info strip: version / minimum iOS / ratings /
	/// age / category / developer / language / size. The old version
	/// and iOS pills live here as strip cells, in the same App Store
	/// identity (uppercase header, bold value, caption footer, hairline
	/// dividers) — one row only. App Store data when listed, source
	/// data as fallback, cells omitted when neither knows — never faked.
	@ViewBuilder
	private var _infoStrip: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 0) {
				if let version = app.currentVersion ?? _metadata.version {
					_stripCell(header: .localized("Version"), value: version,
							   footer: nil, stars: nil)
				}
				if let minimum = _minimumOSVersion {
					_stripCell(header: .localized("Minimum iOS"), value: "\(minimum)+",
							   footer: "iOS", stars: nil)
				}
				if let rating = _metadata.rating {
					_stripCell(
						header: _metadata.ratingCount.map { String.localized("%@ Ratings", arguments: Self._compactCount($0)) } ?? .localized("Ratings"),
						value: String(format: "%.1f", rating),
						footer: nil, stars: rating)
				}
				if let age = _metadata.ageRating {
					_stripCell(header: .localized("Age Rating"), value: age,
							   footer: .localized("Years"), stars: nil)
				}
				if let category = app.category ?? _metadata.genre {
					_stripCell(header: .localized("Category"), value: nil,
							   footer: category.capitalized, stars: nil, symbol: "square.grid.2x2")
				}
				if let developer = app.developer ?? _metadata.developer {
					_stripCell(header: .localized("Developer"), value: nil,
							   footer: developer, stars: nil, symbol: "person.crop.square")
				}
				if let language = _languageNames.first {
					_stripCell(header: .localized("Language"), value: _languageNames.count > 1 ? "+\(_languageNames.count - 1)" : language,
							   footer: _languageNames.count > 1 ? language : nil, stars: nil)
				}
				if let size = app.size ?? _metadata.fileSizeBytes {
					_stripCell(header: .localized("Size"), value: size.formattedByteCount,
							   footer: nil, stars: nil)
				}
			}
			.padding(.horizontal)
		}
		.padding(.horizontal, -16)
	}

	@ViewBuilder
	private func _stripCell(header: String, value: String?, footer: String?,
							stars: Double?, symbol: String? = nil) -> some View {
		VStack(spacing: 3) {
			Text(header.uppercased())
				.font(.caption2.weight(.semibold))
				.foregroundStyle(.secondary)
				.lineLimit(1)
			if let value {
				Text(value)
					.font(.title3.weight(.bold))
					.lineLimit(1)
			} else if let symbol {
				Image(systemName: symbol)
					.font(.title3)
					.foregroundStyle(.secondary)
					.frame(height: 24)
			}
			if let stars {
				_stars(stars).font(.caption2)
			} else if let footer {
				Text(footer)
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			} else {
				// Reserve the footer line so cells without one
				// (version, size) stay aligned with the rest.
				Text(verbatim: " ")
					.font(.caption)
					.hidden()
			}
		}
		.frame(minWidth: 96)
		.padding(.vertical, 4)
		.overlay(alignment: .trailing) {
			Divider().frame(height: 44)
		}
	}

	@ViewBuilder
	private func _stars(_ rating: Double) -> some View {
		HStack(spacing: 2) {
			ForEach(1...5, id: \.self) { i in
				Image(systemName: rating >= Double(i) - 0.25 ? "star.fill"
					  : (rating >= Double(i) - 0.75 ? "star.leadinghalf.filled" : "star"))
					.foregroundStyle(.secondary)
			}
		}
	}

	private static func _compactCount(_ count: Int) -> String {
		switch count {
		case ..<1_000: return "\(count)"
		case ..<1_000_000: return String(format: "%.1fK", Double(count) / 1_000)
		default: return String(format: "%.1fM", Double(count) / 1_000_000)
		}
	}

}

/// Restores the native interactive pop (edge-swipe back) that
/// hiding the navigation bar disables. The gesture itself is
/// UIKit's own, so its edge follows the layout direction:
/// swipe from the left in LTR, from the right in RTL.
private struct InteractivePopEnabler: UIViewRepresentable {
	func makeCoordinator() -> Coordinator { Coordinator() }

	func makeUIView(context: Context) -> ProbeView {
		let view = ProbeView()
		view.isUserInteractionEnabled = false
		view.onWindow = { [weak view] in
			guard let view else { return }
			context.coordinator.enable(from: view)
		}
		return view
	}

	func updateUIView(_ view: ProbeView, context: Context) {
		// SwiftUI may re-disable the gesture when the hidden bar is
		// re-applied; re-assert after this update pass settles.
		DispatchQueue.main.async { context.coordinator.enable(from: view) }
	}

	final class ProbeView: UIView {
		var onWindow: (() -> Void)?
		override func didMoveToWindow() {
			super.didMoveToWindow()
			if window != nil { onWindow?() }
		}
	}

	final class Coordinator: NSObject, UIGestureRecognizerDelegate {
		// Shared so the gesture's (weak) delegate outlives this page;
		// its only rule — never pop the root — is safe stack-wide.
		static let shared = Coordinator()
		private weak var navigationController: UINavigationController?

		func enable(from view: UIView) {
			guard
				let controller = view.nearestViewController,
				let navigation = controller.navigationController,
				let gesture = navigation.interactivePopGestureRecognizer
			else { return }
			Self.shared.navigationController = navigation
			gesture.isEnabled = true
			// The stock delegate refuses to begin while the bar is
			// hidden; ours only refuses at the root of the stack.
			gesture.delegate = Self.shared
		}

		func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
			(navigationController?.viewControllers.count ?? 0) > 1
		}
	}
}

private extension UIView {
	var nearestViewController: UIViewController? {
		var responder: UIResponder? = self
		while let current = responder {
			if let controller = current as? UIViewController { return controller }
			responder = current.next
		}
		return nil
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
