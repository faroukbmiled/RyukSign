//
//  SelfUpdateSheet.swift
//  RyukSign
//
//  Created by Ryuk on 05.07.2026.
//

import SwiftUI
import NimbleViews

// MARK: - Watusi-style What's New, glass and floating
//
// Mustafa's order 2026-12-30: exactly like Watusi's What's New
// (paged: What's New / More Features / Fixes & Improvements,
// outline icon + title + detail rows, Try It pills, Continue,
// Previous Versions) but glass and floating — and this is BOTH
// the update-available card and the post-update card. It must
// be completely soft and smooth, zero stutter:
//  - presentation/dismissal: one spring, transform + opacity
//    only (no layout animation, no animated shadows);
//  - paging: native TabView paging, finger-following, no
//    custom gesture math per frame;
//  - glass: ONE wasmGlassSurface for the whole card over a
//    readability floor (page-coloured fill, slider-driven
//    with a minimum, like the Downloads card) plus a dimmed
//    backdrop — the shared surface frost alone is ~13% at
//    the default clarity, so over a saturated hero the app
//    behind read straight through and collided with the
//    card's own text (v6.11 screenshot). No live backdrop
//    blur; rows and every button in the card are flat fills,
//    never a material/glassEffect per element — live
//    interactive glass on Update/Previous/Hide was a
//    backdrop pass per button on every paging/drag frame;
//  - pages are parsed once when the card is built, no fetch
//    or heavy work on present;
//  - Try It / Previous Versions navigate only after the
//    dismissal animation finishes;
//  - Reduce Motion: plain crossfade.
// The old card's heaviness (blurred sheen ellipse, stacked
// shadows, colourful shadowed tiles, double spring) is gone.

private let _watusiGreen = Color(red: 0.075, green: 0.66, blue: 0.42)
private let _watusiPill = Color(red: 0.145, green: 0.827, blue: 0.4)

/// Where a feature's Try It pill takes him.
private enum _TryDestination {
	case tab(TabEnum)
	case settings(SettingsRoute)

	@MainActor
	func open() {
		switch self {
		case .tab(let tab): TabSelectionObserver.shared.open(tab)
		case .settings(let route): AppNavigationManager.shared.openSettings(route)
		}
	}
}

/// One What's New row, Watusi style.
private struct _Feature: Identifiable {
	let id: Int
	let title: String
	let detail: String
	let isFix: Bool
	let isMore: Bool

	var icon: String {
		let text = (title + " " + detail).lowercased()
		switch true {
		case text.contains("tweak") || text.contains("تويك"): return "wrench.and.screwdriver"
		case text.contains("telegram") || text.contains("تيليجرام"): return "paperplane"
		case text.contains("librar") || text.contains("مكتبة"): return "books.vertical"
		case text.contains("categor") || text.contains("تصنيف"): return "square.grid.2x2"
		case text.contains("game") || text.contains("ألعاب"): return "gamecontroller"
		case text.contains("notif") || text.contains("إشعار"): return "bell.badge"
		case text.contains("tab bar") || text.contains("تاب بار"): return "rectangle.split.3x1"
		case text.contains("glass") || text.contains("transparen") || text.contains("زجاج") || text.contains("شفافية"): return "circle.hexagongrid"
		case text.contains("hero") || text.contains("home") || text.contains("هيرو"): return "house"
		case text.contains("source") || text.contains("repo") || text.contains("trybox") || text.contains("مصدر") || text.contains("سورس"): return "square.stack.3d.up"
		case text.contains("certif") || text.contains("revoke") || text.contains("شهادة"): return "checkmark.seal"
		case text.contains("sign") || text.contains("توقيع"): return "signature"
		case text.contains("search") || text.contains("بحث"): return "magnifyingglass"
		case text.contains("download") || text.contains("تحميل") || text.contains("تنزيل"): return "arrow.down.circle"
		case text.contains("icon") || text.contains("أيقونة"): return "app.badge"
		case text.contains("background") || text.contains("banner") || text.contains("خلفية"): return "photo"
		case text.contains("speed") || text.contains("fast") || text.contains("smooth") || text.contains("سرعة") || text.contains("ناعم"): return "bolt"
		case text.contains("update") || text.contains("تحديث"): return "arrow.triangle.2.circlepath"
		case text.contains("fix") || text.contains("crash") || text.contains("إصلاح"): return "hammer"
		default: return "sparkles"
		}
	}

	var destination: _TryDestination? {
		let text = (title + " " + detail).lowercased()
		switch true {
		case text.contains("tweak") || text.contains("تويك"):
			return .tab(.tweaks)
		case text.contains("telegram") || text.contains("source") || text.contains("repo")
			|| text.contains("trybox") || text.contains("مصدر") || text.contains("سورس"):
			return .tab(.sources)
		case text.contains("librar") || text.contains("مكتبة"):
			return .tab(.library)
		case text.contains("search") || text.contains("بحث"):
			return .tab(.search)
		case text.contains("tab bar") || text.contains("تاب بار"):
			return .settings(SettingsRoute(page: .tabBar))
		case text.contains("glass") || text.contains("transparen") || text.contains("appearance")
			|| text.contains("font") || text.contains("زجاج") || text.contains("شفافية"):
			return .settings(SettingsRoute(page: .appearance))
		case text.contains("app icon") || text.contains("أيقونة التطبيق"):
			return .settings(SettingsRoute(page: .appIcon))
		case text.contains("notif") || text.contains("keep") || text.contains("إشعار"):
			return .settings(SettingsRoute(page: .notifications))
		case text.contains("certif") || text.contains("revoke") || text.contains("شهادة"):
			return .settings(SettingsRoute(page: .certificates))
		case text.contains("sign") || text.contains("file picker") || text.contains("توقيع"):
			return .settings(SettingsRoute(page: .signingOptions))
		case text.contains("download") || text.contains("تحميل") || text.contains("تنزيل"):
			return .tab(.downloads)
		case text.contains("update") || text.contains("تحديث"):
			return .settings(SettingsRoute(page: .selfUpdates))
		case text.contains("home") || text.contains("hero") || text.contains("banner")
			|| text.contains("background") || text.contains("landscape")
			|| text.contains("هيرو") || text.contains("خلفية") || text.contains("لاند"):
			return .tab(.home)
		default:
			// No meaningful place to try it — hide Try It
			// instead of dumping him on Home.
			return nil
		}
	}
}

private enum _PageKind: Int, Identifiable {
	case whatsNew, more, fixes
	var id: Int { rawValue }

	var title: String {
		switch self {
		case .whatsNew: "What's New"
		case .more: "More Features"
		case .fixes: "Fixes & Improvements"
		}
	}

	var subtitle: String {
		switch self {
		case .whatsNew: ""
		case .more: "Other additions in this update."
		case .fixes: "Other notable changes in this update."
		}
	}

	var icon: String {
		switch self {
		case .whatsNew: "sparkles"
		case .more: "wand.and.stars"
		case .fixes: "wrench.and.screwdriver"
		}
	}
}

private struct _Page: Identifiable {
	let kind: _PageKind
	let features: [_Feature]
	var id: Int { kind.id }
}

/// Release notes ("- **Title** — detail" bullets, English then
/// Arabic) become paged rows. Headings steer the page when the
/// notes carry them; otherwise fix-words land on Fixes, the
/// first five features headline What's New and the rest go to
/// More Features — Watusi's exact split. Parsed once.
private enum _NotesParser {
	/// One-entry memo: the pager struct is rebuilt on every
	/// card-drag frame (Equatable skips its body, not its
	/// init), so without this the notes re-parsed per frame
	/// while swiping the card down. Same notes, same pages.
	private static var _memo: (notes: String, pages: [_Page])?

	static func pages(from notes: String) -> [_Page] {
		if let memo = _memo, memo.notes == notes { return memo.pages }
		let pages = _parse(notes)
		_memo = (notes, pages)
		return pages
	}

	private static func _parse(_ notes: String) -> [_Page] {
		var seen = Set<String>()
		let features = _features(from: notes).filter {
			seen.insert($0.title.lowercased()).inserted
		}
		guard !features.isEmpty else { return [] }
		var headline = features.filter { !$0.isFix && !$0.isMore }
		var more = features.filter { $0.isMore && !$0.isFix }
		let fixes = features.filter(\.isFix)
		if headline.count > 5 {
			more = Array(headline.dropFirst(5)) + more
			headline = Array(headline.prefix(5))
		}
		var pages: [_Page] = []
		if !headline.isEmpty { pages.append(_Page(kind: .whatsNew, features: headline)) }
		if !more.isEmpty { pages.append(_Page(kind: .more, features: more)) }
		if !fixes.isEmpty { pages.append(_Page(kind: .fixes, features: fixes)) }
		return pages
	}

	private static func _features(from notes: String) -> [_Feature] {
		// Update / post-update card is English only (owner order).
		var english: [_Feature] = []
		var arabic: [_Feature] = []
		var sectionFix = false
		var sectionMore = false

		for rawLine in notes.components(separatedBy: .newlines) {
			let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
			if trimmed.isEmpty { continue }
			let lower = trimmed.lowercased()
			if trimmed.hasPrefix("#") {
				// English only card: an Arabic heading must
				// not steer English rows that follow it
				// (notes ordered Arabic-first leaked its
				// Fixes/More flags into the English half).
				sectionFix = lower.contains("fix")
				sectionMore = lower.contains("more") || lower.contains("other")
				continue
			}
			if lower.hasPrefix("what's new") || lower.hasPrefix("download") { continue }
			// Build/release plumbing is not a user feature:
			// CI pipeline, branch, checksum and unsigned-IPA
			// signing notes must never become feature rows.
			let internalMarkers = [
				"circleci", "pipeline ", "(pipeline", "github actions",
				"stable release, built", "built by", "from `main`",
				"unsigned ipa", "sign it with your own certificate",
				"sha256", "asset:", "merge commit", "staging branch"
			]
			if internalMarkers.contains(where: { lower.contains($0) }) { continue }
			var line = trimmed
			for prefix in ["- ", "• ", "* "] where line.hasPrefix(prefix) {
				line = String(line.dropFirst(prefix.count))
			}
			line = line.replacingOccurrences(of: "**", with: "")
				.trimmingCharacters(in: .whitespaces)
			// Markdown separators (---, ***, ___, table rules)
			// and punctuation-only lines are not features —
			// a bare "---" shipped as a More Features row.
			let meaningful = line.unicodeScalars.contains {
				CharacterSet.alphanumerics.contains($0)
			}
			if line.isEmpty || !meaningful { continue }
			if line.allSatisfy({ "-*_=#| ".contains($0) }) { continue }
			let parts = line.components(separatedBy: " — ")
			var title = parts[0].trimmingCharacters(in: .whitespaces)
			var detail = parts.dropFirst().joined(separator: " — ")
				.trimmingCharacters(in: .whitespaces)
			func hasArabic(_ text: String) -> Bool {
				text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
			}
			// A mixed line with an English title is an
			// English row whose detail strayed Arabic:
			// keep the row, drop only the Arabic detail
			// (the whole row used to vanish). A row is
			// Arabic only when its title is.
			let isArabic = hasArabic(title)
			if !isArabic, hasArabic(detail) { detail = "" }
			if detail.isEmpty, let colon = title.firstIndex(of: ":") {
				detail = String(title[title.index(after: colon)...])
					.trimmingCharacters(in: .whitespaces)
				title = String(title[..<colon])
					.trimmingCharacters(in: .whitespaces)
			}
			// Every row needs a real title; placeholder or
			// punctuation titles never reach a page, so an
			// otherwise-empty More Features page stays hidden.
			guard title.count >= 3,
			      title.unicodeScalars.contains(where: {
				      CharacterSet.letters.contains($0)
			      }) else { continue }
			if detail.isEmpty {
				detail = "Included in this update."
			}
			let text = line.lowercased()
			let fixWords = ["fix", "fixed", "crash", "bug", "broken", "resolve", "repair",
			                "corrected", "no longer", "إصلاح", "اتصلح", "مشكلة"]
			let isFix = sectionFix || fixWords.contains { text.contains($0) }
			let feature = _Feature(
				id: (isArabic ? arabic : english).count,
				title: title, detail: detail,
				isFix: isFix, isMore: sectionMore && !isFix)
			if isArabic { arabic.append(feature) } else { english.append(feature) }
			if english.count + arabic.count >= 60 { break }
		}
		let chosen = english
		return Array(chosen.prefix(30))
	}
}

// MARK: - Floating glass presentation

/// The card floats over the app: transparent all around, tap
/// outside or swipe the card down to dismiss. Presentation
/// and dismissal are a single spring on transform + opacity;
/// Reduce Motion crossfades. Nothing here animates layout.
private struct _FloatingGlassCard<Content: View>: View {
	var fixedHeight: Bool = true
	let onDismiss: () -> Void
	@ViewBuilder let content: (_ dismiss: @escaping (@escaping () -> Void) -> Void) -> Content

	@State private var _appeared = false
	@State private var _leaving = false
	@State private var _dragY: CGFloat = 0
	/// Direction lock for the card-wide swipe-down, decided
	/// once per touch from its first movement: vertical
	/// drags move the card (anchored where the lock engaged,
	/// so there is no jump), horizontal ones are ignored
	/// for the rest of that touch.
	private enum _DragLock {
		case undecided
		case vertical(origin: CGFloat, start: CGPoint)
		case rejected(start: CGPoint)
	}
	@State private var _dragLock: _DragLock = .undecided
	@State private var _containerHeight: CGFloat = 800
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@Environment(\.colorScheme) private var _scheme

	/// Readability floor under the card glass, same pattern
	/// as the Downloads card but stronger: this card is
	/// text-heavy and floats over the saturated hero, so
	/// even at Clear the page behind stays a faint shape,
	/// never readable text colliding with the rows. The
	/// slider still moves it towards Frosted. Plain fill,
	/// no blur pass, so paging stays free.
	/// Solid seamless surface: pure black in dark mode
	/// (white in light), edges exactly the same colour,
	/// no glass rim and no page bleeding through.
	private var _surface: Color {
		_scheme == .dark ? .black : .white
	}

	var body: some View {
		GeometryReader { geometry in
			ZStack {
				// Dimmed backdrop: separates the floating card
				// from the app behind it and keeps hero text
				// from competing with the card's own text.
				// Fades with the card, tap outside dismisses.
				Color.black.opacity(_backdropOpacity)
					.contentShape(Rectangle())
					.ignoresSafeArea()
					.onTapGesture { _dismiss() }

				VStack(spacing: 0) {
					_grabber
					content { then in _dismiss(then: then) }
				}
				// Landscape phone: only ~390pt tall, so the
				// portrait margins (64) would starve the
				// pager; the card takes height-24 and a
				// wider 720 cap. Portrait is unchanged.
				.frame(width: min(geometry.size.width > geometry.size.height ? 720 : 560,
				                  geometry.size.width - 28))
				.frame(height: fixedHeight
					? min(620, geometry.size.height
					      - (geometry.size.width > geometry.size.height ? 24 : 96))
					: nil)
				.frame(maxHeight: min(620, geometry.size.height
					- (geometry.size.width > geometry.size.height ? 24 : 96)))
				.background {
					RoundedRectangle(cornerRadius: 36, style: .continuous)
						.fill(_surface)
				}
				.clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
				.overlay(
					RoundedRectangle(cornerRadius: 36, style: .continuous)
						.strokeBorder(_surface, lineWidth: 1)
				)
				// Swipe down anywhere on the card, not just
				// the 28pt grabber strip — a swipe starting
				// on the header or footer used to do nothing
				// while the list rubber-banded, which read
				// as the card sticking. Plain .gesture, never
				// simultaneous/high-priority: touches that
				// start in the feature list or the pager are
				// won by their own scroll/pan gestures, so
				// scrolling and paging keep their exact
				// arbitration; buttons still tap, and a drag
				// that moves cancels the press instead of
				// firing it on release.
				.contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
				.gesture(_swipeDown)
				.compositingGroup()
				.shadow(color: .black.opacity(0.18), radius: 12, y: 6)
				.scaleEffect(_scale)
				.offset(y: _offsetY)
				.opacity(_cardOpacity)
			}
			.frame(width: geometry.size.width, height: geometry.size.height)
			.onAppear { _containerHeight = geometry.size.height }
			.onChange(of: geometry.size.height) { _containerHeight = $0 }
		}
		.background(Color.clear)
		.onAppear {
			if _reduceMotion {
				withAnimation(.easeOut(duration: 0.2)) { _appeared = true }
			} else {
				withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
					_appeared = true
				}
			}
		}
	}

	private var _dragProgress: CGFloat {
		min(max(_dragY, 0) / 320, 1)
	}

	private var _backdropOpacity: CGFloat {
		guard _appeared else { return 0 }
		return 0.38 * (1 - min(_dragProgress * 1.15, 1))
	}

	private var _cardOpacity: CGFloat {
		guard _appeared else { return 0 }
		if _reduceMotion { return _leaving ? 0 : 1 }
		// Fade only in the last stretch of travel, from
		// the same value during drag and dismissal: no
		// opacity jump when the finger lets go.
		return 1 - max(_dragProgress - 0.55, 0) / 0.45
	}

	private var _scale: CGFloat {
		// Entrance only. Scaling with the drag re-rastered
		// the compositing group (and its shadow) on every
		// frame; the swipe itself is offset + opacity only,
		// which the compositor moves for free.
		if _reduceMotion { return 1 }
		return _appeared ? 1 : 0.94
	}

	private var _offsetY: CGFloat {
		if !_appeared { return _reduceMotion ? 0 : 30 }
		// Leaving continues from wherever the finger left
		// the card: _dragY is animated to the exit point,
		// never reset, so there is no jump on release.
		return _reduceMotion && _leaving ? 0 : _dragY
	}

	private var _grabber: some View {
		// Visual only now: the swipe-down gesture covers
		// the whole card (see _swipeDown).
		Capsule()
			.fill(Color.secondary.opacity(0.45))
			.frame(width: 40, height: 5)
			.frame(maxWidth: .infinity)
			.frame(height: 28)
			.accessibilityHidden(true)
	}

	/// Inverse of the swipe resistance curve below, so a
	/// drag can resume from any current card offset.
	private static func _dragCurveInverse(_ dragY: CGFloat) -> CGFloat {
		if dragY < 0 { return dragY / 0.22 }
		if dragY <= 240 { return dragY }
		return 240 + (dragY - 240) / 0.55
	}

	private var _swipeDown: some Gesture {
		// Global coordinates: the card moves with the
		// finger, so local translation would feed back
		// into itself and judder. minimumDistance keeps
		// stationary taps on the card's buttons exact.
		DragGesture(minimumDistance: 6, coordinateSpace: .global)
			.onChanged { value in
				guard !_leaving else { return }
				let origin: CGFloat
				switch _dragLock {
				case .rejected(let start) where start == value.startLocation:
					return
				case .vertical(let locked, let start)
					where start == value.startLocation:
					origin = locked
				default:
					// First movement decides the touch:
					// vertical-dominant drags take the
					// card, horizontal ones never do. A
					// lock left by a cancelled touch (new
					// start location) decides afresh.
					guard abs(value.translation.height)
						>= abs(value.translation.width) else {
						_dragLock = .rejected(start: value.startLocation)
						return
					}
					// Origin through the resistance curve's
					// inverse: the card starts from rest
					// under the finger (no jump by the
					// threshold), and re-grabbing
					// mid-spring-back continues from
					// wherever the card currently sits.
					origin = value.translation.height
						- Self._dragCurveInverse(_dragY)
					_dragLock = .vertical(origin: origin,
					                      start: value.startLocation)
				}
				let y = value.translation.height - origin
				// 1:1 downwards with gentle resistance
				// deep into the drag; rubber-band up.
				let target = y >= 0
					? (y <= 240 ? y : 240 + (y - 240) * 0.55)
					: y * 0.22
				guard abs(target - _dragY) > 0.01 else { return }
				// No implicit animation may trail the
				// finger: grabbing mid-entrance snaps the
				// entrance done, then _dragY tracks 1:1.
				var transaction = Transaction()
				transaction.animation = nil
				withTransaction(transaction) {
					_appeared = true
					_dragY = target
				}
			}
			.onEnded { value in
				let wasVertical: Bool
				if case .vertical = _dragLock { wasVertical = true }
				else { wasVertical = false }
				_dragLock = .undecided
				guard wasVertical, !_leaving else { return }
				// Projected travel past release is the
				// flick velocity signal: a short fast
				// swipe closes, a slow short drag
				// springs back with its own momentum.
				let projected = value.predictedEndTranslation.height
					- value.translation.height
				let velocity = projected * 4
				if _dragY > 90 || (_dragY > 24 && projected > 70) {
					_dismiss(velocity: velocity)
				} else if _dragY != 0 {
					withAnimation(.interpolatingSpring(
						stiffness: 300, damping: 30,
						initialVelocity: Double(velocity / -_dragY))) {
						_dragY = 0
					}
				}
			}
	}

	/// Animate out first; the caller's close/navigation runs
	/// only after the card is gone, so nothing fights the
	/// dismissal for frames.
	private func _dismiss(velocity: CGFloat = 0,
	                      then: (() -> Void)? = nil) {
		guard !_leaving else { return }
		_leaving = true
		let finish = {
			onDismiss()
			then?()
		}
		if _reduceMotion {
			withAnimation(.easeOut(duration: 0.18)) { _dragY = 0 }
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { finish() }
		} else {
			// Exit downwards from the current position,
			// carrying the finger's velocity into the
			// spring; backdrop and card fade with travel.
			let exitY = max(_containerHeight * 0.72, _dragY + 320)
			let remaining = max(exitY - _dragY, 1)
			withAnimation(.interpolatingSpring(
				stiffness: 210, damping: 28,
				initialVelocity: Double(max(velocity, 0) / remaining))) {
				_dragY = exitY
			}
			let travel = velocity > 900 ? 0.26 : 0.36
			DispatchQueue.main.asyncAfter(deadline: .now() + travel) { finish() }
		}
	}
}

// MARK: - Paged What's New content

private struct _WhatsNewPager: View, Equatable {
	/// The pager is the heavy subtree (TabView + pages);
	/// the card shell re-renders on every drag frame, so
	/// equality on the content inputs lets SwiftUI skip
	/// rebuilding it while the card moves. Internal page
	/// state still updates normally.
	static func == (lhs: _WhatsNewPager, rhs: _WhatsNewPager) -> Bool {
		lhs.version == rhs.version
			&& lhs.subtitle == rhs.subtitle
			&& lhs.notes == rhs.notes
			&& lhs.landscape == rhs.landscape
	}

	let version: String
	let subtitle: String
	let notes: String
	/// Explicit (not environment) so rotation changes the
	/// pager's equality and its layout actually rebuilds.
	let landscape: Bool
	let onTryIt: (_Feature) -> Void
	/// Parsed once when the card is built — paging and
	/// re-renders never re-parse the notes.
	private let _pages: [_Page]

	init(version: String, subtitle: String, notes: String,
	     landscape: Bool = false,
	     onTryIt: @escaping (_Feature) -> Void) {
		self.version = version
		self.subtitle = subtitle
		self.notes = notes
		self.landscape = landscape
		self.onTryIt = onTryIt
		_pages = _NotesParser.pages(from: notes)
	}

	@State private var _page = 0
	private var _isLandscape: Bool { landscape }

	var body: some View {
		let pages = _pages
		VStack(spacing: 0) {
			_header(pages: pages)
			if pages.isEmpty {
				ScrollView(showsIndicators: false) {
					let englishNotes = notes.components(separatedBy: .newlines).filter { line in
						let lower = line.lowercased()
						let internalMarkers = ["circleci", "pipeline ", "(pipeline", "github actions", "stable release, built", "built by", "from `main`", "unsigned ipa", "sign it with your own certificate", "sha256", "asset:", "merge commit", "staging branch"]
						return !line.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
							&& !internalMarkers.contains { lower.contains($0) }
					}.joined(separator: "\n")
					MarkdownView(text: englishNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
						? "This update includes fixes and improvements."
						: englishNotes)
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.horizontal, 24)
						.padding(.bottom, 16)
				}
			} else {
				TabView(selection: $_page) {
					ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
						_pageView(page)
							.tag(index)
					}
				}
				.tabViewStyle(.page(indexDisplayMode: .never))
				_dots(count: pages.count)
			}
		}
	}

	private func _header(pages: [_Page]) -> some View {
		let kind = pages.indices.contains(_page) ? pages[_page].kind : .whatsNew
		return VStack(spacing: _isLandscape ? 2 : 6) {
			Image.currentAppIcon.appIconStyle(size: _isLandscape ? 34 : 56)
			HStack(spacing: 8) {
				Image(systemName: kind.icon)
					.font(.wasm(size: _isLandscape ? 17 : 22, weight: .semibold))
				Text(verbatim: kind.title)
					.font(.wasm(size: _isLandscape ? 21 : 28, weight: .bold))
					.lineLimit(1)
					.minimumScaleFactor(0.75)
			}
			Text(verbatim: kind == .whatsNew ? subtitle : kind.subtitle)
				.font(.wasm(.subheadline))
				.foregroundStyle(.secondary)
				.lineLimit(_isLandscape ? 1 : 2)
				.multilineTextAlignment(.center)
		}
		.padding(.horizontal, 24)
		.padding(.top, _isLandscape ? 2 : 10)
		.padding(.bottom, _isLandscape ? 6 : 14)
	}

	private func _pageView(_ page: _Page) -> some View {
		// Always scroll the feature list. Row count alone
		// cannot prove a page fits: long titles/details,
		// Dynamic Type and the pinned footer can clip even
		// a three-row page, and clipped text with no scroll
		// is unreachable. Vertical scrolling inside the
		// horizontal pager keeps every row and Try It pill
		// reachable in portrait and landscape.
		let columns = _isLandscape ? 2 : 1
		return ScrollView(showsIndicators: true) {
			_columns(page, columns: columns)
		}
	}

	private func _columns(_ page: _Page, columns: Int) -> some View {
		let split = (page.features.count + columns - 1) / columns
		return HStack(alignment: .top, spacing: 20) {
			ForEach(0..<columns, id: \.self) { column in
				VStack(alignment: .leading, spacing: _isLandscape ? 14 : 22) {
					ForEach(Array(page.features.dropFirst(column * split).prefix(split))) { feature in
						_row(feature)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.padding(.horizontal, 24)
		.padding(.top, 4)
		.padding(.bottom, _isLandscape ? 8 : 18)
	}

	private func _row(_ feature: _Feature) -> some View {
		HStack(alignment: .top, spacing: 16) {
			Image(systemName: feature.icon)
				.font(.wasm(size: 25, weight: .regular))
				.frame(width: 32)
				.padding(.top, 2)
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: feature.title)
					.font(.wasm(.body).weight(.semibold))
					.fixedSize(horizontal: false, vertical: true)
				if !feature.detail.isEmpty {
					Text(verbatim: feature.detail)
						.font(.wasm(.subheadline))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if feature.destination != nil {
			Button {
				onTryIt(feature)
			} label: {
				Text(verbatim: "Try It")
					.font(.wasm(.footnote).weight(.semibold))
					.lineLimit(1)
					.minimumScaleFactor(0.8)
					.padding(.horizontal, 10)
					.padding(.vertical, 7)
					.wasmGlassButton(corner: 15, flat: true)
			}
			.buttonStyle(.plain)
			.accessibilityLabel(String(format: "Try It: %@", feature.title))
			}
		}
	}

	private func _dots(count: Int) -> some View {
		HStack(spacing: 7) {
			ForEach(0..<count, id: \.self) { index in
				Capsule()
					.fill(Color.primary.opacity(index == _page ? 0.85 : 0.25))
					.frame(width: index == _page ? 22 : 7, height: 7)
					.onTapGesture {
						// TabView springs its own paging;
						// no second animation layered on.
						_page = index
					}
			}
		}
		.padding(.vertical, _isLandscape ? 5 : 12)
		.accessibilityHidden(true)
	}
}

/// Watusi's full-width primary button: black in light mode,
/// white in dark (Continue), or the standing green glass for
/// the actual update action. Flat fill — no shadow to animate.
private struct _PrimaryButton: View {
	let title: String
	var trailing: String? = nil
	var green: Bool = false
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Spacer(minLength: 0)
				Text(verbatim: title)
					.font(.wasm(.headline))
					.lineLimit(1)
					.minimumScaleFactor(0.8)
				if let trailing {
					Text(verbatim: trailing)
						.font(.wasm(.footnote).weight(.semibold))
						.lineLimit(1)
						.minimumScaleFactor(0.7)
						.opacity(0.85)
				}
				Spacer(minLength: 0)
			}
			.frame(maxWidth: .infinity)
			.frame(minHeight: 54)
			.padding(.vertical, 8)
			// The exact Home glass: clear interactive glass
			// driven by the transparency slider. UPDATE uses
			// Home's green signal tone; Continue is the dark
			// glass tone with white text, harmonious in both
			// modes. No parallel material invented here.
			.background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(green ? _watusiGreen : Color.primary))
			.foregroundStyle(green ? Color.white : Color(.systemBackground))
		}
		.buttonStyle(PressableStyle(scale: 0.98))
	}
}

private struct _PreviousVersionsButton: View {
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			Text(verbatim: "Previous Versions")
				.font(.wasm(.subheadline).weight(.semibold))
				.lineLimit(1)
				.minimumScaleFactor(0.7)
				.frame(maxWidth: .infinity)
				.frame(minHeight: 44)
				.padding(.vertical, 6)
				.wasmGlassButton(corner: 16, flat: true)
		}
		.buttonStyle(.plain)
	}
}

// MARK: - Update card

struct SelfUpdateSheet: View {
	let release: SelfUpdateRelease
	var offersReminders: Bool = true
	/// Overlay presentation has no sheet to dismiss: the presenter
	/// clears its state here. Falls back to sheet dismiss if a
	/// legacy sheet call site ever returns.
	var onClose: (() -> Void)? = nil

	@ObservedObject private var _manager = SelfUpdateManager.shared
	@Environment(\.dismiss) private var dismiss
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	private var _isLandscape: Bool { _verticalSizeClass == .compact }

	/// Footer/header inputs that cost real work — a disk
	/// stat for the cached IPA, a certificate lookup, a
	/// DateFormatter — cached instead of recomputed on
	/// every swipe-down frame (the card shell re-renders
	/// per frame while dragging; these used to run inside
	/// it). Refreshed when the phase or release changes,
	/// which is exactly when any of them can change.
	@State private var _subtitle: String
	@State private var _hasDownloadedIPA: Bool
	@State private var _certLabel: String?
	@State private var _showVPNButton: Bool

	init(release: SelfUpdateRelease, offersReminders: Bool = true,
	     onClose: (() -> Void)? = nil) {
		self.release = release
		self.offersReminders = offersReminders
		self.onClose = onClose
		__subtitle = State(initialValue: Self._makeSubtitle(release))
		__hasDownloadedIPA = State(initialValue:
			SelfUpdateManager.shared.hasDownloadedIPA(for: release))
		__certLabel = State(initialValue: Self._makeCertLabel())
		__showVPNButton = State(initialValue: Self._makeShowVPNButton())
	}

	private static func _makeCertLabel() -> String? {
		SelfUpdateManager.shared.resolvedCertificate().map {
			String(format: "Signing certificate: %@",
			       $0.nickname ?? "Selected certificate")
		}
	}

	private static func _makeShowVPNButton() -> Bool {
		SelfUpdateManager.shared.method == .idevice
			&& InstallConnection.current == .localDevVPN
	}

	private func _refreshCachedInputs() {
		_subtitle = Self._makeSubtitle(release)
		_hasDownloadedIPA = _manager.hasDownloadedIPA(for: release)
		_certLabel = Self._makeCertLabel()
		_showVPNButton = Self._makeShowVPNButton()
	}

	private var _isWorking: Bool {
		switch _manager.phase {
		case .downloading, .importing, .signing, .installing, .done, .signedReady: true
		case .idle, .failed: false
		}
	}

	private var _isCancellable: Bool {
		switch _manager.phase {
		case .downloading, .importing, .signing: true
		default: false
		}
	}

	private var _title: String {
		switch release.change {
		case .update: _isWorking ? "Updating" : "Update Available"
		case .reinstall: _isWorking ? "Reinstalling" : "Reinstall"
		case .downgrade: _isWorking ? "Downgrading" : "Downgrade"
		}
	}

	/// English only card: pin date/size formatting to
	/// en_US explicitly — the layout-direction override
	/// alone left Arabic month names / numerals here
	/// when the app language is Arabic.
	static func englishSize(_ bytes: Int64) -> String {
		// ByteCountFormatter follows the process locale
		// (Arabic units/numerals in Arabic mode), so
		// format the file size in English directly.
		let units = ["bytes", "KB", "MB", "GB", "TB"]
		var value = Double(bytes)
		var unit = 0
		while value >= 1000, unit < units.count - 1 {
			value /= 1000
			unit += 1
		}
		if unit == 0 { return "\(bytes) bytes" }
		let text = value >= 100
			? String(format: "%.0f", value)
			: String(format: "%.1f", value)
		return "\(text) \(units[unit])"
	}

	private static func _makeSubtitle(_ release: SelfUpdateRelease) -> String {
		var parts = [String(format: "Version %@", release.version)]
		if let date = release.publishedAt {
			let formatter = DateFormatter()
			formatter.locale = Locale(identifier: "en_US")
			formatter.dateStyle = .medium
			formatter.timeStyle = .none
			parts.append(formatter.string(from: date))
		}
		if release.assetSize > 0 {
			parts.append(Self.englishSize(release.assetSize))
		}
		return parts.joined(separator: " • ")
	}

	private var _failure: String? {
		if case .failed(let message) = _manager.phase { message } else { nil }
	}

	private func _close() {
		if let onClose { onClose() } else { dismiss() }
	}

	/// Hide, don't cancel: browse normally while the update
	/// continues behind the floating pill, tap it to reopen.
	private func _hide() {
		_manager.hideCard(release)
		_close()
	}

	var body: some View {
		_FloatingGlassCard(fixedHeight: true, onDismiss: {
			if _isWorking { _hide() } else { _close() }
		}) { dismissCard in
			if _isWorking {
				_workingContent(dismissCard: dismissCard)
			} else {
				_offerContent(dismissCard: dismissCard)
			}
		}
		.environment(\.layoutDirection, .leftToRight)
		.environment(\.locale, Locale(identifier: "en_US"))
		.onAppear { _manager.setShown(true) }
		.onDisappear { _manager.setShown(false) }
		.onChange(of: _manager.phase) { phase in
			// Download progress ticks the phase many times
			// a second; the cached inputs cannot change
			// mid-download and the footer is not shown.
			if case .downloading = phase { return }
			_refreshCachedInputs()
		}
		.onChange(of: release.id) { _ in _refreshCachedInputs() }
	}

	private func _offerContent(
		dismissCard: @escaping (@escaping () -> Void) -> Void
	) -> some View {
		VStack(spacing: 0) {
			_WhatsNewPager(
				version: release.version,
				subtitle: _subtitle,
				notes: release.notes,
				landscape: _isLandscape
			) { feature in
				dismissCard { feature.destination?.open() }
			}
			.equatable()
			.frame(maxHeight: .infinity)
			.clipped()
			_footer(dismissCard: dismissCard)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 20)
				.padding(.bottom, 14)
		}
	}

	private func _workingContent(
		dismissCard: @escaping (@escaping () -> Void) -> Void
	) -> some View {
		// Buttons are pinned inside the card and only the
		// progress middle scrolls/shrinks. Previously this
		// state sized to content under a 620pt cap, so the
		// Hide button overflowed and showed as a clipped
		// grey bar at the card's bottom edge.
		VStack(spacing: 0) {
			VStack(spacing: 4) {
				Text(verbatim: _title)
					.font(.wasm(size: 26, weight: .bold))
					.lineLimit(1)
					.minimumScaleFactor(0.8)
				Text(verbatim: _subtitle)
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
			}
			.padding(.top, 4)
			ScrollView(showsIndicators: false) {
				SelfUpdateProgressView(release: release)
					.equatable()
			}
			.frame(maxHeight: .infinity)
			VStack(spacing: 8) {
				_PrimaryButton(title: "Hide") {
					dismissCard { _manager.hideCard(release) }
				}
				if _isCancellable {
					Button { _manager.endFlow() } label: {
						Text(verbatim: "Cancel")
							.frame(minHeight: 32)
					}
					.font(.wasm(.subheadline).weight(.semibold))
					.foregroundStyle(_watusiGreen)
				}
			}
			.fixedSize(horizontal: false, vertical: true)
			.padding(.top, 10)
			.padding(.bottom, 16)
		}
		.padding(.horizontal, 24)
	}

	private func _footer(
		dismissCard: @escaping (@escaping () -> Void) -> Void
	) -> some View {
		// Equatable on plain cached inputs: while the card
		// is swiped down the shell re-renders per frame,
		// and the footer (two ViewThatFits measuring every
		// candidate, glass buttons) is skipped entirely
		// instead of rebuilt under the finger.
		_OfferFooter(
			release: release,
			landscape: _isLandscape,
			offersReminders: offersReminders,
			failure: _failure,
			signedReady: _manager.phase == .signedReady,
			hasDownloadedIPA: _hasDownloadedIPA,
			showVPNButton: _showVPNButton,
			certLabel: _certLabel,
			dismissCard: dismissCard
		)
		.equatable()
	}
}

/// The update card's footer. Plain-value inputs only (the
/// expensive ones cached by SelfUpdateSheet), so Equatable
/// can skip it while the card moves; actions go through
/// the shared manager directly.
private struct _OfferFooter: View, Equatable {
	static func == (lhs: _OfferFooter, rhs: _OfferFooter) -> Bool {
		lhs.release == rhs.release
			&& lhs.landscape == rhs.landscape
			&& lhs.offersReminders == rhs.offersReminders
			&& lhs.failure == rhs.failure
			&& lhs.signedReady == rhs.signedReady
			&& lhs.hasDownloadedIPA == rhs.hasDownloadedIPA
			&& lhs.showVPNButton == rhs.showVPNButton
			&& lhs.certLabel == rhs.certLabel
	}

	let release: SelfUpdateRelease
	let landscape: Bool
	let offersReminders: Bool
	let failure: String?
	let signedReady: Bool
	let hasDownloadedIPA: Bool
	let showVPNButton: Bool
	let certLabel: String?
	let dismissCard: (@escaping () -> Void) -> Void

	private var _manager: SelfUpdateManager { .shared }

	private var _actionTitle: String {
		switch release.change {
		case .update: String(format: "Update to %@", release.version)
		case .reinstall: String(format: "Reinstall %@", release.version)
		case .downgrade: String(format: "Downgrade to %@", release.version)
		}
	}

	var body: some View {
		VStack(spacing: landscape ? 6 : 10) {
			if signedReady {
				Label {
					Text(verbatim: "Downloaded and signed with your remembered certificate. Set up pairing in Installation settings, then try again. Signed copies are deleted after use, the downloaded update stays cached for retries, and nothing stays in the Library.")
				} icon: {
					Image(systemName: "checkmark.circle.fill")
				}
				.font(.wasm(.footnote))
				.foregroundStyle(.green)
				.lineLimit(3)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			if let failure {
				Label { Text(verbatim: failure) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
					.font(.wasm(.footnote))
					.foregroundStyle(.red)
					.lineLimit(3)
					.frame(maxWidth: .infinity, alignment: .leading)
				if hasDownloadedIPA {
					Label { Text(verbatim: "The update is already downloaded. Try Again installs it again without downloading it again.") } icon: { Image(systemName: "checkmark.circle.fill") }
						.font(.wasm(.footnote))
						.foregroundStyle(.green)
						.lineLimit(3)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				if showVPNButton {
					Button(action: LoopbackVPN.connect) { Text(verbatim: "Connect to LocalDevVPN") }
						.font(.wasm(.subheadline).weight(.semibold))
						.foregroundStyle(_watusiGreen)
				}
			} else if let certLabel {
				Text(verbatim: certLabel)
					.font(.wasm(.footnote))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
			}

			// Landscape: Update + Previous Versions share one
			// row so the pager keeps the height. AnyLayout
			// swaps the container without rebuilding the
			// buttons, so rotation loses no state.
			let actions = landscape
				? AnyLayout(HStackLayout(spacing: 10))
				: AnyLayout(VStackLayout(spacing: 10))
			actions {
				_PrimaryButton(
					title: failure == nil ? _actionTitle : "Try Again",
					trailing: failure != nil && hasDownloadedIPA
						? "Downloaded"
						: release.assetSize > 0
							? SelfUpdateSheet.englishSize(release.assetSize)
							: nil,
					green: true
				) {
					_manager.beginUpdate(to: release)
				}

				_PreviousVersionsButton {
					dismissCard {
						AppNavigationManager.shared.openSettings(
							SettingsRoute(page: .selfUpdates,
							              focus: "All Versions"))
					}
				}
			}

			// Hide + Remind + Ignore are wider than the
			// card at phone width: the row clipped its
			// end buttons. Same row when it fits, the
			// same buttons stacked when it does not —
			// nothing resized, nothing clipped.
			ViewThatFits(in: .horizontal) {
				HStack(spacing: 14) {
					Button {
						dismissCard { _manager.hideCard(release) }
					} label: {
						Label { Text(verbatim: "Hide") } icon: { Image(systemName: "eye.slash") }
							.padding(.horizontal, 14)
							.padding(.vertical, 8)
							.wasmGlassButton(corner: 16, flat: true)
					}
					if offersReminders, failure == nil {
						Button { dismissCard {} } label: { Text(verbatim: "Remind Me Later") }
						Button(role: .destructive) {
							dismissCard { _manager.ignore(release.tag) }
						} label: { Text(verbatim: "Ignore This Version") }
					}
				}
				.font(.wasm(.subheadline).weight(.semibold))
				.foregroundStyle(_watusiGreen)
				.lineLimit(1)
				.minimumScaleFactor(0.7)
				VStack(spacing: 8) {
					Button {
						dismissCard { _manager.hideCard(release) }
					} label: {
						Label { Text(verbatim: "Hide") } icon: { Image(systemName: "eye.slash") }
							.padding(.horizontal, 14)
							.padding(.vertical, 8)
							.wasmGlassButton(corner: 16, flat: true)
					}
					if offersReminders, failure == nil {
						Button { dismissCard {} } label: { Text(verbatim: "Remind Me Later") }
						Button(role: .destructive) {
							dismissCard { _manager.ignore(release.tag) }
						} label: { Text(verbatim: "Ignore This Version") }
					}
				}
				.font(.wasm(.subheadline).weight(.semibold))
				.foregroundStyle(_watusiGreen)
				.lineLimit(1)
				.minimumScaleFactor(0.7)
			}
			.fixedSize(horizontal: false, vertical: true)

			if release.downloadURL != nil || release.releaseURL != nil {
				ViewThatFits(in: .horizontal) { HStack(spacing: 22) {
					if let url = release.downloadURL {
						Link(destination: url) {
							Label { Text(verbatim: "Download IPA") } icon: { Image(systemName: "arrow.down.circle") }
						}
					}
					if let url = release.releaseURL {
						Link(destination: url) {
							Label { Text(verbatim: "Open Release") } icon: { Image(systemName: "safari") }
						}
					}
				}
				.font(.wasm(.footnote).weight(.semibold))
				.foregroundStyle(_watusiGreen)
				.lineLimit(1)
				.minimumScaleFactor(0.75)
			}
			}
		}
	}
}

// MARK: - Post-update card

/// The same floating glass What's New card, shown once on
/// first launch after updating. Continue closes it; Try It
/// and Previous Versions navigate after it is gone.
struct PostUpdateSheet: View {
	let info: PostUpdateInfo
	var onClose: (() -> Void)? = nil
	@Environment(\.dismiss) private var dismiss
	@Environment(\.verticalSizeClass) private var _verticalSizeClass

	var body: some View {
		_FloatingGlassCard(onDismiss: { _close() }) { dismissCard in
			VStack(spacing: 0) {
				_WhatsNewPager(
					version: info.version,
					subtitle: String(format: "Version %@", info.version),
					notes: info.notes,
					landscape: _verticalSizeClass == .compact
				) { feature in
					dismissCard { feature.destination?.open() }
				}
				.equatable()
				.frame(maxHeight: .infinity)
				.clipped()
				// Landscape: Continue + Previous Versions in
				// one row, pager keeps the height.
				let actions = _verticalSizeClass == .compact
					? AnyLayout(HStackLayout(spacing: 10))
					: AnyLayout(VStackLayout(spacing: 6))
				actions {
					_PrimaryButton(title: "Continue") {
						dismissCard {}
					}
					_PreviousVersionsButton {
						dismissCard {
							AppNavigationManager.shared.openSettings(
								SettingsRoute(page: .selfUpdates,
								              focus: "All Versions"))
						}
					}
				}
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 20)
				.padding(.bottom, 14)
			}
		}
		.environment(\.layoutDirection, .leftToRight)
		.environment(\.locale, Locale(identifier: "en_US"))
		// Same bubble rule as the update card: the download
		// bubble stays hidden while this card is up.
		.onAppear { SelfUpdateManager.shared.setShown(true) }
		.onDisappear {
			SelfUpdateManager.shared.setShown(false)
			SelfUpdateManager.shared.markPostUpdateSeen()
		}
	}

	private func _close() {
		SelfUpdateManager.shared.markPostUpdateSeen()
		if let onClose { onClose() } else { dismiss() }
	}
}

// MARK: - Hidden update pill

/// Floating glass pill left behind when the update card is
/// hidden: live status while the update runs in the background,
/// one tap reopens the card exactly as it was.
struct SelfUpdateHiddenPill: View {
	@ObservedObject private var _manager = SelfUpdateManager.shared
	@ObservedObject private var _bottomBar = BottomBarMetrics.shared

	private var _fraction: Double? {
		switch _manager.phase {
		case .downloading(let value): value
		case .installing where _manager.installProgress > 0: _manager.installProgress
		default: nil
		}
	}

	private var _isFailed: Bool {
		if case .failed = _manager.phase { true } else { false }
	}

	private func _label(_ release: SelfUpdateRelease) -> String {
		switch _manager.phase {
		case .idle:
			String(format: "Update to %@", release.version)
		case .downloading(let value):
			"\("Updating") \(Int((value * 100).rounded()))%"
		case .importing:
			"Prepare"
		case .signing:
			"Sign"
		case .installing:
			"Install"
		case .signedReady:
			"Update Ready"
		case .failed:
			"Update Failed"
		case .done:
			"Updating"
		}
	}

	var body: some View {
		if let release = _manager.hiddenRelease {
			Button { _manager.reopenCard() } label: {
				HStack(spacing: 9) {
					ZStack {
						if let fraction = _fraction {
							Circle()
								.stroke(Color.white.opacity(0.3), lineWidth: 2.5)
							Circle()
								.trim(from: 0, to: min(1, max(0, fraction)))
								.stroke(_watusiPill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
								.rotationEffect(.degrees(-90))
								.animation(.easeInOut(duration: 0.3), value: fraction)
						}
						Image(systemName: _isFailed
							? "exclamationmark.triangle.fill"
							: _manager.phase == .signedReady
								? "checkmark.circle.fill"
								: "arrow.triangle.2.circlepath")
							.font(.wasm(.footnote).weight(.bold))
							.foregroundStyle(_isFailed ? .red : _watusiGreen)
					}
					.frame(width: 26, height: 26)
					Text(verbatim: _label(release))
						.font(.wasm(.subheadline).weight(.semibold))
						.lineLimit(1)
					Image(systemName: "chevron.up")
						.font(.wasm(.caption2).weight(.bold))
						.opacity(0.55)
				}
				.padding(.horizontal, 15)
				.padding(.vertical, 11)
				.wasmGlassButton(corner: 24, flat: true)
				.shadow(color: (_isFailed ? Color.red : _watusiGreen).opacity(0.22), radius: 8, y: 4)
			}
			.buttonStyle(PressableStyle(scale: 0.97))
			.accessibilityLabel("Show update card")
			.padding(.leading, 16)
			.padding(.bottom, 60 + _bottomBar.height)
			.transition(.move(edge: .bottom).combined(with: .opacity))
		}
	}
}
