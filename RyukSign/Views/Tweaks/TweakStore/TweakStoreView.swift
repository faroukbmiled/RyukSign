import SwiftUI
import AuthenticationServices
import UIKit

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
	@State private var _packages: [StorePackage] = []
	@State private var _query = ""
	@State private var _loading = false
	@State private var _error: String?
	@State private var _selected: StorePackage?
	@State private var _showAddSource = false
	@State private var _loginSource: TweakSource?
	@State private var _toast: String?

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
			base = base.filter {
				$0.name.localizedCaseInsensitiveContains(q)
					|| $0.packageID.localizedCaseInsensitiveContains(q)
					|| $0.section.localizedCaseInsensitiveContains(q)
			}
		}
		// Hard cap on rendered rows: All Sources merges
		// thousands of packages, and rendering/searching
		// past the first screenful is pure lag.
		return Array(base.prefix(120))
	}

	var body: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 16) {
				// Approved mockup header: date eyebrow over a
				// big title, add-source trailing.
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: Date.now.formatted(
						.dateTime.weekday(.wide).day().month(.wide)))
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.secondary)
					HStack(alignment: .firstTextBaseline, spacing: 8) {
						Text("Tweak Store").font(.largeTitle.bold())
						Text("NEW")
							.font(.caption2.bold())
							.padding(.horizontal, 6).padding(.vertical, 2)
							.background(Color.blue, in: Capsule())
							.foregroundStyle(.white)
						Spacer()
						NewTag(setting: "tweakStore.multiSource")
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
				}

				// Sources: All Sources first and selected by
				// default, then each source on its own.
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 8) {
						_sourceChip(name: "All Sources", selected: _source == nil) {
							_source = nil
							Task { await _load() }
						}
						ForEach(_sources) { source in
							_sourceChip(
								name: source.name,
								selected: _source?.id == source.id,
								login: source.requiresLogin
									? (TweakStoreAccount.token(for: source) == nil
										? "person.crop.circle.badge.questionmark"
										: "person.crop.circle.badge.checkmark")
									: nil
							) {
								_source = source
								Task { await _load() }
							}
							.contextMenu {
								if source.requiresLogin {
									Button("Sign in to \(source.name)") { _loginSource = source }
								}
								Button("Remove source", role: .destructive) { _remove(source) }
							}
						}
					}
				}

				// Category chips from the mockup.
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 8) {
						ForEach(Self._categories, id: \.self) { category in
							Button {
								_category = category
							} label: {
								Text(category).font(.subheadline.bold())
									.padding(.horizontal, 14).padding(.vertical, 8)
							}
							.buttonStyle(.plain)
							.background(
								_category == category ? Color.blue : Color.primary.opacity(0.08),
								in: Capsule())
							.foregroundStyle(_category == category ? .white : .primary)
						}
					}
				}

				if let source = _source, source.requiresLogin {
					Button {
						_loginSource = source
					} label: {
						Label(
							TweakStoreAccount.token(for: source) == nil
								? "Sign in to \(source.name) for your purchased tweaks"
								: "Signed in to \(source.name) — tap to update",
							systemImage: "person.crop.circle")
							.font(.subheadline)
					}
				}

				if _loading {
					HStack { Spacer(); ProgressView("Loading \(_source?.name ?? "All Sources")…"); Spacer() }
						.padding(.vertical, 40)
				} else if let _error {
					VStack(spacing: 10) {
						Image(systemName: "exclamationmark.triangle").font(.largeTitle)
						Text(_error).multilineTextAlignment(.center).foregroundStyle(.secondary)
						Button("Try Again") { Task { await _load() } }
							.buttonStyle(.borderedProminent)
					}
					.frame(maxWidth: .infinity).padding(.vertical, 40)
				} else if _filtered.isEmpty {
					Text("No packages. Pull a different source or clear the search.")
						.foregroundStyle(.secondary).padding(.vertical, 30)
				} else {
					if _query.isEmpty, let featured = _filtered.first {
						_featuredCard(featured)
					}
					HStack(alignment: .firstTextBaseline) {
						Text("Essential Tweaks").font(.title3.bold())
						Spacer()
						Text("\(_packages.count) packages")
							.font(.caption).foregroundStyle(.secondary)
					}
					ForEach(_filtered) { package in
						_packageRow(package)
					}
				}
			}
			.padding()
		}
		.searchable(text: $_query, prompt: "Search tweaks & themes")
		.refreshable { await _load() }
		.task {
			_restoreSources()
			if _packages.isEmpty { await _load() }
		}
		.sheet(item: $_selected) { package in
			_detail(package)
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


	private func _sourceChip(name: String, selected: Bool, login: String? = nil,
							 action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 4) {
				Text(name).font(.subheadline.bold())
				if let login {
					Image(systemName: login).font(.caption)
				}
			}
			.padding(.horizontal, 12).padding(.vertical, 7)
		}
		.buttonStyle(.plain)
		.background(selected ? Color.blue : Color.primary.opacity(0.08), in: Capsule())
		.foregroundStyle(selected ? .white : .primary)
	}

	/// Mockup's featured card: one static gradient (a
	/// single fill, no live blur), real package data only.
	private func _featuredCard(_ package: StorePackage) -> some View {
		Button { _selected = package } label: {
			VStack(alignment: .leading, spacing: 10) {
				Label("TWEAK OF THE DAY", systemImage: "sparkles")
					.font(.caption.bold()).kerning(0.8)
					.foregroundStyle(.white.opacity(0.85))
				HStack(spacing: 12) {
					Image(systemName: package.isTheme ? "paintpalette.fill" : "wrench.and.screwdriver.fill")
						.font(.title2)
						.frame(width: 56, height: 56)
						.background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
						.foregroundStyle(.white)
					VStack(alignment: .leading, spacing: 2) {
						Text(package.name).font(.title2.bold()).lineLimit(2)
							.multilineTextAlignment(.leading)
						Text("\(package.section.isEmpty ? package.source.name : package.section) · v\(package.version)")
							.font(.subheadline).foregroundStyle(.white.opacity(0.85))
					}
					Spacer()
				}
				if !package.description.isEmpty {
					Text(package.description)
						.font(.subheadline).foregroundStyle(.white.opacity(0.9))
						.lineLimit(2).multilineTextAlignment(.leading)
				}
				HStack {
					Text(package.source.name)
						.font(.caption.bold())
						.padding(.horizontal, 10).padding(.vertical, 5)
						.background(.white.opacity(0.18), in: Capsule())
					Spacer()
					Text(package.archOK ? "GET" : "ARM")
						.font(.subheadline.bold())
						.padding(.horizontal, 22).padding(.vertical, 8)
						.background(Color.blue, in: Capsule())
						.foregroundStyle(.white)
				}
			}
			.foregroundStyle(.white)
			.padding(18)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(
				LinearGradient(colors: [.indigo, .purple, .blue],
							   startPoint: .topLeading, endPoint: .bottomTrailing),
				in: RoundedRectangle(cornerRadius: 26, style: .continuous))
		}
		.buttonStyle(.plain)
	}

	private func _packageRow(_ package: StorePackage) -> some View {
		Button { _selected = package } label: {
			HStack(spacing: 12) {
				Image(systemName: package.isTheme ? "paintpalette.fill" : "wrench.and.screwdriver.fill")
					.font(.title3)
					.frame(width: 44, height: 44)
					.background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
					.foregroundStyle(.blue)
				VStack(alignment: .leading, spacing: 2) {
					Text(package.name).font(.headline).lineLimit(2)
						.multilineTextAlignment(.leading)
					Text("\(package.source.name) · v\(package.version)\(package.sizeText.isEmpty ? "" : " · \(package.sizeText)")")
						.font(.caption).foregroundStyle(.secondary).lineLimit(1)
					if !package.section.isEmpty {
						Text(package.section).font(.caption2).foregroundStyle(.secondary)
					}
				}
				Spacer()
				Text(package.archOK ? "GET" : "ARM")
					.font(.caption.bold())
					.padding(.horizontal, 14).padding(.vertical, 7)
					.background(package.archOK ? Color.blue.opacity(0.16) : Color.orange.opacity(0.8), in: Capsule())
					.foregroundStyle(package.archOK ? .blue : .white)
			}
			.padding(12)
			// Flat fill + hairline, never material: a blur
			// pass per row is what made this page hitch.
			.background(Color.primary.opacity(0.06),
						in: RoundedRectangle(cornerRadius: 20, style: .continuous))
			.overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))
		}
		.buttonStyle(.plain)
	}

	private func _detail(_ package: StorePackage) -> some View {
		_TweakPackageDetailView(package: package) { message in
			_toast = message
		}
	}

	private func _load() async {
		_loading = true
		_error = nil
		if let source = _source {
			do {
				_packages = try await TweakStoreService.fetchPackages(source: source)
					.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
			} catch {
				_packages = []
				_error = "Could not load \(source.name). Check the source URL and your connection, then try again."
			}
		} else {
			// All Sources: fetch every source concurrently,
			// merge, dedupe by package, cap each source so
			// one giant repo (BigBoss) cannot swamp the
			// list or the render. A dead source never
			// blocks the rest.
			let sources = _sources
			let merged = await withTaskGroup(of: [StorePackage].self) { group in
				for source in sources {
					group.addTask {
						let packages = (try? await TweakStoreService.fetchPackages(source: source)) ?? []
						return Array(packages
							.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
							.prefix(300))
					}
				}
				var all: [StorePackage] = []
				for await packages in group { all += packages }
				return all
			}
			var seen = Set<String>()
			_packages = merged
				.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
				.filter { seen.insert($0.packageID.lowercased()).inserted }
			if _packages.isEmpty {
				_error = "Could not load any source. Check your connection, then try again."
			}
		}
		_loading = false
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

// MARK: - Package detail + pre-injection report

private struct _TweakPackageDetailView: View {
	let package: StorePackage
	var onDone: (String) -> Void
	@Environment(\.dismiss) private var _dismiss
	@State private var _downloading = false
	@State private var _error: String?

	var body: some View {
		let report = PreInjectionReport.check(package)
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				Text(package.name).font(.title.bold())
				Text("v\(package.version) · \(package.architecture) · \(package.source.name)")
					.foregroundStyle(.secondary)
				if !package.description.isEmpty {
					Text(package.description)
				}
				Divider()
				Text("Pre-injection check").font(.headline)
				Label(
					report.archOK ? "Architecture OK for this iPhone" : "Architecture not supported",
					systemImage: report.archOK ? "checkmark.circle.fill" : "xmark.circle.fill")
					.foregroundStyle(report.archOK ? .green : .red)
				ForEach(report.warnings, id: \.self) { warning in
					Label(warning, systemImage: "exclamationmark.triangle")
						.font(.subheadline).foregroundStyle(.orange)
				}
				if let _error {
					Text(_error).font(.subheadline).foregroundStyle(.red)
				}
				Button {
					Task { await _download() }
				} label: {
					if _downloading {
						ProgressView().frame(maxWidth: .infinity)
					} else {
						Text(package.isTheme ? "Download Theme to Saved" : "Download to Saved Tweaks")
							.bold().frame(maxWidth: .infinity)
					}
				}
				.buttonStyle(.borderedProminent)
				.disabled(_downloading || !report.canInject)
				Text("Saved tweaks are injected from the signing screen: pick the app, add this tweak, and sign with your certificate. Themes apply from Icon Themes.")
					.font(.caption).foregroundStyle(.secondary)
			}
			.padding()
		}
		.presentationDetents([.medium, .large])
	}

	private func _download() async {
		_downloading = true
		_error = nil
		do {
			_ = try await TweakStoreService.downloadAndSave(package)
			onDone("\(package.name) saved. Find it in Saved, then inject it while signing an app.")
			_dismiss()
		} catch {
			_error = "Download failed. If this is a paid package, sign in to \(package.source.name) first and make sure you own it."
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
						ForEach(TweakSourceKind.allCases, id: \.self) { kind in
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
		.presentationDetents([.medium, .large])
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

private struct _TweakStoreLoginView: View {
	let source: TweakSource
	@Environment(\.dismiss) private var _dismiss
	@State private var _token = ""

	var body: some View {
		NavigationStack {
			Form {
				Section {
					Text("Sign in with your own \(source.name) account in the browser, then paste the store token/API key here. It is kept in the Keychain and only sent to \(source.name). Paid tweaks still need your purchase — WasmSign never bypasses store payment.")
						.font(.subheadline).foregroundStyle(.secondary)
					Button("Open \(source.name) sign-in") { _openLogin() }
				}
				Section("Store token") {
					SecureField("Token / API key", text: $_token)
						.autocorrectionDisabled().textInputAutocapitalization(.never)
					Button("Save token") {
						TweakStoreAccount.save(token: _token.trimmingCharacters(in: .whitespaces), for: source)
						_dismiss()
					}
					if TweakStoreAccount.token(for: source) != nil {
						Button("Sign out", role: .destructive) {
							TweakStoreAccount.save(token: "", for: source)
							_dismiss()
						}
					}
				}
			}
			.navigationTitle(source.name)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Close") { _dismiss() }
				}
			}
		}
		.presentationDetents([.medium, .large])
	}

	private func _openLogin() {
		let loginURL: URL
		switch source.name {
		case "Havoc": loginURL = URL(string: "https://havoc.app/login")!
		case "Chariz": loginURL = URL(string: "https://chariz.com/login")!
		default: loginURL = source.url
		}
		let session = ASWebAuthenticationSession(url: loginURL, callbackURLScheme: nil) { _, _ in }
		session.presentationContextProvider = _AuthContext.shared
		session.start()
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
