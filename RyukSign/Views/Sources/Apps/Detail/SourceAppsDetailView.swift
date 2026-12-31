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
import NimbleExtensions
import Nuke
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@ObservedObject private var appNavigationManager = AppNavigationManager.shared
	@ObservedObject private var _collections = SourceCollections.shared
	@ObservedObject private var _watchlist = WatchlistManager.shared
    @Environment(\.dismiss) private var dismiss
	@Environment(\.colorScheme) private var _colorScheme
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	private var _isLandscape: Bool { _verticalSizeClass == .compact }
	@State private var _downloadProgress: Double = 0
	@State var cancellable: AnyCancellable? // Combine
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0
	@State private var _appStoreScreenshots: [URL] = []
	@State private var _appStoreBannerURL: URL?
	@State private var _metadata = AppMetadataLookup.Metadata()
	@State private var _reviews: [AppMetadataLookup.Review] = []
	@State private var _moreFromSource: [ASRepository.App] = []
	@State private var _moreFromDeveloper: [RelatedApp] = []
	@State private var _watchNotificationsDenied = false
	@State private var _watchSettingsOff = false
	@State private var _pullRefresh = HomePullRefreshModel()
	/// Colours sampled from this app's own icon (dominant,
	/// vibrant accent, secondary) — the page ambience.
	@State private var _iconPalette: [Color] = []
	private var _currentVer: String? { app.currentVersion ?? _metadata.version }
	private var _whatsNewDesc: String? { app.currentAppVersion?.localizedDescription ?? _metadata.releaseNotes }
	private var _appDescription: String? { app.cleanedLocalizedDescription ?? _metadata.appDescription }
	private var _developerName: String? { app.developer ?? _metadata.developer }
	private var _categoryName: String? { app.category ?? _metadata.genre }
	private var _headerDescription: String { app.currentDescription ?? String.localized("An awesome application") }
	private var _minimumOSRowValue: String { _minimumOSVersion.map { "iOS \($0)" } ?? String.localized("Not specified") }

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

	var source: ASRepository
	var app: ASRepository.App
	/// Picks this app instead of downloading it
	var choice: SourceChoice? = nil

    var body: some View {
		GeometryReader { geometry in
		ZStack(alignment: .top) {
		// GeometryReader stops at the safe area, so a background
		// sized to it ended above the tab bar and left a white
		// (light) / black (dark) strip behind the floating tab
		// buttons. Paint the full physical screen instead: safe
		// height plus both insets, shifted up by the top inset.
		_pageBackground(width: geometry.size.width,
						height: geometry.size.height
							+ geometry.safeAreaInsets.top
							+ geometry.safeAreaInsets.bottom)
			.offset(y: -geometry.safeAreaInsets.top)
			ScrollView {
				WasmPullMarker(model: _pullRefresh, space: "wasmAppDetailScroll")
				_bannerSection(width: geometry.size.width)
				_bannerTaskAnchor
				_detailContent(width: geometry.size.width)
					.padding(.bottom, 130)
			}
		.flexibleHeaderScrollView()
		.wasmPullRefresh(model: _pullRefresh, space: "wasmAppDetailScroll") {
			await _loadRelatedAndMetadata()
			await _loadIconPalette()
		}
		.frame(width: geometry.size.width)
		.clipped()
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
		.frame(width: geometry.size.width,
			   height: geometry.size.height,
			   alignment: .top)
		}
		.alert(String.localized("Notifications are off for WasmSign — turn them on in iOS Settings to get the alert."),
			   isPresented: $_watchNotificationsDenied) {
			Button(String.localized("OK"), role: .cancel) {}
		}
		.alert(String.localized("Update notifications are turned off in Settings, so this watch won't alert you yet."),
			   isPresented: $_watchSettingsOff) {
			Button(String.localized("OK"), role: .cancel) {}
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
		.task(id: app.iconURL) {
			await _loadIconPalette()
		}
		.onChange(of: appNavigationManager.pendingAppNavigation) { pending in
            // if a new navigation is waiting, pop back so SourceAppsView can handle it
            if pending != nil {
                dismiss()
            }
        }
    }

	/// Whole-page background in the colours of THIS app's
	/// icon — same ambience as before (blurred artwork wash,
	/// tint gradient, readability scrim, banner melting into
	/// the page), but the palette is sampled from the icon
	/// itself: its dominant colour forms the base, its most
	/// vibrant colour glows from the top, a secondary colour
	/// answers from the bottom, and the blurred icon fills
	/// the page behind everything. Falls back to the source
	/// tint while the icon loads / when there is no icon.
	/// Dark scrims toward black, light toward white, so text
	/// stays readable over any icon.
	@ViewBuilder
	private func _pageBackground(width: CGFloat, height: CGFloat) -> some View {
		let light = _colorScheme != .dark
		let tint = app.tintColor ?? Color.indigo
		let dominant = _iconPalette.first ?? tint
		let accent = _iconPalette.count > 1 ? _iconPalette[1] : tint
		let secondary = _iconPalette.count > 2 ? _iconPalette[2] : dominant
		ZStack {
			LinearGradient(
				colors: [dominant.opacity(light ? 0.55 : 0.95),
						 secondary.opacity(light ? 0.35 : 0.70),
						 dominant.opacity(light ? 0.25 : 0.55)],
				startPoint: .top, endPoint: .bottom)
			if let url = app.iconURL {
				LazyImage(url: url) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
							.frame(width: width, height: height)
							.clipped()
							.transition(.opacity)
					}
				}
				.processors([.resize(width: 80)])
				.blur(radius: 18)
				.saturation(light ? 0.9 : 1.2)
				.opacity(light ? 0.5 : 0.8)
				.id(url)
			}
			// Icon-colour glows: vibrant accent top-leading,
			// secondary bottom-trailing — the ambience.
			RadialGradient(
				colors: [accent.opacity(light ? 0.35 : 0.55), .clear],
				center: .topLeading, startRadius: 0,
				endRadius: max(width, height) * 0.75)
			RadialGradient(
				colors: [secondary.opacity(light ? 0.28 : 0.45), .clear],
				center: .bottomTrailing, startRadius: 0,
				endRadius: max(width, height) * 0.8)
			LinearGradient(
				colors: light
					? [.white.opacity(0.22), .white.opacity(0.52),
					   .white.opacity(0.74)]
					: [.black.opacity(0.06), .black.opacity(0.34),
					   .black.opacity(0.62)],
				startPoint: .top, endPoint: .bottom)
		}
		.frame(width: width, height: height)
		.clipped()
		.drawingGroup()
		.ignoresSafeArea()
		.animation(.easeInOut(duration: 0.45), value: _iconPalette)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	/// Sample the icon's colours once per app (cached by URL
	/// across pages) and fade the ambience in.
	@MainActor
	private func _loadIconPalette() async {
		guard let url = app.iconURL else { _iconPalette = []; return }
		if let cached = IconPaletteCache.shared[url] {
			_iconPalette = cached
			return
		}
		let request = ImageRequest(url: url, processors: [.resize(width: 160)])
		guard let image = try? await ImagePipeline.shared.image(for: request),
			!Task.isCancelled else { return }
		let palette = IconPaletteExtractor.palette(from: image)
		guard !palette.isEmpty else { return }
		IconPaletteCache.shared[url] = palette
		withAnimation(.easeInOut(duration: 0.45)) { _iconPalette = palette }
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
	// MARK: Body sections (decomposed for the type checker)

	@ViewBuilder
	private func _bannerSection(width: CGFloat) -> some View {
		if #available(iOS 18, *) {
			_header(width: width).flexibleHeaderContent()
		} else {
			// Fixed-height banner slot (no pop-in when the
			// artwork lands), same top gradient as iOS 18.
			_legacyBanner(width: width)
		}
	}

	@ViewBuilder
	private func _legacyBanner(width: CGFloat) -> some View {
		// 300pt of banner is most of a ~390pt landscape
		// screen; landscape gets a 170pt strip instead.
		// (iOS 18's flexible header already scales with
		// window height: height/3.2.)
		let bannerHeight: CGFloat = _isLandscape ? 170 : 300
		ZStack {
			Color(.secondarySystemBackground)
			if let bannerURL = _bannerURL {
				LazyImage(url: bannerURL) { state in
					if let image = state.image {
						image.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(width: width, height: bannerHeight)
							.clipped()
					}
				}
					.processors([.resize(width: 1170)])
			}
			LinearGradient(colors: [.clear, .clear],
				startPoint: .top, endPoint: .center)
		}
			.frame(width: width, height: bannerHeight)
			.clipped()
			.mask(
			LinearGradient(
				stops: [.init(color: .black, location: 0),
						.init(color: .black, location: 0.72),
						.init(color: .clear, location: 1)],
				startPoint: .top, endPoint: .bottom)
		)
	}

	@ViewBuilder
	private var _bannerTaskAnchor: some View {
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
	}

	@ViewBuilder
	private func _detailContent(width: CGFloat) -> some View {
		LazyVStack(alignment: .leading, spacing: 10) {
			_appHeaderRow
			_infoStripSection
			_eventsSection
			_whatsNewSection
			_screenshotsSection
			_descriptionSection
			_ratingsSection
			_informationSection
			_moreByDeveloperSection
			_moreFromSourceSection
		}
			.padding([.horizontal, .bottom])
			.padding(.top, {
				if #available(iOS 18, *) {
					8
				} else {
					0
				}
			}())
			// Landscape: cap the reading column at 760 and
		// centre it under the full-bleed banner instead of
		// stretching text edge to edge. Portrait width is
		// under the cap, so it is unchanged.
		.frame(width: min(width, 760), alignment: .leading)
		.frame(maxWidth: .infinity, alignment: .center)
	}

	@ViewBuilder
	private var _appHeaderRow: some View {
		HStack(spacing: 10) {
			_appIcon
			_appTitleBlock
		}
			.frame(maxWidth: .infinity, alignment: .leading)
	}

	@ViewBuilder
	private var _appIcon: some View {
		if let iconURL = app.iconURL {
			LazyImage(url: iconURL) { state in
				if let image = state.image {
					image.appIconStyle(size: 111, isCircle: false)
				} else {
					standardIcon
				}
			}
				.processors([.resize(width: 333)])
		} else {
			standardIcon
		}
	}

	@ViewBuilder
	private var _appTitleBlock: some View {
		VStack(alignment: .leading, spacing: 2) {
			// Title always complete, never truncated: long
			// names step down in size and wrap chicly onto
			// two lines beside the icon.
			Text(app.currentName)
				.font(.wasm(size: app.currentName.count <= 18 ? 26
					: app.currentName.count <= 28 ? 22
					: app.currentName.count <= 42 ? 19 : 17,
					weight: .bold))
				.foregroundColor(.primary)
				.lineLimit(2)
				.lineSpacing(-2)
				.minimumScaleFactor(0.6)
				.fixedSize(horizontal: false, vertical: true)
			Text(verbatim: _headerDescription)
				.font(.wasm(.subheadline))
				.foregroundColor(.secondary)
				.lineLimit(2)
				.minimumScaleFactor(0.8)

			Spacer()

			_appActionRow
		}
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
			.layoutPriority(1)
	}

	@ViewBuilder
	private var _appActionRow: some View {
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
					_openAppStore(bundleId)
				} label: {
					ViewThatFits(in: .horizontal) {
						HStack(spacing: 4) {
							Image(systemName: "bag")
							Text(verbatim: .localized("App Store"))
								.lineLimit(1)
						}
						Image(systemName: "bag")
					}
						.font(.wasm(.headline).bold())
						.foregroundStyle(Color.primary)
						.padding(.horizontal, 18)
						.frame(minHeight: 38)
						.wasmGlassButton(corner: 14)
				}
					.buttonStyle(.borderless)
			}
		}
	}

	private func _openAppStore(_ bundleId: String) {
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
	}

	@ViewBuilder
	private var _infoStripSection: some View {
		Divider()
		_infoStrip
		Divider()
	}

	@ViewBuilder
	private var _eventsSection: some View {
		if !_events.isEmpty {
			NBSection(String.localized("Events")) {
				ForEach(_events) { event in
					_eventCard(event)
				}
			}
			Divider()
		}
	}

	@ViewBuilder
	private var _whatsNewSection: some View {
		if
		let currentVer = _currentVer,
		let whatsNewDesc = _whatsNewDesc
		{
			NBSection(String.localized("What's New")) {
				AppVersionInfo(
					version: currentVer,
					date: app.currentDate?.date ?? _metadata.releaseDate,
					description: whatsNewDesc
				)
				if let versions = app.versions {
					NavigationLink(
						destination: VersionHistoryView(app: app, source: source, versions: versions)
							.navigationTitle(String.localized("Version History"))
							.navigationBarTitleDisplayMode(.large)
					) {
						Text(verbatim: .localized("Version History"))
					}
				}
			}

			Divider()
		}
	}

	@ViewBuilder
	private var _screenshotsSection: some View {
		if !_displayScreenshotURLs.isEmpty {
			NBSection(String.localized("Screenshots")) {
				_screenshots(screenshotURLs: _displayScreenshotURLs)
			}

			Divider()
		}
	}

	@ViewBuilder
	private var _descriptionSection: some View {
		if let appDesc = _appDescription {
			NBSection(String.localized("Description")) {
				VStack(alignment: .leading, spacing: 2) {
					ExpandableText(text: appDesc)
				}
					.frame(maxWidth: .infinity, alignment: .leading)
			}

			ForEach(app.descriptionLinks) { link in
				_descriptionLink(link)
			}

			Divider()
		}
	}

	@ViewBuilder
	private func _descriptionLink(_ link: TaggedLink) -> some View {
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
					.font(.wasm(.caption))
			}
		}
			.buttonStyle(.plain)
	}

	@ViewBuilder
	private var _ratingsSection: some View {
		if _metadata.rating != nil || !_reviews.isEmpty {
			NBSection(String.localized("Ratings & Reviews")) {
				VStack(alignment: .leading, spacing: 14) {
					if let rating = _metadata.rating {
						HStack(alignment: .firstTextBaseline, spacing: 12) {
							Text(String(format: "%.1f", rating))
								.font(.wasm(size: 56, weight: .bold))
							VStack(alignment: .leading, spacing: 4) {
								_stars(rating)
								if let count = _metadata.ratingCount {
									Text(verbatim: String.localized("%@ Ratings", arguments: Self._compactCount(count)))
										.font(.wasm(.subheadline))
										.foregroundStyle(.secondary)
								}
								Text(verbatim: .localized("From the App Store listing"))
									.font(.wasm(.caption))
									.foregroundStyle(.secondary)
							}
							Spacer()
						}
					}
					_reviewCards
				}
			}
			Divider()
		}
	}

	/// 2–3 real App Store reviews side by side under the
	/// rating, App Store-style. Flat glass cards (no live
	/// blur per card — scrolling stays light); the row
	/// only exists when Apple actually returned reviews.
	@ViewBuilder
	private var _reviewCards: some View {
		if !_reviews.isEmpty {
			HStack(alignment: .top, spacing: 10) {
				ForEach(_reviews) { review in
					_reviewCard(review)
				}
			}
		}
	}

	private func _reviewCard(_ review: AppMetadataLookup.Review) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			if !review.title.isEmpty {
				Text(verbatim: review.title)
					.font(.wasm(.subheadline).weight(.semibold))
					.lineLimit(2)
			}
			_stars(Double(review.rating))
				.font(.wasm(.caption2))
			Text(verbatim: review.body)
				.font(.wasm(.caption))
				.foregroundStyle(.secondary)
				.lineLimit(6)
			Spacer(minLength: 0)
			VStack(alignment: .leading, spacing: 1) {
				Text(verbatim: review.author)
					.font(.wasm(.caption2).weight(.semibold))
					.lineLimit(1)
				if let date = review.date {
					Text(verbatim: date.formatted(date: .abbreviated, time: .omitted))
						.font(.wasm(.caption2))
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
			}
		}
		.padding(12)
		.frame(maxWidth: _reviews.count == 1 ? 280 : .infinity,
			   minHeight: 168, maxHeight: 168, alignment: .topLeading)
		.wasmGlassSurface(corner: 18)
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder
	private var _informationSection: some View {
		NBSection(String.localized("Information")) {
			VStack(spacing: 12) {
				_informationRowsPrimary
				_informationRowsSecondary
				_viewOnAppStoreRow
			}
		}
	}

	@ViewBuilder
	private var _informationRowsPrimary: some View {
		if let sourceName = source.name {
			_infoRow(title: .localized("Source"), value: sourceName)
		}

		if let developer = _developerName {
			_infoRow(title: .localized("Developer"), value: developer)
		}

		if let seller = _metadata.sellerName, seller != _developerName {
			_infoRow(title: .localized("Seller"), value: seller)
		}

		if let size = app.size {
			_infoRow(title: .localized("Size"), value: size.formattedByteCount)
		} else if let bytes = _metadata.fileSizeBytes {
			_infoRow(title: .localized("Size"), value: bytes.formattedByteCount)
		}

		if let category = _categoryName {
			_infoRow(title: .localized("Category"), value: category.capitalized)
		}
	}

	@ViewBuilder
	private var _informationRowsSecondary: some View {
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
			value: _minimumOSRowValue
		)

		_compatibilityRow

		if let bundleId = app.id {
			_infoRow(title: .localized("Identifier"), value: bundleId)
		}
	}

	@ViewBuilder
	private var _viewOnAppStoreRow: some View {
		if let bundleId = app.id {
			Button {
				_openAppStore(bundleId)
			} label: {
				HStack {
					Image(systemName: "bag")
						.foregroundColor(.accentColor)
					Text(verbatim: .localized("View on App Store"))
						.foregroundColor(.primary)
					Spacer()
					Image(systemName: "arrow.up.right")
						.foregroundColor(.secondary)
						.font(.wasm(.caption))
				}
			}
				.buttonStyle(.plain)
		}
	}

	@ViewBuilder
	private var _moreByDeveloperSection: some View {
		if !_moreFromDeveloper.isEmpty, let developer = app.developer {
			NBSection(String.localized("More by %@", arguments: developer)) {
				_relatedRow(_moreFromDeveloper)
			}
			Divider()
		}
	}

	@ViewBuilder
	private var _moreFromSourceSection: some View {
		if !_moreFromSourceDeduped.isEmpty {
			NBSection(String.localized("More from %@", arguments: source.name ?? String.localized("this source"))) {
				_relatedRow(_moreFromSourceDeduped.map { RelatedApp(source: source, app: $0) })
			}
			Divider()
		}
	}

	@available(iOS 18.0, *)
	@ViewBuilder
	private func _header(width: CGFloat) -> some View {
		ZStack {
			if let bannerURL = _bannerURL {
				LazyImage(url: bannerURL) { state in
					if let image = state.image {
						image.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(width: width)
							.frame(minHeight: 0, maxHeight: .infinity)
							.clipped()
					} else {
						standardHeader
					}
				}
					.processors([.resize(width: 1170)])
			} else {
				standardHeader
			}

		}
			.frame(width: width)
			.clipped()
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

/// Bell in the top glass pill, beside star and share — the
/// old "Notify me when this app updates" row at the very
/// bottom of the page is gone. Filled bell + green dot =
/// watching; tap toggles the same watchlist entry. The two
/// warnings the bottom row used to show inline (iOS
/// notifications denied / update alerts off in Settings)
/// now surface as alerts when the watch is switched on.
	@ViewBuilder
	private var _watchButton: some View {
		let watching = _watchlist.isWatching(app, in: source)
		Button {
			NBHaptic.selection()
			Task {
				let authorized = await _watchlist.toggle(app, in: source)
				if authorized == false {
					_watchNotificationsDenied = true
				} else if _watchlist.isWatching(app, in: source),
				!UpdateNotifications.isEnabled {
					_watchSettingsOff = true
				}
			}
		} label: {
			Image(systemName: watching ? "bell.fill" : "bell")
				.font(.wasm(.headline))
				.foregroundStyle(Color.primary)
				.frame(width: 40, height: 44)
				.overlay(alignment: .topTrailing) {
				if watching {
					Circle()
						.fill(.green)
						.frame(width: 8, height: 8)
						.offset(x: -6, y: 8)
				}
			}
				.contentShape(Rectangle())
		}
			.accessibilityLabel(String.localized("Notify me when this app updates"))
			.accessibilityValue(watching
			? String.localized("You'll get a notification when a newer version lands.")
			: String.localized("Get a notification when a newer version lands in this source."))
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
			Text(verbatim: .localized("Compatibility"))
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
				Label(String.localized("Unknown — the source doesn't say"),
					systemImage: "questionmark.circle")
					.foregroundStyle(.secondary)
			}
		}
			.font(.wasm(.subheadline))
			.lineLimit(2)
			.frame(maxWidth: .infinity, alignment: .leading)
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
			LazyHStack(alignment: .top, spacing: 14) {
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
									.processors([.resize(width: 192)])
							} else {
								Image("App_Unknown").appIconStyle(size: 64, isCircle: false)
							}
							Text(item.app.currentName)
								.font(.wasm(.caption).weight(.semibold))
								.foregroundColor(.primary)
								.lineLimit(2)
								.minimumScaleFactor(0.7)
								.multilineTextAlignment(.center)
							if let version = item.app.currentVersion {
								Text("v\(version)")
									.font(.wasm(.caption2))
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
			.frame(maxWidth: .infinity)
			.padding(.horizontal, -16)
	}

	private func _loadRelatedAndMetadata() async {
	// More from this source: same category first, then newest.
	// Off main with precomputed keys: sorting a huge catalog
	// here allocated a currentUniqueId + lowercased category
	// per comparison on the main thread and froze the push.
		let ownID = app.currentUniqueId
		let ownCategory = app.category?.lowercased()
		let catalog = source.apps
		_moreFromSource = await Task.detached(priority: .utility) {
			let keyed = catalog.compactMap { candidate -> (app: ASRepository.App, same: Bool, date: Date)? in
				guard candidate.currentUniqueId != ownID else { return nil }
				return (candidate,
						ownCategory != nil && candidate.category?.lowercased() == ownCategory,
						candidate.currentDate?.date ?? .distantPast)
			}
			return Array(
				keyed
					.sorted { a, b in
						if a.same != b.same { return a.same }
						return a.date > b.date
					}
					.prefix(30)
					.map { $0.app }
			)
		}.value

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
			// Reviews ride the same lookup (coalesced), so
			// the cards land with the rating, not after it.
			async let reviews = AppMetadataLookup.reviews(for: bundleID)
			_metadata = await AppMetadataLookup.metadata(for: bundleID)
			_reviews = await reviews
		}
	}

	@ViewBuilder
	private func _infoRow(title: String, value: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(title)
				.lineLimit(2)
				.minimumScaleFactor(0.8)
			Spacer(minLength: 12)
			Text(value)
				.foregroundStyle(.secondary)
				.lineLimit(2)
				.minimumScaleFactor(0.7)
				.multilineTextAlignment(.trailing)
		}
			.frame(maxWidth: .infinity, alignment: .leading)
			.contextMenu {
			Button {
				UIPasteboard.general.string = value
			} label: {
				Label(String.localized("Copy"), systemImage: "doc.on.doc")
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
			.frame(maxWidth: .infinity)
			.clipped()
			.padding(.horizontal, -16)
	}

// MARK: App Store clone pieces

/// Clear interactive glass back / bell / star / share over
/// the banner, like the App Store: glass harmonious with
/// the artwork/page behind it (never solid white), icons
/// adaptive primary ink — black in light mode, white in
/// dark, following colorScheme.
	@ViewBuilder
	private var _topBar: some View {
		HStack {
			Button { dismiss() } label: {
				Image(systemName: "chevron.backward")
					.font(.wasm(.headline).bold())
					.foregroundStyle(Color.primary)
					.frame(width: 44, height: 44)
					.wasmGlassButton(corner: 22, tone: .adaptive)
			}
				.buttonStyle(.plain)
				.accessibilityLabel(String.localized("Back"))
			Spacer()
			_topBarActions
		}
		.frame(height: 44)
		.padding(.horizontal, 16)
		.padding(.top, Self._statusBarHeight + 8)
		.frame(maxWidth: .infinity, alignment: .top)
		.fixedSize(horizontal: false, vertical: true)
		.ignoresSafeArea(edges: .top)
	}

	@ViewBuilder
	private var _topBarActions: some View {
		HStack(spacing: 4) {
			_watchButton
			Button { _collections.toggleFavorite(app, in: source) } label: {
				Image(systemName: _collections.isFavorite(app, in: source) ? "star.fill" : "star")
					.font(.wasm(.headline))
					.foregroundStyle(Color.primary)
					.frame(width: 40, height: 44)
					.contentShape(Rectangle())
			}
				.accessibilityLabel(_collections.isFavorite(app, in: source) ? String.localized("Unfavorite") : String.localized("Favorite"))
			Button {
				let sharedString = """
				\(app.currentName) - \(app.currentVersion ?? "0")
				\(app.currentDescription ?? String.localized("An awesome application"))
				---
				\(source.website?.absoluteString ?? source.name ?? "")
				"""
				UIActivityViewController.show(activityItems: [sharedString])
			} label: {
				Image(systemName: "square.and.arrow.up")
					.font(.wasm(.headline))
					.foregroundStyle(Color.primary)
					.frame(width: 40, height: 44)
					.contentShape(Rectangle())
			}
				.accessibilityLabel(String.localized("Share"))
		}
			.padding(.horizontal, 8)
			.frame(height: 44)
	// One clear interactive glass pill (.clear.interactive()
	// on iOS 26, clear material before), adaptive tone so
	// it harmonises with the banner/page in both modes;
	// bell/star/share inside are the buttons.
			.wasmGlassButton(corner: 22, tone: .adaptive)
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
				.processors([.resize(width: 1050)])
				.frame(height: 200)
				.frame(maxWidth: .infinity)
				.clipped()
				.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
			}
			Text(event.title).font(.wasm(.headline))
				.frame(maxWidth: .infinity, alignment: .leading)
			if !event.caption.isEmpty {
				Text(event.caption)
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.clipped()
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
					_infoStripCellsPrimary
					_infoStripCellsSecondary
			}
			.padding(.horizontal)
		}
		.frame(maxWidth: .infinity)
		.padding(.horizontal, -16)
	}

	@ViewBuilder
	private var _infoStripCellsPrimary: some View {
	if let version = _currentVer {
		_stripCell(header: .localized("Version"), value: version,
				   footer: nil, stars: nil)
	}
	if let minimum = _minimumOSVersion {
		_stripCell(header: .localized("Minimum iOS"), value: "\(minimum)+",
				   footer: "iOS", stars: nil)
	}
	if let rating = _metadata.rating {
		_stripCell(
			header: _metadata.ratingCount.map { String.localized("%@ Ratings", arguments: Self._compactCount($0)) } ?? String.localized("Ratings"),
			value: String(format: "%.1f", rating),
			footer: nil, stars: rating)
	}
	if let age = _metadata.ageRating {
		_stripCell(header: .localized("Age Rating"), value: age,
				   footer: .localized("Years"), stars: nil)
	}
	}

	@ViewBuilder
	private var _infoStripCellsSecondary: some View {
	if let category = _categoryName {
		_stripCell(header: .localized("Category"), value: nil,
				   footer: category.capitalized, stars: nil, symbol: "square.grid.2x2")
	}
	if let developer = _developerName {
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

	@ViewBuilder
	private func _stripCell(header: String, value: String?, footer: String?,
							stars: Double?, symbol: String? = nil) -> some View {
		VStack(spacing: 3) {
			Text(header.uppercased())
				.font(.wasm(.caption2).weight(.semibold))
				.foregroundStyle(.secondary)
				.lineLimit(2)
				.minimumScaleFactor(0.75)
				.multilineTextAlignment(.center)
			if let value {
				Text(value)
					.font(.wasm(.title3).weight(.bold))
					.lineLimit(2)
					.minimumScaleFactor(0.6)
					.multilineTextAlignment(.center)
			} else if let symbol {
				Image(systemName: symbol)
					.font(.wasm(.title3))
					.foregroundStyle(.secondary)
					.frame(height: 24)
			}
			if let stars {
				_stars(stars).font(.wasm(.caption2))
			} else if let footer {
				Text(footer)
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
					.lineLimit(2)
					.minimumScaleFactor(0.75)
					.multilineTextAlignment(.center)
			} else {
				// Reserve the footer line so cells without one
				// (version, size) stay aligned with the rest.
				Text(verbatim: " ")
					.font(.wasm(.caption))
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

// MARK: - Icon palette (app detail ambience)

/// Tiny per-URL cache so revisiting an app page paints its
/// icon colours on the first frame.
@MainActor
private final class IconPaletteCache {
	static let shared = IconPaletteCache()
	private var _store: [URL: [Color]] = [:]
	subscript(url: URL) -> [Color]? {
		get { _store[url] }
		set { _store[url] = newValue }
	}
}

/// Samples an app icon's own colours: the dominant colour,
/// the most vibrant accent distinct from it, and a
/// secondary colour distinct from both. Pixels are bucketed
/// coarsely (16 steps/channel) on a 40x40 downsample, so a
/// black icon with a teal glyph yields black + teal, and a
/// sunset icon yields its orange/pink — the page ambience
/// always comes from the icon the user opened.
private enum IconPaletteExtractor {
	private struct Bucket {
		var count = 0
		var r = 0.0, g = 0.0, b = 0.0
		var color: (r: Double, g: Double, b: Double) {
			(r / Double(count), g / Double(count), b / Double(count))
		}
	}

	static func palette(from image: UIImage) -> [Color] {
		let side = 40
		var pixels = [UInt8](repeating: 0, count: side * side * 4)
		guard let cgImage = image.cgImage,
			let context = CGContext(
				data: &pixels, width: side, height: side,
				bitsPerComponent: 8, bytesPerRow: side * 4,
				space: CGColorSpaceCreateDeviceRGB(),
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
		else { return [] }
		context.interpolationQuality = .medium
		context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

		var buckets: [Int: Bucket] = [:]
		for i in stride(from: 0, to: pixels.count, by: 4) {
			let a = Double(pixels[i + 3]) / 255
			guard a > 0.5 else { continue }
			// Un-premultiply so translucent edges keep hue.
			let r = min(1, Double(pixels[i]) / 255 / a)
			let g = min(1, Double(pixels[i + 1]) / 255 / a)
			let b = min(1, Double(pixels[i + 2]) / 255 / a)
			let key = (Int(r * 15) << 8) | (Int(g * 15) << 4) | Int(b * 15)
			var bucket = buckets[key] ?? Bucket()
			bucket.count += 1
			bucket.r += r; bucket.g += g; bucket.b += b
			buckets[key] = bucket
		}
		guard !buckets.isEmpty else { return [] }
		let all = Array(buckets.values)

		func distance(_ x: (r: Double, g: Double, b: Double),
					  _ y: (r: Double, g: Double, b: Double)) -> Double {
			sqrt(pow(x.r - y.r, 2) + pow(x.g - y.g, 2) + pow(x.b - y.b, 2))
		}
		func saturation(_ c: (r: Double, g: Double, b: Double)) -> Double {
			let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
			return hi == 0 ? 0 : (hi - lo) / hi
		}

		// Dominant: most pixels, full stop.
		let dominant = all.max { $0.count < $1.count }!.color
		// Accent: vibrant first (saturation squared), area
		// as a gentle tiebreak, must differ from dominant.
		let accent = all
			.filter { distance($0.color, dominant) > 0.22 }
			.max {
				pow(saturation($0.color), 2) * sqrt(Double($0.count))
					< pow(saturation($1.color), 2) * sqrt(Double($1.count))
			}?.color
		// Secondary: the next real colour, distinct from both.
		let secondary = all
			.filter { bucket in
				distance(bucket.color, dominant) > 0.22
					&& (accent.map { distance(bucket.color, $0) > 0.22 } ?? true)
			}
			.max { $0.count < $1.count }?.color

		return [dominant, accent, secondary].compactMap { $0 }
			.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
	}
}
