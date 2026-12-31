import SwiftUI
import AuthenticationServices
import UIKit
import ImageIO

// Tweak Store (v6.6): Tweaks tab storefront. Downloads land in the
// existing tweaks library (Saved); injection happens in the signing flow.

struct TweakStoreView: View {
	@AppStorage("WasmSign.tweakStoreSources") private var _sourcesData = Data()
	@State private var _sources: [TweakSource] = TweakSource.defaults
	/// nil = All Sources, the default the store opens on:
	/// every source merged into one list, like the
	/// approved mockup's "All" chip.
	@State private var _source: TweakSource?
	@State private var _category = "All"
	/// Filter-card collapse state (2026-12-30): one tap on
	/// All Sources hides the other source avatars, another
	/// tap brings them back; same for the All category
	/// tile. In-memory only, both start expanded.
	@State private var _sourcesExpanded = true
	@State private var _categoriesExpanded = true
	@State private var _packages: [StorePackage] = []
	/// Paging (2026-12-30): All Sources merges thousands
	/// of packages; rendering them all at once hung the
	/// page. Only the first batch renders, the next batch
	/// appends as the sentinel scrolls into view.
	@State private var _visibleCount: Int = Self._pageSize
	@State private var _query = ""
	/// Cached filter result (root scroll fix): recomputed
	/// only when packages/query/category change, never on
	/// every body pass while scrolling/paginating.
	@State private var _filteredCache: [StorePackage] = []
	/// Tweak of the Day pool: built only from the
	/// All-Sources merge (every jailbreak source),
	/// retained when a single source is picked so
	/// the shelf always draws from all sources.
	@State private var _featuredPool: [StorePackage] = []
	/// Unique package count (versions collapsed) for
	/// the list header; _packages keeps every version.
	@State private var _uniqueTotal = 0
	@State private var _loading = false
	@State private var _loadGeneration = 0
	@State private var _error: String?
	@State private var _selected: StorePackage?
	@State private var _showAddSource = false
	@State private var _loginSource: TweakSource?
	@State private var _toast: String?
	@State private var _pullRefresh = HomePullRefreshModel()
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	private var _isLandscape: Bool { _verticalSizeClass == .compact }

	private static let _pageSize: Int = 60
	private static let _categories = ["All", "Theming", "Utility", "UI", "Games", "Social"]

	private var _filtered: [StorePackage] {
		let q = _query.trimmingCharacters(in: .whitespaces)
		var base = _packages
		if _category != "All" {
			base = base.filter { package in
				let hay = (package.section + " " + package.name).lowercased()
				switch _category {
				case "Theming": return package.isTheme || hay.contains("theme")
				case "Utility": return hay.contains("util") || hay.contains("tool") || hay.contains("system")
				case "UI": return hay.contains("ui") || hay.contains("tweak") || hay.contains("springboard")
				case "Games": return hay.contains("game")
				case "Social": return hay.contains("social") || hay.contains("chat") || hay.contains("messag")
				default: return true
				}
			}
		}
		if !q.isEmpty {
			// Lowercased contains, not localized: this runs
			// over every merged package on each keystroke.
			let needle = q.lowercased()
			base = base.filter {
				$0.name.lowercased().contains(needle)
					|| $0.packageID.lowercased().contains(needle)
					|| $0.section.lowercased().contains(needle)
			}
		}
		// Full result: search/filter/counts stay accurate
		// over everything; only rendering is paged.
		return base
	}

	var body: some View { _content(filtered: _filteredCache) }

	private func _refreshFiltered() {
		// One row per package (Mustafa, 2026-12-31):
		// every version used to list separately (Aerial
		// v3.5, v3.6, v3.6.1…). The list shows only the
		// latest build; all versions live on the package
		// page, where any of them can be downloaded.
		_uniqueTotal = Set(_packages.map { $0.packageID.lowercased() }).count
		var latest: [String: StorePackage] = [:]
		for package in _filtered {
			let key = package.packageID.lowercased()
			if let current = latest[key] {
				if StorePackage.newestFirst(package, current) {
					latest[key] = package
				}
			} else {
				latest[key] = package
			}
		}
		_filteredCache = latest.values.sorted {
			let order = $0.name.localizedCaseInsensitiveCompare($1.name)
			if order != .orderedSame { return order == .orderedAscending }
			return $0.packageID.lowercased() < $1.packageID.lowercased()
		}
	}

	/// Round-robin across sources so no single repo
	/// fills the shelf; deterministic daily seed so
	/// picks rotate day to day without reshuffling
	/// under the finger. Capped at 24, computed once
	/// per packages publish, never per body pass.
	private static func _makeFeaturedPool(from packages: [StorePackage]) -> [StorePackage] {
		var latest: [String: StorePackage] = [:]
		for package in packages {
			let key = package.packageID.lowercased()
			if let current = latest[key] {
				if StorePackage.newestFirst(package, current) { latest[key] = package }
			} else { latest[key] = package }
		}
		let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
		func seed(_ package: StorePackage) -> UInt64 {
			var hash: UInt64 = 1469598103934665603 ^ UInt64(day)
			for byte in package.packageID.lowercased().utf8 {
				hash = (hash ^ UInt64(byte)) &* 1099511628211
			}
			return hash
		}
		var bySource: [String: [StorePackage]] = [:]
		for package in latest.values { bySource[package.source.name, default: []].append(package) }
		// Scores precomputed once: hashing inside a sort
		// comparator over thousands of packages would
		// hitch the main thread on every publish.
		var queues: [[StorePackage]] = bySource.values.map { queue in
			queue.map { package in
				(rank: (package.iconURL != nil && !package.description.isEmpty) ? 0 : 1,
				 seed: seed(package), package: package)
			}
			.sorted { ($0.rank, $0.seed) < ($1.rank, $1.seed) }
			.map(\.package)
		}
		queues.sort { ($0.first?.source.name ?? "") < ($1.first?.source.name ?? "") }
		var pool: [StorePackage] = []
		var round = 0
		while pool.count < 24 {
			var added = false
			for queue in queues where round < queue.count {
				pool.append(queue[round]); added = true
				if pool.count >= 24 { break }
			}
			if !added { break }
			round += 1
		}
		return pool
	}

	/// Every known version of a package, newest first,
	/// exact duplicates (same source/version/arch/file)
	/// collapsed — for the package page picker.
	private func _versions(of package: StorePackage) -> [StorePackage] {
		var seen = Set<String>()
		return _packages
			.filter { $0.packageID.lowercased() == package.packageID.lowercased() }
			.filter {
				seen.insert($0.source.name + "|" + $0.version + "|"
					+ $0.architecture + "|" + $0.filename).inserted
			}
			.sorted(by: StorePackage.newestFirst)
	}

	// MARK: - Content (split for typechecker)
	//
	// _content was one ~200-line expression: header +
	// filters + state branches + paged rows + every
	// modifier. The Swift typechecker timed out solving
	// it as a single unit. Each piece below is its own
	// small @ViewBuilder with typed parameters, so each
	// is solved independently. Behaviour is unchanged.

	@ViewBuilder
	private func _content(filtered: [StorePackage]) -> some View {
		_scrollContent(filtered: filtered)
		.searchable(text: $_query, prompt: "Search tweaks & themes")
		.onChange(of: _query) { _ in _visibleCount = Self._pageSize; _refreshFiltered() }
		.onChange(of: _category) { _ in _visibleCount = Self._pageSize; _refreshFiltered() }
		.onChange(of: _source?.id) { _ in _visibleCount = Self._pageSize }
		.onChange(of: _packages) { _ in _refreshFiltered(); if _source == nil { _featuredPool = Self._makeFeaturedPool(from: _packages) } }
		.wasmPullRefresh(model: _pullRefresh, space: "wasmTweakStoreScroll") { await _load(forceRefresh: true) }
		.task {
			_restoreSources()
			if _packages.isEmpty { await _load() }
		}
		// Sileo-like package page: push inside the Tweaks
		// tab's NavigationStack (iOS 16 isPresented form,
		// same pattern as TweaksView's folder push).
		.navigationDestination(isPresented: Binding(
			get: { _selected != nil },
			set: { if !$0 { _selected = nil } }
		)) {
			if let package = _selected {
				_TweakPackageDetailView(package: package,
										versions: _versions(of: package))
			}
		}
		.sheet(isPresented: $_showAddSource) {
			_AddTweakSourceView { newSources, invalidCount in
				// Dedupe against everything already in the
				// store (and within the batch itself, which
				// the parser already collapsed): adding the
				// same repo twice must never create twins.
				var seen = Set(_sources.map { _TweakSourceParser.dedupeKey(for: $0.url) })
				var added: [TweakSource] = []
				var duplicates = 0
				for source in newSources {
					if seen.insert(_TweakSourceParser.dedupeKey(for: source.url)).inserted {
						added.append(source)
					} else {
						duplicates += 1
					}
				}
				_sources += added
				_persistSources()
				// Land on All Sources so everything just
				// added is visible in one list.
				_source = nil
				Task { await _load() }
				var parts = ["\(added.count) source\(added.count == 1 ? "" : "s") added."]
				if duplicates > 0 {
					parts.append("\(duplicates) duplicate\(duplicates == 1 ? "" : "s") skipped.")
				}
				if invalidCount > 0 {
					parts.append("\(invalidCount) invalid link\(invalidCount == 1 ? "" : "s") skipped.")
				}
				let summary = parts.joined(separator: " ")
				// Let the sheet finish dismissing before
				// the alert tries to present over it.
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
					_toast = summary
				}
			}
		}
		.sheet(item: $_loginSource) { source in
			_TweakStoreLoginView(source: source)
		}
		.alert("Tweak Store", isPresented: Binding(
			get: { _toast != nil }, set: { if !$0 { _toast = nil } })) {
			Button("OK", role: .cancel) {}
		} message: {
			Text(_toast ?? "")
		}
	}

	private func _scrollContent(filtered: [StorePackage]) -> some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 16) {
				WasmPullMarker(model: _pullRefresh, space: "wasmTweakStoreScroll")
				_header
				// Filter rows: source avatars over category
				// tiles, directly on the page — no box.
				_filterCard
				_loginButton
				_stateContent(filtered: filtered)
			}
			.padding()
		}
	}

	/// Approved mockup header: date eyebrow over a
	/// big title, add-source trailing.
	private var _header: some View {
		VStack(alignment: .leading, spacing: 2) {
			_headerDate
			_headerTitleRow
		}
	}

	private var _headerDate: some View {
		Text(verbatim: Date.now.formatted(
			.dateTime.weekday(.wide).day().month(.wide)))
			.font(.subheadline.weight(.semibold))
			.foregroundStyle(.secondary)
	}

	private var _headerTitleRow: some View {
		HStack(alignment: .firstTextBaseline, spacing: 8) {
			Text("Tweak Store").font(.largeTitle.bold())
				.lineLimit(1)
				.minimumScaleFactor(0.8)
			_newBadge
			Spacer()
			NewTag(setting: "tweakStore.multiSource")
			_addSourceButton
		}
	}

	private var _newBadge: some View {
		Text("NEW")
			.font(.caption2.bold())
			.lineLimit(1)
			.fixedSize()
			.padding(.horizontal, 6).padding(.vertical, 2)
			.background(Color.blue, in: Capsule())
			.foregroundStyle(.white)
	}

	private var _addSourceButton: some View {
		Button {
			_showAddSource = true
		} label: {
			Image(systemName: "plus")
				.font(.headline)
				.frame(width: 38, height: 38)
				.background(Color.primary.opacity(0.08), in: Circle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Add source")
	}

	@ViewBuilder
	private var _loginButton: some View {
		if let source = _source, source.requiresLogin || TweakStoreAccount.token(for: source) != nil {
			Button {
				_loginSource = source
			} label: {
				Label(
					TweakStoreAccount.token(for: source) == nil
						? "Sign in to \(source.name) for your purchased tweaks"
						: "Signed in to \(source.name) — tap to update",
					systemImage: "person.crop.circle")
					.font(.subheadline)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	@ViewBuilder
	private func _stateContent(filtered: [StorePackage]) -> some View {
		if _loading {
			_loadingView
		} else if let error = _error {
			_errorView(error)
		} else if filtered.isEmpty {
			_emptyView
		} else {
			_packageList(filtered: filtered)
		}
	}

	private var _loadingView: some View {
		HStack { Spacer(); ProgressView("Loading \(_source?.name ?? "All Sources")…"); Spacer() }
			.padding(.vertical, 40)
	}

	private func _errorView(_ message: String) -> some View {
		VStack(spacing: 10) {
			Image(systemName: "exclamationmark.triangle").font(.largeTitle)
			Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
			Button("Try Again") { Task { await _load(forceRefresh: true) } }
				.buttonStyle(.borderedProminent)
		}
		.frame(maxWidth: .infinity).padding(.vertical, 40)
	}

	private var _emptyView: some View {
		Text("No packages. Pull a different source or clear the search.")
			.foregroundStyle(.secondary).padding(.vertical, 30)
	}

	@ViewBuilder
	private func _packageList(filtered: [StorePackage]) -> some View {
		if _query.isEmpty, !_featuredPool.isEmpty {
			_TweakOfDayShelf(pool: _featuredPool) { _selected = $0 }
				.equatable()
		}
		_listHeader(filteredCount: filtered.count)
		_packageRows(filtered: filtered)
	}

	private func _listHeader(filteredCount: Int) -> some View {
		HStack(alignment: .firstTextBaseline) {
			Text("Essential Tweaks").font(.title3.bold())
			Spacer()
			Text(filteredCount == _uniqueTotal
				? "\(_uniqueTotal) packages"
				: "\(filteredCount) of \(_uniqueTotal) packages")
				.font(.caption).foregroundStyle(.secondary)
				.lineLimit(1)
				.fixedSize()
		}
	}

	// Rows live directly in the outer LazyVStack:
	// a LazyVGrid nested inside it made scroll
	// height estimation jump while scrolling
	// (the glitch). Landscape pairs two fixed-
	// height rows per line, same identity.
	private func _packageRows(filtered: [StorePackage]) -> some View {
		let visible: [StorePackage] = Array(filtered.prefix(_visibleCount))
		let columns: Int = _isLandscape ? 2 : 1
		let rowStarts: [Int] = Array(stride(from: 0, to: visible.count, by: columns))
		return ForEach(rowStarts, id: \.self) { (start: Int) in
			_packageRowLine(start: start, visible: visible, columns: columns, filtered: filtered)
		}
	}

	private func _packageRowLine(start: Int, visible: [StorePackage],
								 columns: Int, filtered: [StorePackage]) -> some View {
		// Extract the slice as a typed array first:
		// ForEach over an ArraySlice with inferred
		// identity was a typechecker hot spot.
		let end: Int = min(start + columns, visible.count)
		let rowPackages: [StorePackage] = Array(visible[start..<end])
		return HStack(alignment: .top, spacing: 12) {
			ForEach(rowPackages, id: \.id) { (package: StorePackage) in
				_PackageRow(package: package) { _selected = package }
					.equatable()
					.frame(maxWidth: .infinity)
			}
			if columns == 2, start + 1 >= visible.count {
				Color.clear.frame(height: 76).frame(maxWidth: .infinity)
			}
		}
		.frame(height: 76)
		.onAppear {
			_paginateIfNeeded(start: start, columns: columns,
							  visibleCount: visible.count, filtered: filtered)
		}
	}

	private func _paginateIfNeeded(start: Int, columns: Int,
								   visibleCount: Int, filtered: [StorePackage]) {
		// Paginate early (15 rows before the
		// end), not at a bottom spinner:
		// appending while the end is off
		// screen cannot shift scroll.
		let threshold: Int = start + columns * 15
		guard threshold >= visibleCount else { return }
		guard _visibleCount < filtered.count else { return }
		let next: [StorePackage] = Array(filtered.dropFirst(_visibleCount).prefix(Self._pageSize))
		_visibleCount += Self._pageSize
		Task.detached(priority: .utility) {
			for package in next {
				if let url = package.iconURL {
					_ = await _PackageIconCache.shared.image(for: url, maxPixel: 132)
				}
			}
		}
	}

	// MARK: - Filter card (sources + categories)

	/// Collapse/expand motion for the filter rows: a light
	/// spring, opacity + scale only — no live blur, nothing
	/// that can drag the store to 1 fps. Reduce Motion gets
	/// a plain crossfade.
	private var _filterAnimation: Animation {
		_reduceMotion
			? .easeInOut(duration: 0.2)
			: .spring(response: 0.35, dampingFraction: 0.82)
	}

	private var _collapseTransition: AnyTransition {
		_reduceMotion
			? .opacity
			: .opacity.combined(with: .scale(scale: 0.6, anchor: .leading))
	}

	/// One compact clear-glass card hugging both filter
	/// rows: source avatar circles over category icon
	/// tiles. A single glass surface for the whole card;
	/// chips inside are flat fills, never blur-per-chip.
	/// Tapping All Sources (or the All category) toggles
	/// the rest of its row hidden/shown with animation.
	private var _filterCard: some View {
		// Landscape: source avatars and category tiles sit
		// side by side (each row scrolls in its half)
		// instead of stacking ~150pt of filters into a
		// ~390pt-tall screen. Portrait stacks as before.
		let layout: AnyLayout = _isLandscape
			? AnyLayout(HStackLayout(alignment: .top, spacing: 6))
			: AnyLayout(VStackLayout(spacing: 6))
		return layout {
			_sourcesRow
			_categoriesRow
		}
		// No box around the filter rows (Mustafa 2026-12-30):
		// avatars and category tiles sit directly on the page.
		.padding(.vertical, 2)
	}

	private var _sourcesRow: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(alignment: .top, spacing: 11) {
				_allSourcesAvatar
				if _sourcesExpanded {
					ForEach(_sources, id: \.id) { (source: TweakSource) in
						_sourceAvatarItem(source)
					}
				}
				_addSourceAvatar
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 3)
		}
	}

	private var _allSourcesAvatar: some View {
		_sourceAvatar(
			name: "All Sources", selected: _source == nil,
			symbol: "square.grid.2x2.fill", login: nil,
			expanded: _sourcesExpanded
		) {
			// Every tap selects All Sources and
			// toggles the other avatars: from a
			// specific source the first tap selects
			// All + collapses, the next expands.
			let wasAll: Bool = _source == nil
			_source = nil
			withAnimation(_filterAnimation) {
				_sourcesExpanded.toggle()
			}
			if !wasAll { Task { await _load() } }
		}
		.accessibilityValue(_sourcesExpanded ? "Expanded" : "Collapsed")
		.accessibilityHint(_sourcesExpanded
			? "Double tap to hide the other sources"
			: "Double tap to show the other sources")
	}

	private func _sourceAvatarItem(_ source: TweakSource) -> some View {
		let loginSymbol: String? = source.requiresLogin
			? (TweakStoreAccount.token(for: source) == nil
				? "person.crop.circle.badge.questionmark"
				: "person.crop.circle.badge.checkmark")
			: nil
		return _sourceAvatar(
			source: source,
			name: source.name,
			selected: _source?.id == source.id,
			symbol: nil,
			login: loginSymbol
		) {
			_source = source
			Task { await _load() }
		}
		.transition(_collapseTransition)
		.contextMenu {
			if source.requiresLogin {
				Button("Sign in to \(source.name)") { _loginSource = source }
			}
			Button("Remove source", role: .destructive) { _remove(source) }
		}
	}

	/// Add-source circle at the end of the row,
	/// same sheet as the header plus.
	private var _addSourceAvatar: some View {
		Button {
			_showAddSource = true
		} label: {
			VStack(spacing: 4) {
				Image(systemName: "plus")
					.font(.headline.weight(.semibold))
					.frame(width: 52, height: 52)
					.background(Color.primary.opacity(0.06), in: Circle())
					.overlay(Circle().strokeBorder(
						Color.primary.opacity(0.14), lineWidth: 0.8))
					.frame(height: 56)
				Text("Add")
					.font(.caption2.weight(.medium))
					.foregroundStyle(.secondary)
			}
			.frame(width: 68)
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Add source")
	}

	private var _categoriesRow: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 7.5) {
				// All stays visible and toggles the rest,
				// exactly like All Sources above.
				_storeCategoryTile("All")
				if _categoriesExpanded {
					ForEach(Array(Self._categories.dropFirst()), id: \.self) { (category: String) in
						_storeCategoryTile(category)
							.transition(_collapseTransition)
					}
				}
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 3)
		}
	}

	/// Circular source avatar with its name underneath.
	/// All Sources carries the grid symbol on blue; every
	/// other source shows its real repo picture, with its
	/// initial on a deterministic harmonious colour only
	/// as the loading/failure fallback. Selected = blue ring + bold
	/// label. Login state stays as a small badge.
	private func _sourceAvatar(source: TweakSource? = nil,
							   name: String, selected: Bool,
							   symbol: String?, login: String?,
							   expanded: Bool? = nil,
							   action: @escaping () -> Void) -> some View {
		Button(action: action) {
			VStack(spacing: 4) {
				ZStack {
					Circle()
						.fill(_sourceGradient(name: name, symbol: symbol))
						.frame(width: 52, height: 52)
					if let symbol {
						// Centred, proportionally sized grid
						// glyph (Mustafa 2026-12-30: the
						// All Sources icon looked off-centre
						// and small).
						Image(systemName: symbol)
							.font(.system(size: 22, weight: .semibold))
							.foregroundStyle(.white)
							.frame(width: 52, height: 52)
					} else if let source {
						// The source's real picture instead
						// of the drawn letter circle
						// (Mustafa, 2026-12-30); the letter
						// stays only while it loads or if
						// the repo has no picture.
						_SourceIconView(source: source, name: name)
							.id(source.url.absoluteString)
					} else {
						Text(String(name.prefix(1)).uppercased())
							.font(.title3.bold())
							.foregroundStyle(.white)
					}
					if let login {
						Image(systemName: login)
							.font(.system(size: 13, weight: .semibold))
							.foregroundStyle(.blue)
							.background(Circle().fill(Color(UIColor.systemBackground)))
							.offset(x: 18, y: 18)
					}
					// Collapse affordance on All Sources only:
					// chevron points up while expanded (tap to
					// hide the rest), down while collapsed.
					if let expanded {
						// Small blue badge, white chevron,
						// white border, fully inside the
						// 56pt frame and above the selected
						// ring — never a clipped white blob
						// (Mustafa 2026-12-30).
						Image(systemName: "chevron.down")
							.font(.system(size: 9, weight: .bold))
							.foregroundStyle(.white)
							.frame(width: 18, height: 18)
							.background(Circle().fill(Color.blue))
							.overlay(Circle().strokeBorder(
								Color(UIColor.systemBackground), lineWidth: 2))
							.rotationEffect(.degrees(expanded ? 180 : 0))
							.animation(_reduceMotion ? nil : _filterAnimation, value: expanded)
							.offset(x: 17, y: 17)
							.zIndex(2)
					}
				}
				.frame(width: 56, height: 56)
				.background {
					if selected {
						// Ring sits outside the 52pt circle,
						// inside the frame, never clipped,
						// and behind the chevron badge.
						Circle().stroke(Color.blue, lineWidth: 2.5)
							.frame(width: 55, height: 55)
					}
				}
				.scaleEffect(selected && !_reduceMotion ? 1.0 : 0.97)
				Text(name)
					.font(.caption2.weight(selected ? .bold : .medium))
					.foregroundStyle(selected ? .primary : .secondary)
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.minimumScaleFactor(0.75)
					.fixedSize(horizontal: false, vertical: true)
			}
			// Column widens for long custom names so the
			// label is never ellipsis-truncated or clipped.
			.frame(width: name.count > 14 ? 92 : 68)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.animation(_reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
		.accessibilityLabel(name)
		.accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
	}

	/// Stable per-source colour: same source, same hue,
	/// every launch — no random reshuffle.
	private func _sourceGradient(name: String, symbol: String?) -> LinearGradient {
		if symbol != nil {
			return LinearGradient(colors: [.blue, .indigo],
								  startPoint: .topLeading, endPoint: .bottomTrailing)
		}
		let seed = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
		let hue = Double(seed % 360) / 360.0
		return LinearGradient(
			colors: [Color(hue: hue, saturation: 0.62, brightness: 0.82),
					 Color(hue: hue, saturation: 0.78, brightness: 0.62)],
			startPoint: .topLeading, endPoint: .bottomTrailing)
	}

	/// Glass category tile: icon over label, filled blue
	/// when selected, flat clear fill otherwise (the card
	/// already carries the one glass surface).
	private func _storeCategoryTile(_ category: String) -> some View {
		let selected = _category == category
		let isAll = category == "All"
		return Button {
			_category = category
			// All also toggles the other tiles, mirroring
			// All Sources: first tap from another category
			// selects All + collapses, next expands.
			if isAll {
				withAnimation(_filterAnimation) {
					_categoriesExpanded.toggle()
				}
			}
		} label: {
			VStack(spacing: 3) {
				Image(systemName: Self._categorySymbol(category))
					.font(.body.weight(.semibold))
				Text(category)
					.font(.caption.weight(.semibold))
					.lineLimit(1)
					.fixedSize(horizontal: true, vertical: false)
			}
			.frame(minWidth: 62)
			.padding(.horizontal, 6)
			.padding(.vertical, 7)
			.background(
				selected ? Color.blue : Color.primary.opacity(0.06),
				in: RoundedRectangle(cornerRadius: 16, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: 16, style: .continuous)
					.strokeBorder(Color.primary.opacity(selected ? 0 : 0.1),
								  lineWidth: 0.7))
			.foregroundStyle(selected ? .white : .primary)
			.contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
			.overlay(alignment: .topTrailing) {
				// Collapse affordance on All only, mirroring
				// the All Sources avatar chevron.
				if isAll {
					Image(systemName: "chevron.down")
						.font(.system(size: 8, weight: .bold))
						.foregroundStyle(selected ? .white : .blue)
						.frame(width: 16, height: 16)
						.background(Circle().fill(
							selected ? Color.white.opacity(0.25)
								: Color(UIColor.systemBackground)))
						.rotationEffect(.degrees(
							_categoriesExpanded ? 180 : 0))
						.animation(_reduceMotion ? nil : _filterAnimation,
								   value: _categoriesExpanded)
						.offset(x: -3, y: 3)
				}
			}
		}
		.buttonStyle(.plain)
		.accessibilityLabel("\(category) category")
		.accessibilityValue(isAll
			? (_categoriesExpanded ? "Expanded" : "Collapsed") : "")
		.accessibilityHint(isAll
			? (_categoriesExpanded
				? "Double tap to hide the other categories"
				: "Double tap to show the other categories")
			: "")
		.accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
	}

	private static func _categorySymbol(_ category: String) -> String {
		switch category {
		case "Theming": return "paintpalette"
		case "Utility": return "wrench.and.screwdriver"
		case "UI": return "slider.horizontal.3"
		case "Games": return "gamecontroller"
		case "Social": return "person.2"
		default: return "square.grid.2x2"
		}
	}

	private func _load(forceRefresh: Bool = false) async {
		_loadGeneration += 1
		let generation = _loadGeneration
		_error = nil
		// Instant open (Mustafa, 2026-12-30): paint the
		// cached snapshot first — no spinner wait when the
		// unified cache has anything — then refresh behind
		// it. Fresh indexes answer from cache with zero
		// requests; stale ones revalidate conditionally.
		if let source = _source {
			let cached = await TweakStoreService.cachedPackages(source: source)
			guard generation == _loadGeneration else { return }
			if !cached.isEmpty { _packages = cached }
			_loading = _packages.isEmpty
			do {
				let fresh = try await TweakStoreService.fetchPackages(
					source: source, forceRefresh: forceRefresh)
					.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
				guard generation == _loadGeneration else { return }
				_packages = fresh
			} catch {
				guard generation == _loadGeneration else { return }
				if _packages.isEmpty {
					_error = "Could not load \(source.name). Check the source URL and your connection, then try again."
				}
			}
		} else {
			// All Sources: cached snapshots merged first,
			// then every source refreshed with bounded
			// concurrency (4), publishing incrementally as
			// each lands instead of waiting for the slowest
			// repo. Cap each source at 300 packages so one giant repo
			// (BigBoss) cannot swamp the list or render; a
			// dead source never blocks the rest.
			let sources = _sources
			func merged(_ perSource: [[StorePackage]]) -> [StorePackage] {
				// Keep every version: the list collapses
				// to latest per package, the package page
				// offers all of them for download.
				perSource.flatMap { $0 }
					.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
			}
			let cachedAll = await withTaskGroup(of: [StorePackage].self) { group in
				for source in sources {
					group.addTask { await TweakStoreService.cachedPackages(source: source) }
				}
				var all: [[StorePackage]] = []
				for await packages in group { all.append(packages) }
				return all
			}
			guard generation == _loadGeneration else { return }
			let cachedMerged = merged(cachedAll)
			if !cachedMerged.isEmpty { _packages = cachedMerged }
			_loading = _packages.isEmpty

			var perSource: [String: [StorePackage]] = [:]
			var index: Int = 0
			while index < sources.count {
				let chunkEnd: Int = min(index + 4, sources.count)
				let chunk = Array(sources[index..<chunkEnd])
				let landed = await withTaskGroup(of: (String, [StorePackage]).self) { group in
					for source in chunk {
						group.addTask {
							let packages = (try? await TweakStoreService.fetchPackages(
								source: source, forceRefresh: forceRefresh)) ?? []
							// Cap by unique packages, keeping
							// every version of each kept one.
							let sorted = packages.sorted {
								$0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
							}
							var seen = Set<String>()
							var kept: [StorePackage] = []
							for package in sorted {
								let key = package.packageID.lowercased()
								if seen.contains(key) {
									kept.append(package)
								} else if seen.count < 300 {
									seen.insert(key)
									kept.append(package)
								}
							}
							return (source.id.uuidString, kept)
						}
					}
					var results: [(String, [StorePackage])] = []
					for await result in group { results.append(result) }
					return results
				}
				for (id, packages) in landed { perSource[id] = packages }
				guard generation == _loadGeneration else { return }
				// Publish once at the end: re-sorting and
				// re-publishing after every chunk reshuffled
				// rows under the user's finger — the scroll
				// glitch. Cached snapshot already paints.
				index += chunk.count
			}
			guard generation == _loadGeneration else { return }
			let finalMerged = merged(Array(perSource.values))
			if !finalMerged.isEmpty { _packages = finalMerged }
			if _packages.isEmpty {
				_error = "Could not load any source. Check your connection, then try again."
			}
		}
		_loading = false
		// Vice-versa warm-up: app sources revalidate behind
		// the store (stale-only, coalesced by their loader).
		Task.detached(priority: .utility) {
			await SourcesViewModel.shared.refreshStale(Storage.shared.getSources())
		}
	}

	private func _restoreSources() {
		guard !_sourcesData.isEmpty,
			let decoded = try? JSONDecoder().decode([TweakSource].self, from: _sourcesData),
			!decoded.isEmpty else { return }
		_sources = decoded
		if let current = _source, !_sources.contains(where: { $0.id == current.id }) {
			_source = nil
		}
	}

	private func _persistSources() {
		_sourcesData = (try? JSONEncoder().encode(_sources)) ?? Data()
	}

	private func _remove(_ source: TweakSource) {
		_sources.removeAll { $0.id == source.id }
		if _sources.isEmpty { _sources = TweakSource.defaults }
		if _source?.id == source.id {
			_source = nil
			Task { await _load() }
		}
		_persistSources()
	}
}


/// Tweak of the Day shelf (Mustafa, 2026-12-31):
/// several cards side by side in a horizontal lazy
/// shelf drawn round-robin from ALL jailbreak
/// sources. Manual swipe only — the cards never
/// change by themselves: no timer, no auto-rotation,
/// no offset state. The whole pool (capped at 24)
/// is swipeable. No-hang rules: fixed card size,
/// LazyHStack (only visible cards build), cached
/// downsampled icons, flat gradients (no live blur).
private struct _TweakOfDayShelf: View, Equatable {
	let pool: [StorePackage]
	let onTap: (StorePackage) -> Void

	static func == (lhs: _TweakOfDayShelf, rhs: _TweakOfDayShelf) -> Bool {
		lhs.pool.map { $0.id + ($0.isCommercial ? "|paid" : "") }
			== rhs.pool.map { $0.id + ($0.isCommercial ? "|paid" : "") }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Label("TWEAK OF THE DAY", systemImage: "sparkles")
				.font(.caption.bold()).kerning(0.8)
				.foregroundStyle(.secondary)
			ScrollView(.horizontal, showsIndicators: false) {
				LazyHStack(spacing: 12) {
					ForEach(Array(pool.enumerated()), id: \.element.id) { index, package in
						_card(package, index: index)
					}
				}
				.padding(.horizontal, 16).padding(.vertical, 2)
			}
			// Bleed to the page edges like Home shelves.
			.padding(.horizontal, -16)
		}
	}

	private func _card(_ package: StorePackage, index: Int) -> some View {
		let palettes: [[Color]] = [
			[.indigo, .purple, .blue], [.teal, .blue], [.purple, .pink],
			[.orange, .red], [.green, .teal], [.blue, .cyan],
		]
		return Button { onTap(package) } label: {
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 10) {
					_PackageIconView(package: package, size: 48, cornerRadius: 14,
									 glyphFont: .title3,
									 background: .white.opacity(0.18),
									 foreground: .white)
					VStack(alignment: .leading, spacing: 2) {
						Text(package.name).font(.headline).lineLimit(2)
							.multilineTextAlignment(.leading)
						Text("\(package.section.isEmpty ? package.source.name : package.section) · v\(package.version)")
							.font(.caption).foregroundStyle(.white.opacity(0.85))
							.lineLimit(1).minimumScaleFactor(0.75)
					}
					Spacer(minLength: 0)
				}
				Text(package.description.isEmpty ? package.source.name : package.description)
					.font(.subheadline).foregroundStyle(.white.opacity(0.9))
					.lineLimit(2).multilineTextAlignment(.leading)
					.frame(height: 42, alignment: .topLeading)
				HStack(spacing: 8) {
					Text(package.source.name)
						.font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
						.padding(.horizontal, 10).padding(.vertical, 5)
						.background(.white.opacity(0.18), in: Capsule())
					if package.isCommercial { _PaidBadge() }
					Spacer()
					Text("GET")
						.font(.subheadline.bold()).lineLimit(1).fixedSize()
						.padding(.horizontal, 20).padding(.vertical, 7)
						.background(Color.blue, in: Capsule())
						.foregroundStyle(.white)
				}
			}
			.foregroundStyle(.white)
			.padding(16)
			.frame(width: 264, height: 188, alignment: .topLeading)
			.background(
				LinearGradient(colors: palettes[index % palettes.count],
							   startPoint: .topLeading, endPoint: .bottomTrailing),
				in: RoundedRectangle(cornerRadius: 24, style: .continuous))
		}
		.buttonStyle(.plain)
	}
}

/// Paid badge (Mustafa, 2026-12-31): shown only
/// from real metadata — the APT `Tag:
/// cydia::commercial` flag (`isCommercial`), or a
/// real non-zero vendor price on the detail page.
/// Never guessed from the source or the name.
private struct _PaidBadge: View {
	var body: some View {
		Label("PAID", systemImage: "lock.fill")
			.font(.caption2.bold())
			.lineLimit(1).fixedSize()
			.padding(.horizontal, 8).padding(.vertical, 4)
			.background(Color.orange, in: Capsule())
			.foregroundStyle(.white)
			.accessibilityLabel("Paid tweak")
	}
}

// MARK: - Package images

/// One package row, Equatable on the package alone:
/// appending the next page (or a background refresh
/// publishing) must not re-render rows already on
/// screen — that re-render was the scroll hitch.
private struct _PackageRow: View, Equatable {
	let package: StorePackage
	let onTap: () -> Void

	static func == (lhs: _PackageRow, rhs: _PackageRow) -> Bool {
		lhs.package == rhs.package
	}

	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 12) {
				_PackageIconView(package: package, size: 44, cornerRadius: 14,
								 glyphFont: .title3,
								 background: Color.blue.opacity(0.14),
								 foreground: .blue)
				VStack(alignment: .leading, spacing: 2) {
					HStack(alignment: .top, spacing: 6) {
						Text(package.name).font(.headline).lineLimit(2)
							.minimumScaleFactor(0.8)
							.multilineTextAlignment(.leading)
						if package.isCommercial { _PaidBadge() }
					}
					.frame(height: 42, alignment: .topLeading)
					Text("\(package.source.name) · v\(package.version)\(package.sizeText.isEmpty ? "" : " · \(package.sizeText)")\(package.section.isEmpty ? "" : " · \(package.section)")")
						.font(.caption).foregroundStyle(.secondary).lineLimit(1)
						.minimumScaleFactor(0.75)
				}
				.frame(height: 58, alignment: .topLeading)
				Spacer()
				Text("GET")
					.font(.caption.bold())
					.lineLimit(1)
					.fixedSize()
					.padding(.horizontal, 14).padding(.vertical, 7)
					.background(Color.blue.opacity(0.16), in: Capsule())
					.foregroundStyle(.blue)
					.layoutPriority(1)
			}
			.padding(.horizontal, 12).padding(.vertical, 9)
			.frame(height: 76)
			// Flat fill + hairline, never material: a blur
			// pass per row is what made this page hitch.
			.background(Color.primary.opacity(0.06),
						in: RoundedRectangle(cornerRadius: 20, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))
		}
		.buttonStyle(.plain)
	}
}

/// A jailbreak source's real picture, circular-cropped
/// to the 52pt avatar. Letter-on-gradient underneath
/// while it loads and if the repo has no picture —
/// never a broken-image hole.
private struct _SourceIconView: View {
	let source: TweakSource
	let name: String
	@State private var _image: UIImage?

	var body: some View {
		ZStack {
			if let _image {
				Image(uiImage: _image)
					.resizable()
					.scaledToFill()
					.frame(width: 52, height: 52)
					.clipShape(Circle())
			} else {
				Text(String(name.prefix(1)).uppercased())
					.font(.title3.bold())
					.foregroundStyle(.white)
			}
		}
		.task(id: source.url) {
			guard let data = await TweakStoreService
				.sourceIconData(for: source),
				let image = UIImage(data: data)
			else { return }
			_image = image
		}
	}
}

/// Package icon tile at a fixed size (no layout shift):
/// the repo's Icon image when it exists and loads, the
/// paintpalette/wrench glyph otherwise — including when
/// the image fails, so a dead icon URL never shows a
/// broken placeholder.
private struct _PackageIconView: View {
	let package: StorePackage
	let size: CGFloat
	let cornerRadius: CGFloat
	let glyphFont: Font
	let background: Color
	let foreground: Color

	@State private var _image: UIImage?

	var body: some View {
		ZStack {
			_glyph
			if let _image {
				Image(uiImage: _image).resizable().scaledToFill()
			}
		}
		.frame(width: size, height: size)
		.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
		.task(id: package.iconURL) {
			guard let iconURL = package.iconURL else { return }
			_image = await _PackageIconCache.shared.image(for: iconURL, maxPixel: Int(size * 3))
		}
	}

	private var _glyph: some View {
		Image(systemName: package.isTheme ? "paintpalette.fill" : "wrench.and.screwdriver.fill")
			.font(glyphFont)
			.frame(width: size, height: size)
			.background(background)
			.foregroundStyle(foreground)
	}
}

/// Downsampled package-icon cache: AsyncImage decoded
/// full-size repo icons on the main thread per row —
/// a scroll-glitch source. Icons decode off-main at
/// tile size (x3) once, then paint from memory.
private final class _PackageIconCache: @unchecked Sendable {
	static let shared = _PackageIconCache()
	private let _cache = NSCache<NSURL, UIImage>()
	private var _inFlight: [URL: Task<UIImage?, Never>] = [:]
	private let _lock = NSLock()

	// Not an actor: awaiting inside an actor serialized
	// every icon load behind the previous one, so rows
	// painted in bursts while scrolling. Lock only guards
	// the dictionaries; loads run in parallel off-main.
	func image(for url: URL, maxPixel: Int) async -> UIImage? {
		if let hit = _cache.object(forKey: url as NSURL) { return hit }
		_lock.lock()
		if let task = _inFlight[url] { _lock.unlock(); return await task.value }
		_lock.unlock()
		let task = Task<UIImage?, Never>.detached(priority: .utility) {
			var request = URLRequest(url: url)
			request.cachePolicy = .returnCacheDataElseLoad
			guard let (data, response) = try? await URLSession.shared.data(for: request),
				(response as? HTTPURLResponse)?.statusCode == 200,
				let source = CGImageSourceCreateWithData(data as CFData, nil),
				let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
					kCGImageSourceCreateThumbnailFromImageAlways: true,
					kCGImageSourceThumbnailMaxPixelSize: maxPixel,
					kCGImageSourceCreateThumbnailWithTransform: true,
				] as CFDictionary)
			else { return nil }
			return UIImage(cgImage: thumb)
		}
		_lock.lock(); _inFlight[url] = task; _lock.unlock()
		let image = await task.value
		_lock.lock(); _inFlight[url] = nil; _lock.unlock()
		if let image { _cache.setObject(image, forKey: url as NSURL) }
		return image
	}
}

/// One screenshot, loaded lazily with the shared URL
/// cache. On failure it reports back so the carousel
/// drops the item entirely instead of showing a hole.
private struct _ScreenshotView: View {
	let url: URL
	var contentMode: ContentMode = .fit
	var onFailure: (URL) -> Void = { _ in }
	@State private var _image: UIImage?

	var body: some View {
		ZStack {
			if let _image {
				Image(uiImage: _image)
					.resizable()
					.aspectRatio(contentMode: contentMode)
			} else {
				Color.primary.opacity(0.06)
					.overlay(ProgressView().controlSize(.small))
			}
		}
		.task(id: url) {
			guard _image == nil else { return }
			var request = URLRequest(url: url)
			request.cachePolicy = .returnCacheDataElseLoad
			if let (data, response) = try? await URLSession.shared.data(for: request),
				(response as? HTTPURLResponse)?.statusCode == 200,
				let loaded = UIImage(data: data) {
				_image = loaded
			} else if !Task.isCancelled {
				onFailure(url)
			}
		}
	}
}

// MARK: - Package page (Sileo-like)

/// Full package page pushed from any row, Essential item or
/// Tweak of the Day, modelled on Sileo's depiction layout:
/// big icon + name header with GET, info chips, description,
/// details list, sticky download bar. Architecture is plain
/// metadata only — every package downloads normally whatever
/// its architecture (Mustafa, 2026-12-30).
private struct _TweakPackageDetailView: View {
	/// All versions of this package, newest first;
	/// `package` is the one currently chosen (starts
	/// at the latest, the row that was tapped).
	let versions: [StorePackage]
	@State private var _chosen: StorePackage
	private var package: StorePackage { _chosen }
	@Environment(\.openURL) private var _openURL
	@Environment(\.verticalSizeClass) private var _verticalSizeClass
	private var _isLandscape: Bool { _verticalSizeClass == .compact }
	@State private var _downloading = false
	/// Saved version ids: downloading v3.5 must not
	/// mark v4.3 saved, and switching back keeps it.
	@State private var _savedIDs: Set<String> = []
	private var _saved: Bool { _savedIDs.contains(package.versionRowID) }
	@State private var _copied = false
	@State private var _error: String?
	/// Screenshot URLs: APT/GitHub ones immediately,
	/// SileoDepiction ones merged in when the lazy
	/// fetch lands. Failed images remove themselves.
	@State private var _screenshots: [URL]
	@State private var _depictionLoaded = false
	@State private var _storeInfo: TweakStorePayment.PackageInfo?
	@State private var _showLogin = false
	@State private var _viewerIndex: Int?
	@State private var _pullRefresh = HomePullRefreshModel()
	/// Versions drop-down: collapsed to the chosen
	/// version until tapped (Mustafa, 2026-12-31 —
	/// 53 rows must not flood the page).
	@State private var _versionsExpanded = false
	/// Real per-version dates filled lazily from each
	/// file's Last-Modified header (APT indexes state
	/// none); absent = unknown, nothing shown.
	@State private var _versionDates: [String: Date] = [:]

	init(package: StorePackage, versions: [StorePackage] = []) {
		self.versions = versions.isEmpty ? [package] : versions
		__chosen = State(initialValue: package)
		__screenshots = State(initialValue: package.screenshotURLs)
	}

	/// Pick another version: the whole page (chips,
	/// details, screenshots, download) follows it.
	private func _choose(_ version: StorePackage) {
		guard version.versionRowID != package.versionRowID, !_downloading else { return }
		_chosen = version
		_error = nil
		_storeInfo = nil
		_screenshots = version.screenshotURLs
		_depictionLoaded = false
		Task { await _loadDepictionImages() }
		Task { await _loadStoreInfo() }
	}

	var body: some View {
		let report = PreInjectionReport.check(package)
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				WasmPullMarker(model: _pullRefresh, space: "wasmTweakPackageScroll")
				_header
				_infoChips
				_versionsSection
				_screenshotsSection
				if !package.description.isEmpty {
					_section("Description") {
						Text(package.description)
							.font(.body)
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
				if report.isTheme || !report.warnings.isEmpty {
					VStack(alignment: .leading, spacing: 8) {
						if report.isTheme {
							Label("Icon theme — applies through Icon Themes",
								  systemImage: "paintpalette.fill")
								.font(.subheadline).foregroundStyle(.green)
						}
						ForEach(report.warnings, id: \.self) { (warning: String) in
							Label(warning, systemImage: "exclamationmark.triangle")
								.font(.subheadline).foregroundStyle(.orange)
						}
					}
				}
				if package.isCommercial,
					TweakStoreAccount.token(for: package.source) == nil {
					Button {
						_showLogin = true
					} label: {
						Label("Sign in to \(package.source.name) to download your purchase",
							  systemImage: "person.crop.circle")
							.font(.subheadline)
							.multilineTextAlignment(.leading)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				_section("Details") {
					VStack(spacing: 0) {
						_detailRow("Package ID", package.packageID)
						_detailRow("Source", package.source.name)
						_detailRow("Version", package.version)
					if let date = _versionDate(package) {
						_detailRow("Release date",
								   Self._versionDateFormatter.string(from: date))
					}
						_detailRow("Architecture", package.architecture)
						_detailRow("Section", package.section)
						_detailRow("Size", package.sizeText)
						if !package.depends.isEmpty {
							_detailRow("Depends", package.depends.joined(separator: ", "))
						}
						_detailRow("Download host", package.downloadURL.host ?? "")
					}
					// Web depiction only when it exists and
					// no screenshots were found — the page
					// itself is never scraped for images.
					if let depictionURL = package.depictionURL,
						_screenshots.isEmpty, _depictionLoaded {
						Button {
							_openURL(depictionURL)
						} label: {
							HStack {
								Label("View depiction", systemImage: "safari")
									.font(.subheadline)
								Spacer()
								Image(systemName: "chevron.right")
									.font(.caption.bold())
									.foregroundStyle(.secondary)
							}
							.padding(.vertical, 9)
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						Divider()
					}
				}
				Text("Saved tweaks are injected from the signing screen: pick the app, add this tweak, and sign with your certificate. Themes apply from Icon Themes.")
					.font(.caption).foregroundStyle(.secondary)
			}
			.padding()
			.padding(.bottom, 8)
			// Landscape: centred 760pt reading column;
			// portrait is narrower than the cap already.
			.frame(maxWidth: 760, alignment: .leading)
			.frame(maxWidth: .infinity, alignment: .center)
		}
		.navigationTitle(package.name)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					ShareLink(item: package.downloadURL) {
						Label("Share download link", systemImage: "square.and.arrow.up")
					}
					Button {
						UIPasteboard.general.string = package.packageID
						_copied = true
					} label: {
						Label(_copied ? "Package ID copied" : "Copy package ID",
							  systemImage: _copied ? "checkmark" : "doc.on.doc")
					}
				} label: {
					Image(systemName: "ellipsis.circle")
				}
				.accessibilityLabel("Package actions")
			}
		}
		.safeAreaInset(edge: .bottom) { _actionBar }
		// Lazy depiction fetch, only on this page; the
		// task cancels itself when the page goes away.
		.wasmPullRefresh(model: _pullRefresh, space: "wasmTweakPackageScroll") {
			_screenshots = package.screenshotURLs
			_depictionLoaded = false
			await _loadDepictionImages()
		}
		.task { await _loadDepictionImages() }
		.task { await _loadStoreInfo() }
		.task {
			if versions.count > 1 {
				_versionDates = await TweakStoreService
					.versionDates(for: versions)
			}
		}
		.sheet(isPresented: $_showLogin, onDismiss: {
			Task { await _loadStoreInfo() }
		}) {
			_TweakStoreLoginView(source: package.source)
		}
		.fullScreenCover(isPresented: Binding(
			get: { _viewerIndex != nil },
			set: { if !$0 { _viewerIndex = nil } }
		)) {
			_screenshotViewer
		}
	}

	// MARK: Versions

	/// Drop-down menu: collapsed it shows only the
	/// chosen version (version · source · size ·
	/// architecture + GET); tap to expand and pick
	/// another version/architecture, tap a row to
	/// choose it and collapse again. GET downloads
	/// that exact row. The expanded list scrolls
	/// inside a capped height, so 53 versions never
	/// flood the page.
	@ViewBuilder
	private var _versionsSection: some View {
		if versions.count > 1 {
			_section("Versions (\(versions.count))") {
				VStack(spacing: 0) {
					_versionRow(package, isDropDownHeader: true)
					if _versionsExpanded {
						Divider()
						ScrollView(showsIndicators: true) {
							LazyVStack(spacing: 0) {
								ForEach(versions, id: \.versionRowID) { (version: StorePackage) in
									_versionRow(version)
								}
							}
						}
						.frame(maxHeight: min(CGFloat(versions.count) * 57, 342))
						.transition(.opacity.combined(with: .move(edge: .top)))
					}
				}
				.padding(.horizontal, 12)
				.background(Color.primary.opacity(0.06),
							in: RoundedRectangle(cornerRadius: 16, style: .continuous))
				.overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
					.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))
				.animation(.spring(response: 0.35, dampingFraction: 0.86),
						   value: _versionsExpanded)
			}
		}
	}

	private func _versionRow(_ version: StorePackage,
							 isDropDownHeader: Bool = false) -> some View {
		let selected: Bool = version.versionRowID == package.versionRowID
		return HStack(spacing: 12) {
			Image(systemName: selected ? "checkmark.circle.fill" : "circle")
				.foregroundStyle(selected ? Color.blue : Color.secondary)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text("v\(version.version)")
						.font(.subheadline.weight(selected ? .bold : .regular))
						.lineLimit(1)
					if _isPaid(version) { _PaidBadge() }
				}
				Text(_versionMeta(version))
					.font(.caption).foregroundStyle(.secondary)
					.lineLimit(1).minimumScaleFactor(0.75)
			}
			Spacer(minLength: 8)
			if _savedIDs.contains(version.versionRowID) {
				Text("SAVED")
					.font(.caption.bold()).foregroundStyle(.green)
					.lineLimit(1).fixedSize()
			} else {
				Button {
					_choose(version)
					withAnimation { _versionsExpanded = false }
					Task { await _download(version) }
				} label: {
					Text("GET")
						.font(.caption.bold())
						.lineLimit(1).fixedSize()
						.padding(.horizontal, 14).padding(.vertical, 7)
						.background(Color.blue.opacity(0.16), in: Capsule())
						.foregroundStyle(.blue)
				}
				.buttonStyle(.plain)
				.disabled(_downloading)
				.accessibilityLabel("Download version \(version.version)")
			}
			if isDropDownHeader {
				Image(systemName: "chevron.down")
					.font(.caption.bold())
					.foregroundStyle(.secondary)
					.rotationEffect(.degrees(_versionsExpanded ? 180 : 0))
			}
		}
		.padding(.vertical, 9)
		.contentShape(Rectangle())
		.onTapGesture {
			if isDropDownHeader {
				withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
					_versionsExpanded.toggle()
				}
			} else {
				_choose(version)
				withAnimation { _versionsExpanded = false }
			}
		}
		.accessibilityAddTraits(isDropDownHeader ? .isButton : [])
		.accessibilityValue(isDropDownHeader
			? (_versionsExpanded ? "Expanded" : "Collapsed") : "")
		.overlay(alignment: .bottom) {
			if !isDropDownHeader { Divider() }
		}
	}

	private func _versionMeta(_ version: StorePackage) -> String {
		var parts = [version.source.name, version.sizeText,
					 version.architecture]
		if let date = _versionDate(version) {
			parts.append(Self._versionDateFormatter.string(from: date))
		}
		return parts.filter { !$0.isEmpty }
			.joined(separator: " · ")
	}

	private func _versionDate(_ version: StorePackage) -> Date? {
		version.versionDate ?? _versionDates[version.versionRowID]
	}

	private static let _versionDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .medium
		formatter.timeStyle = .none
		return formatter
	}()

	// MARK: Screenshots

	@ViewBuilder
	private var _screenshotsSection: some View {
		if !_screenshots.isEmpty {
			_section("Screenshots") {
				ScrollView(.horizontal, showsIndicators: false) {
					LazyHStack(spacing: 12) {
						ForEach(Array(_screenshots.enumerated()), id: \.element) { index, url in
							Button {
								_viewerIndex = index
							} label: {
								_ScreenshotView(url: url) { failed in
									_screenshots.removeAll { $0 == failed }
								}
								.frame(height: _isLandscape ? 220 : 320)
								.frame(minWidth: 180)
								.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
								.overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
									.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))
							}
							.buttonStyle(.plain)
							.accessibilityLabel("Screenshot \(index + 1) of \(_screenshots.count)")
						}
					}
					.padding(.horizontal, 2)
					.padding(.horizontal, 16).padding(.vertical, 2)
				}
			}
		} else if package.sileoDepictionURL != nil, !_depictionLoaded {
			HStack(spacing: 8) {
				ProgressView().controlSize(.small)
				Text("Loading screenshots…")
					.font(.subheadline).foregroundStyle(.secondary)
			}
		}
	}

	private var _screenshotViewer: some View {
		ZStack(alignment: .topTrailing) {
			Color.black.ignoresSafeArea()
			TabView(selection: Binding(
				get: { _viewerIndex ?? 0 },
				set: { _viewerIndex = $0 }
			)) {
				ForEach(Array(_screenshots.enumerated()), id: \.element) { index, url in
					_ScreenshotView(url: url)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.tag(index)
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .always))
			Button {
				_viewerIndex = nil
			} label: {
				Image(systemName: "xmark")
					.font(.headline)
					.frame(width: 38, height: 38)
					.background(.white.opacity(0.18), in: Circle())
					.foregroundStyle(.white)
			}
			.buttonStyle(.plain)
			.padding()
			.accessibilityLabel("Close screenshots")
		}
	}

	private func _loadStoreInfo() async {
		let target = package
		guard target.isCommercial || target.source.requiresLogin else { return }
		let info = await TweakStorePayment.packageInfo(for: target)
		guard target.versionRowID == package.versionRowID else { return }
		_storeInfo = info
	}

	private func _loadDepictionImages() async {
		let target = package
		guard target.sileoDepictionURL != nil else {
			_depictionLoaded = true
			return
		}
		let images = await TweakStoreService.fetchDepictionImages(target)
		guard !Task.isCancelled,
			target.versionRowID == package.versionRowID else { return }
		var seen = Set(_screenshots.map { $0.absoluteString })
		_screenshots += images.filter { seen.insert($0.absoluteString).inserted }
		_screenshots = Array(_screenshots.prefix(12))
		_depictionLoaded = true
	}

	// MARK: Header

	private var _header: some View {
		HStack(alignment: .center, spacing: 16) {
			_PackageIconView(package: package, size: 88, cornerRadius: 22,
							 glyphFont: .system(size: 40),
							 background: Color.blue.opacity(0.14),
							 foreground: .blue)
			VStack(alignment: .leading, spacing: 4) {
				Text(package.name)
					.font(.title.bold())
					.minimumScaleFactor(0.75)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
				Text(_subtitle)
					.font(.subheadline).foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
				HStack(spacing: 8) {
					Button {
						Task { await _download() }
					} label: {
						if _downloading {
							ProgressView().controlSize(.small)
								.padding(.horizontal, 22).padding(.vertical, 7)
						} else {
							Text(_saved ? "SAVED" : "GET")
								.font(.subheadline.bold())
								.lineLimit(1)
								.fixedSize()
								.padding(.horizontal, 22).padding(.vertical, 7)
						}
					}
					.buttonStyle(.plain)
					.background(Color.blue.opacity(0.16), in: Capsule())
					.foregroundStyle(.blue)
					.disabled(_downloading || _saved)
					if _isPaid(package) { _PaidBadge() }
				}
				.padding(.top, 2)
			}
			Spacer(minLength: 0)
		}
	}

	/// Real paid state for a version: its own APT
	/// commercial tag, or the vendor's real price
	/// for this package (non-zero, not "Free").
	private func _isPaid(_ version: StorePackage) -> Bool {
		if version.isCommercial { return true }
		guard let price = _storeInfo?.price, !price.isEmpty else { return false }
		let digits = price.filter { $0.isNumber || $0 == "." }
		return (Double(digits) ?? 0) > 0
	}

	private var _subtitle: String {
		[package.source.name, package.section]
			.filter { !$0.isEmpty }
			.joined(separator: " · ")
	}

	// MARK: Info chips

	private var _infoChips: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 8) {
				if !package.version.isEmpty { _chip("Version", "v\(package.version)") }
				if !package.sizeText.isEmpty { _chip("Size", package.sizeText) }
				if !package.section.isEmpty { _chip("Section", package.section) }
				if !package.architecture.isEmpty { _chip("Architecture", package.architecture) }
				if package.isCommercial { _chip("Store", "Paid") }
				if let _storeInfo, !_storeInfo.price.isEmpty {
					_chip("Price", _storeInfo.price)
				}
				if _storeInfo?.purchased == true { _chip("Owned", "Purchased") }
			}
			.padding(.horizontal, 2)
			.padding(.vertical, 2)
		}
	}

	private func _chip(_ label: String, _ value: String) -> some View {
		VStack(spacing: 1) {
			Text(value).font(.subheadline.bold()).lineLimit(1)
				.fixedSize(horizontal: true, vertical: false)
			Text(label).font(.caption2).foregroundStyle(.secondary)
				.lineLimit(1)
				.fixedSize(horizontal: true, vertical: false)
		}
		.padding(.horizontal, 14).padding(.vertical, 8)
		.background(Color.primary.opacity(0.06), in: Capsule())
	}

	// MARK: Sections

	private func _section<Content: View>(
		_ title: String, @ViewBuilder content: () -> Content
	) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text(title).font(.title3.bold())
			content()
		}
	}

	/// Label/value row; empty values hide instead of
	/// showing a blank (no invented data).
	@ViewBuilder
	private func _detailRow(_ label: String, _ value: String) -> some View {
		if !value.isEmpty {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				Text(label).font(.subheadline).foregroundStyle(.secondary)
				Spacer(minLength: 12)
				Text(value)
					.font(.subheadline)
					.multilineTextAlignment(.trailing)
					.textSelection(.enabled)
			}
			.padding(.vertical, 9)
			Divider()
		}
	}

	// MARK: Sticky action bar

	private var _actionBar: some View {
		VStack(spacing: 8) {
			if let _error {
				Text(_error)
					.font(.subheadline).foregroundStyle(.red)
					.multilineTextAlignment(.center)
			}
			Button {
				Task { await _download() }
			} label: {
				if _downloading {
					HStack(spacing: 8) {
						ProgressView()
						Text("Downloading…").bold()
					}
					.frame(maxWidth: .infinity)
				} else if _saved {
					Label("Saved", systemImage: "checkmark.circle.fill")
						.bold().frame(maxWidth: .infinity)
				} else {
					Label(package.isTheme ? "Download Theme to Saved" : "Download to Saved Tweaks",
						  systemImage: "arrow.down.circle.fill")
						.bold().frame(maxWidth: .infinity)
				}
			}
			.buttonStyle(.wasmGlass)
			.disabled(_downloading || _saved)
		}
		.padding(.horizontal)
		.padding(.vertical, 10)
	}

	private func _download(_ target: StorePackage? = nil) async {
		let target = target ?? package
		_downloading = true
		_error = nil
		do {
			_ = try await TweakStoreService.downloadAndSave(target)
			_savedIDs.insert(target.versionRowID)
		} catch {
			_error = error.localizedDescription
		}
		_downloading = false
	}
}

// MARK: - Add source

private struct _AddTweakSourceView: View {
	/// Parsed sources + how many lines were invalid.
	var onAdd: ([TweakSource], Int) -> Void
	@Environment(\.dismiss) private var _dismiss
	@State private var _name = ""
	@State private var _urlsText = ""
	@State private var _kind: TweakSourceKind = .sileo
	@State private var _login = false
	@State private var _message: String?

	private var _parsed: (sources: [TweakSource], invalid: Int) {
		_TweakSourceParser.parse(
			_urlsText, defaultKind: _kind, requiresLogin: _login,
			customName: _name.trimmingCharacters(in: .whitespaces))
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					ZStack(alignment: .topLeading) {
						TextEditor(text: $_urlsText)
							.frame(minHeight: 110)
							.keyboardType(.URL).autocorrectionDisabled()
							.textInputAutocapitalization(.never)
						if _urlsText.isEmpty {
							Text("One source URL per line\nhttps://repo.example.com/\nhttps://github.com/owner/repo")
								.foregroundStyle(.secondary)
								.padding(.top, 8).padding(.leading, 5)
								.allowsHitTesting(false)
						}
					}
					Button {
						_pasteFromClipboard()
					} label: {
						Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
					}
					.buttonStyle(.wasmGlass)
					if !_urlsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						Text(_parsed.invalid > 0
							? "\(_parsed.sources.count) valid source\(_parsed.sources.count == 1 ? "" : "s") detected, \(_parsed.invalid) invalid"
							: "\(_parsed.sources.count) valid source\(_parsed.sources.count == 1 ? "" : "s") detected")
							.font(.subheadline).foregroundStyle(.secondary)
					}
					if let _message {
						Text(_message).font(.subheadline).foregroundStyle(.secondary)
					}
				} header: {
					Text("Sources")
				} footer: {
					Text("Add as many as you like at once — one per line, or separated by commas. Cydia and Sileo add-source links work too; the real repo URL is pulled out of them. GitHub links are detected automatically.")
				}
				Section {
					TextField("Name (optional, single source)", text: $_name)
					Picker("Type", selection: $_kind) {
						ForEach(TweakSourceKind.allCases, id: \.self) { (kind: TweakSourceKind) in
							Text(kind.label).tag(kind)
						}
					}
					Toggle("Needs sign-in", isOn: $_login)
				}
			}
			.navigationTitle("Add Sources")
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(_parsed.sources.count > 1 ? "Add \(_parsed.sources.count)" : "Add") {
						onAdd(_parsed.sources, _parsed.invalid)
						_dismiss()
					}
					.disabled(_parsed.sources.isEmpty)
				}
			}
		}
		.adaptiveSheetSizing(phone: [.medium, .large])
	}

	/// Pull every source link out of the clipboard —
	/// people paste whole lists with names and text
	/// around the links, so extract, don't just dump.
	/// Reading the pasteboard may show iOS's own paste
	/// prompt; that is system-handled.
	private func _pasteFromClipboard() {
		let pasteboard = UIPasteboard.general
		var candidates = _TweakSourceParser.extractLinks(from: pasteboard.string ?? "")
		for url in pasteboard.urls ?? [] {
			candidates.append(url.absoluteString)
		}
		// Dedupe what the clipboard gave us, then drop
		// anything already sitting in the field.
		var seen = Set(_TweakSourceParser.parse(
			_urlsText, defaultKind: _kind, requiresLogin: _login, customName: ""
		).sources.map { _TweakSourceParser.dedupeKey(for: $0.url) })
		var fresh: [String] = []
		for candidate in candidates {
			guard let url = _TweakSourceParser.cleanedURL(from: candidate) else { continue }
			if seen.insert(_TweakSourceParser.dedupeKey(for: url)).inserted {
				fresh.append(url.absoluteString)
			}
		}
		guard !fresh.isEmpty else {
			_message = candidates.isEmpty
				? "No source links found in the clipboard."
				: "Those clipboard links are already in the list above."
			return
		}
		if !_urlsText.isEmpty, !_urlsText.hasSuffix("\n") {
			_urlsText += "\n"
		}
		_urlsText += fresh.joined(separator: "\n")
		_message = "Found \(fresh.count) source link\(fresh.count == 1 ? "" : "s") in the clipboard."
	}
}

/// Multi-source parsing for the Add Sources sheet:
/// lines/commas/spaces, cydia:// and sileo:// add-source
/// deep links unwrapped to the real repo, GitHub links
/// auto-detected, names derived from the host.
private enum _TweakSourceParser {
	static func parse(
		_ text: String, defaultKind: TweakSourceKind,
		requiresLogin: Bool, customName: String
	) -> (sources: [TweakSource], invalid: Int) {
		let tokens = text
			.components(separatedBy: CharacterSet.whitespacesAndNewlines
				.union(CharacterSet(charactersIn: ",;")))
			.filter { !$0.isEmpty }
		var sources: [TweakSource] = []
		var seen = Set<String>()
		var invalid = 0
		for token in tokens {
			guard let url = cleanedURL(from: token) else {
				invalid += 1
				continue
			}
			// Duplicates inside the batch collapse here;
			// the store dedupes against existing sources.
			guard seen.insert(dedupeKey(for: url)).inserted else { continue }
			sources.append(TweakSource(
				name: autoName(for: url), url: url,
				kind: detectedKind(for: url, defaultKind: defaultKind),
				requiresLogin: requiresLogin))
		}
		if sources.count == 1, !customName.isEmpty {
			sources[0].name = customName
		}
		return (sources, invalid)
	}

	/// Every link-shaped substring in free text, in order.
	static func extractLinks(from text: String) -> [String] {
		let schemes = ["https://", "http://", "cydia://", "sileo://", "zebra://"]
		let lower = text.lowercased()
		var found: [(offset: Int, link: String)] = []
		for scheme in schemes {
			var searchFrom = lower.startIndex
			while let range = lower.range(of: scheme, range: searchFrom..<lower.endIndex) {
				var end = range.lowerBound
				while end < text.endIndex,
					!text[end].isWhitespace,
					!text[end].isNewline,
					!",;<>\"'".contains(text[end]) {
					end = text.index(after: end)
				}
				let link = String(text[range.lowerBound..<end])
					.trimmingCharacters(in: CharacterSet(charactersIn: ".!?)]}"))
				if !link.isEmpty {
					found.append((lower.distance(from: lower.startIndex, to: range.lowerBound), link))
				}
				searchFrom = range.upperBound
			}
		}
		return found.sorted { $0.offset < $1.offset }.map { $0.link }
	}

	/// One token -> a real repo URL, or nil when it is
	/// not a usable source link.
	static func cleanedURL(from token: String) -> URL? {
		var raw = token.trimmingCharacters(
			in: CharacterSet(charactersIn: "<>\"'()[]{}"))
		raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
		guard !raw.isEmpty else { return nil }
		let lower = raw.lowercased()

		// Add-source deep links carry the real repo inside:
		// cydia://url/...#?source=<repo>, sileo://source/<repo>,
		// zebra://sources/add/<repo>.
		if lower.hasPrefix("cydia://") || lower.hasPrefix("sileo://")
			|| lower.hasPrefix("zebra://") {
			if let marker = raw.range(of: "source=", options: .caseInsensitive) {
				let inner = String(raw[marker.upperBound...])
					.removingPercentEncoding ?? String(raw[marker.upperBound...])
				return cleanedURL(from: inner)
			}
			for prefix in ["sileo://source/", "zebra://sources/add/"] where lower.hasPrefix(prefix) {
				return cleanedURL(from: String(raw.dropFirst(prefix.count)))
			}
			// A bare deep link with no repo inside it.
			return nil
		}

		// Bare domains people paste without a scheme.
		if !lower.hasPrefix("http://"), !lower.hasPrefix("https://") {
			guard raw.contains(".") else { return nil }
			raw = "https://" + raw
		}
		guard let url = URL(string: raw),
			let scheme = url.scheme?.lowercased(),
			scheme == "http" || scheme == "https",
			let host = url.host?.lowercased(),
			host.contains(".") || host == "localhost"
		else { return nil }

		// Normalize: lowercase scheme/host, GitHub keeps
		// owner/repo only (extra path like /releases or a
		// .git suffix is not part of the source), APT
		// repos get a trailing slash like the defaults.
		var components = URLComponents()
		components.scheme = scheme
		components.host = host
		if let port = url.port,
			!(scheme == "https" && port == 443),
			!(scheme == "http" && port == 80) {
			components.port = port
		}
		if isGitHub(host: host) {
			let parts = url.pathComponents.filter { $0 != "/" }
			guard parts.count >= 2 else { return nil }
			var repo = parts[1]
			if repo.lowercased().hasSuffix(".git") { repo = String(repo.dropLast(4)) }
			components.path = "/\(parts[0])/\(repo)"
		} else {
			var path = url.path
			if path.isEmpty { path = "/" }
			if !path.hasSuffix("/") { path += "/" }
			components.path = path
			components.query = url.query
		}
		return components.url
	}

	/// scheme + host + path, trailing slash ignored, so
	/// https://repo.x.com and https://repo.x.com/ are
	/// the same source. http/https stay distinct.
	static func dedupeKey(for url: URL) -> String {
		let scheme = url.scheme?.lowercased() ?? ""
		let host = url.host?.lowercased() ?? ""
		var path = url.path.lowercased()
		while path.hasSuffix("/") { path = String(path.dropLast()) }
		let port = url.port.map { ":\($0)" } ?? ""
		return "\(scheme)://\(host)\(port)\(path)"
	}

	private static func isGitHub(host: String) -> Bool {
		host == "github.com" || host == "www.github.com"
	}

	private static func detectedKind(
		for url: URL, defaultKind: TweakSourceKind
	) -> TweakSourceKind {
		let host = url.host?.lowercased() ?? ""
		if isGitHub(host: host) { return .github }
		// The GitHub fetcher cannot read an APT repo, so
		// a GitHub picker choice on a non-GitHub link
		// falls back to Sileo instead of failing later.
		return defaultKind == .github ? .sileo : defaultKind
	}

	private static func autoName(for url: URL) -> String {
		let host = url.host?.lowercased() ?? ""
		if isGitHub(host: host) {
			let parts = url.pathComponents.filter { $0 != "/" }
			if parts.count >= 2 {
				return parts[1]
					.replacingOccurrences(of: "-", with: " ")
					.replacingOccurrences(of: "_", with: " ")
					.capitalized
			}
		}
		var labels = host.split(separator: ".").map(String.init)
		while labels.count > 2,
			["www", "repo", "apt", "cydia", "sileo"].contains(labels[0]) {
			labels.removeFirst()
		}
		let base = labels.first ?? host
		return base.isEmpty ? "Source" : base.capitalized
	}
}

// MARK: - Store sign-in

/// Real in-app sign-in (Mustafa, 2026-12-30): discovers
/// the repo's payment vendor, opens the vendor's own
/// login page in a secure auth sheet (password goes to
/// Chariz/Havoc, never to WasmSign), captures the
/// `sileo://authentication_success` callback, keeps the
/// token + payment secret in the Keychain, verifies the
/// session with /user_info, and signs out through the
/// vendor. Sources without a payment endpoint say so
/// plainly instead of faking a login.
private struct _TweakStoreLoginView: View {
	let source: TweakSource
	@Environment(\.dismiss) private var _dismiss
	@State private var _checking = true
	@State private var _endpoint: URL?
	@State private var _banner = ""
	@State private var _bannerButton = ""
	@State private var _busy = false
	@State private var _error: String?
	@State private var _summary: TweakStoreAccount.UserSummary?
	@State private var _manualToken = ""
	@State private var _showManual = false
	/// ASWebAuthenticationSession must stay alive for the
	/// whole sheet presentation.
	@State private var _authSession: ASWebAuthenticationSession?

	private var _signedIn: Bool {
		TweakStoreAccount.token(for: source) != nil
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					HStack(spacing: 8) {
						Text(source.name).font(.headline)
						NewTag(setting: "tweakStore.storeSignIn")
						Spacer()
						if _signedIn {
							Label("Signed in", systemImage: "checkmark.circle.fill")
								.font(.subheadline).foregroundStyle(.green)
						}
					}
					if _checking {
						HStack(spacing: 8) {
							ProgressView().controlSize(.small)
							Text("Checking \(source.name) sign-in…")
								.font(.subheadline).foregroundStyle(.secondary)
						}
					} else if _endpoint == nil {
						Text("\(source.name) does not publish a store sign-in endpoint, so there is no account to sign in to here. Its packages download directly.")
							.font(.subheadline).foregroundStyle(.secondary)
					} else if _signedIn {
						if let _summary {
							if !_summary.name.isEmpty {
								LabeledContent("Account", value: _summary.name)
							}
							if !_summary.email.isEmpty {
								LabeledContent("Email", value: _summary.email)
							}
							LabeledContent("Purchases",
										   value: "\(_summary.purchased.count)")
						} else {
							Text("Signed in. Your purchased tweaks download with the store's signed link.")
								.font(.subheadline).foregroundStyle(.secondary)
						}
						Button("Refresh account") {
							Task { await _refreshUser() }
						}
						.disabled(_busy)
						Button("Sign out", role: .destructive) {
							Task { await _signOut() }
						}
						.disabled(_busy)
					} else {
						Text(_banner.isEmpty
							? "Sign in with your own \(source.name) account on the store's own page, inside WasmSign. Your password goes to \(source.name), never to WasmSign; the sign-in token is kept in the Keychain and only sent to \(source.name). Paid tweaks still need your purchase — nothing is bypassed."
							: _banner)
							.font(.subheadline).foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
						Button {
							_signIn()
						} label: {
							if _busy {
								HStack(spacing: 8) {
									ProgressView().controlSize(.small)
									Text("Signing in…")
								}
							} else {
								Label(_bannerButton.isEmpty
										? "Sign in to \(source.name)"
										: _bannerButton,
									  systemImage: "person.crop.circle")
							}
						}
						.disabled(_busy)
					}
					if let _error {
						Label(_error, systemImage: "exclamationmark.triangle")
							.font(.subheadline).foregroundStyle(.red)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				// Manual token stays only as an advanced
				// fallback for custom sources whose vendor
				// hands out tokens some other way.
				Section {
					DisclosureGroup("Advanced: paste a store token",
									isExpanded: $_showManual) {
						SecureField("Token", text: $_manualToken)
							.autocorrectionDisabled()
							.textInputAutocapitalization(.never)
						Button("Save token") {
							let token = _manualToken
								.trimmingCharacters(in: .whitespaces)
							guard !token.isEmpty else { return }
							if let _endpoint {
								TweakStoreAccount.saveCredentials(
									token: token, paymentSecret: nil,
									endpoint: _endpoint, for: source)
							} else {
								TweakStoreAccount.save(token: token, for: source)
							}
							_manualToken = ""
							Task { await _refreshUser() }
						}
						.disabled(_busy)
					}
				}
			}
			.navigationTitle(source.name)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Close") { _dismiss() }
				}
			}
			.task { await _check() }
		}
		.adaptiveSheetSizing(phone: [.medium, .large])
	}

	private func _check() async {
		_summary = TweakStoreAccount.userSummary(for: source)
		_endpoint = await TweakStorePayment.endpoint(for: source)
		if let info = await TweakStorePayment.vendorInfo(for: source) {
			_banner = info.bannerMessage
			_bannerButton = info.bannerButton
		}
		_checking = false
		if _signedIn, _endpoint != nil {
			await _refreshUser()
		}
	}

	private func _signIn() {
		guard let _endpoint,
			let url = TweakStorePayment.authenticateURL(endpoint: _endpoint)
		else {
			_error = "\(source.name) sign-in is not available for this source."
			return
		}
		_busy = true
		_error = nil
		// The vendor redirects to
		// sileo://authentication_success?token=…&
		// payment_secret=… — the auth session intercepts
		// that scheme and hands the URL back here.
		let session = ASWebAuthenticationSession(
			url: url, callbackURLScheme: "sileo"
		) { callback, error in
			Task { @MainActor in
				_authSession = nil
				if let error {
					_busy = false
					if (error as? ASWebAuthenticationSessionError)?.code
						!= .canceledLogin {
						_error = "Sign-in did not finish: \(error.localizedDescription)"
					}
					return
				}
				guard let callback,
					let components = URLComponents(
						url: callback, resolvingAgainstBaseURL: false),
					components.host == "authentication_success",
					let token = components.queryItems?
						.first(where: { $0.name == "token" })?.value,
					!token.isEmpty
				else {
					_busy = false
					_error = "\(source.name) did not return a sign-in token. Try again."
					return
				}
				let secret = components.queryItems?
					.first(where: { $0.name == "payment_secret" })?.value
				TweakStoreAccount.saveCredentials(
					token: token, paymentSecret: secret,
					endpoint: _endpoint, for: source)
				await _refreshUser()
				_busy = false
			}
		}
		session.presentationContextProvider = _AuthContext.shared
		// Ephemeral: no shared cookies/session are
		// kept, so after sign-out any account can
		// sign in fresh (Mustafa, 2026-12-31).
		session.prefersEphemeralWebBrowserSession = true
		_authSession = session
		if !session.start() {
			_authSession = nil
			_busy = false
			_error = "Could not open the \(source.name) sign-in page."
		}
	}

	private func _refreshUser() async {
		guard _signedIn else { return }
		_busy = true
		do {
			_summary = try await TweakStorePayment.refreshUser(for: source)
			_error = nil
		} catch {
			_error = error.localizedDescription
			if !_signedIn { _summary = nil }
		}
		_busy = false
	}

	private func _signOut() async {
		_busy = true
		await TweakStorePayment.signOut(for: source)
		// Nothing of the account stays in memory either.
		_summary = nil
		_manualToken = ""
		_showManual = false
		_error = nil
		_busy = false
	}
}

private final class _AuthContext: NSObject, ASWebAuthenticationPresentationContextProviding {
	static let shared = _AuthContext()
	func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
		UIApplication.shared.connectedScenes
			.compactMap { ($0 as? UIWindowScene)?.keyWindow }
			.first ?? ASPresentationAnchor()
	}
}
