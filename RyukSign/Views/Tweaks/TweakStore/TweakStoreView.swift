import SwiftUI
import AuthenticationServices
import UIKit

// Tweak Store (v6.6): Tweaks tab storefront. Downloads land in the
// existing tweaks library (Saved); injection happens in the signing flow.

struct TweakStoreView: View {
	@AppStorage("WasmSign.tweakStoreSources") private var _sourcesData = Data()
	@State private var _sources: [TweakSource] = TweakSource.defaults
	@State private var _source: TweakSource = TweakSource.defaults[0]
	@State private var _packages: [StorePackage] = []
	@State private var _query = ""
	@State private var _loading = false
	@State private var _error: String?
	@State private var _selected: StorePackage?
	@State private var _showAddSource = false
	@State private var _loginSource: TweakSource?
	@State private var _toast: String?

	private var _filtered: [StorePackage] {
		let q = _query.trimmingCharacters(in: .whitespaces)
		let base = q.isEmpty ? _packages : _packages.filter {
			$0.name.localizedCaseInsensitiveContains(q)
				|| $0.packageID.localizedCaseInsensitiveContains(q)
				|| $0.section.localizedCaseInsensitiveContains(q)
		}
		return Array(base.prefix(300))
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				HStack(alignment: .firstTextBaseline) {
					Text("Tweak Store").font(.largeTitle.bold())
					Text("NEW")
						.font(.caption2.bold())
						.padding(.horizontal, 6).padding(.vertical, 2)
						.background(Color.teal, in: Capsule())
						.foregroundStyle(.white)
					Spacer()
					Button {
						_showAddSource = true
					} label: {
						Image(systemName: "plus.circle.fill").font(.title3)
					}
					.accessibilityLabel("Add source")
				}

				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 8) {
						ForEach(_sources) { source in
							Button {
								_source = source
								Task { await _load() }
							} label: {
								HStack(spacing: 4) {
									Text(source.name).font(.subheadline.bold())
									if source.requiresLogin {
										Image(systemName: TweakStoreAccount.token(for: source) == nil
											? "person.crop.circle.badge.questionmark"
											: "person.crop.circle.badge.checkmark")
											.font(.caption)
									}
								}
								.padding(.horizontal, 12).padding(.vertical, 7)
							}
							.buttonStyle(.plain)
							.background(
								_source.id == source.id ? Color.teal.opacity(0.85) : Color.primary.opacity(0.08),
								in: Capsule())
							.foregroundStyle(_source.id == source.id ? .white : .primary)
							.contextMenu {
								if source.requiresLogin {
									Button("Sign in to \(source.name)") { _loginSource = source }
								}
								Button("Remove source", role: .destructive) { _remove(source) }
							}
						}
					}
				}

				if _source.requiresLogin {
					Button {
						_loginSource = _source
					} label: {
						Label(
							TweakStoreAccount.token(for: _source) == nil
								? "Sign in to \(_source.name) for your purchased tweaks"
								: "Signed in to \(_source.name) — tap to update",
							systemImage: "person.crop.circle")
							.font(.subheadline)
					}
				}

				if _loading {
					HStack { Spacer(); ProgressView("Loading \(_source.name)…"); Spacer() }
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
					LazyVStack(spacing: 10) {
						ForEach(_filtered) { package in
							_packageRow(package)
						}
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
			_AddTweakSourceView { source in
				_sources.append(source)
				_persistSources()
				_source = source
				Task { await _load() }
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

	private func _packageRow(_ package: StorePackage) -> some View {
		Button { _selected = package } label: {
			HStack(spacing: 12) {
				Image(systemName: package.isTheme ? "paintpalette.fill" : "wrench.and.screwdriver.fill")
					.font(.title3)
					.frame(width: 44, height: 44)
					.background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
					.foregroundStyle(.teal)
				VStack(alignment: .leading, spacing: 2) {
					Text(package.name).font(.headline).lineLimit(2)
						.multilineTextAlignment(.leading)
					Text("v\(package.version) · \(package.architecture)\(package.sizeText.isEmpty ? "" : " · \(package.sizeText)")")
						.font(.caption).foregroundStyle(.secondary).lineLimit(1)
					if !package.section.isEmpty {
						Text(package.section).font(.caption2).foregroundStyle(.secondary)
					}
				}
				Spacer()
				Text(package.archOK ? "GET" : "ARM")
					.font(.caption.bold())
					.padding(.horizontal, 14).padding(.vertical, 7)
					.background(package.archOK ? Color.teal : Color.orange.opacity(0.8), in: Capsule())
					.foregroundStyle(.white)
			}
			.padding(12)
			.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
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
		do {
			_packages = try await TweakStoreService.fetchPackages(source: _source)
				.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
		} catch {
			_packages = []
			_error = "Could not load \(_source.name). Check the source URL and your connection, then try again."
		}
		_loading = false
	}

	private func _restoreSources() {
		guard !_sourcesData.isEmpty,
			let decoded = try? JSONDecoder().decode([TweakSource].self, from: _sourcesData),
			!decoded.isEmpty else { return }
		_sources = decoded
		if !_sources.contains(where: { $0.id == _source.id }) { _source = _sources[0] }
	}

	private func _persistSources() {
		_sourcesData = (try? JSONEncoder().encode(_sources)) ?? Data()
	}

	private func _remove(_ source: TweakSource) {
		_sources.removeAll { $0.id == source.id }
		if _sources.isEmpty { _sources = TweakSource.defaults }
		if _source.id == source.id {
			_source = _sources[0]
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
	var onAdd: (TweakSource) -> Void
	@Environment(\.dismiss) private var _dismiss
	@State private var _name = ""
	@State private var _url = ""
	@State private var _kind: TweakSourceKind = .sileo
	@State private var _login = false

	var body: some View {
		NavigationStack {
			Form {
				TextField("Name", text: $_name)
				TextField("https://repo.example.com/ or https://github.com/owner/repo", text: $_url)
					.keyboardType(.URL).autocorrectionDisabled()
					.textInputAutocapitalization(.never)
				Picker("Type", selection: $_kind) {
					ForEach(TweakSourceKind.allCases, id: \.self) { kind in
						Text(kind.label).tag(kind)
					}
				}
				Toggle("Needs sign-in", isOn: $_login)
			}
			.navigationTitle("Add Source")
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { _dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Add") {
						guard let url = URL(string: _url.trimmingCharacters(in: .whitespaces)) else { return }
						onAdd(TweakSource(
							name: _name.isEmpty ? (url.host ?? "Source") : _name,
							url: url, kind: _kind, requiresLogin: _login))
						_dismiss()
					}
					.disabled(URL(string: _url.trimmingCharacters(in: .whitespaces)) == nil)
				}
			}
		}
		.presentationDetents([.medium])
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
