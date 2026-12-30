//
//  SigningTweaksView.swift
//  RyukSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningTweaksView: View {
	@State private var _isLibraryPickerPresenting = false

	var app: AppInfoPresentable
	@Binding var options: Options

	private var _specs: Binding<[TweakInjectionSpec]> {
		Binding(
			get: { options.tweakInjections ?? [] },
			set: { options.tweakInjections = $0 }
		)
	}

	// MARK: Body
	var body: some View {
		NBList(.localized("Tweaks")) {
			NBSection(
				.localized("Tweaks"),
				secondary: _specs.wrappedValue.isEmpty ? nil : "\(_specs.wrappedValue.count)"
			) {
				ForEach(_specs) { $spec in
					_row(spec: $spec)
				}
				.onMove { options.tweakInjections?.move(fromOffsets: $0, toOffset: $1) }

				Button {
					_isLibraryPickerPresenting = true
				} label: {
					Label(.localized("Add From Library"), systemImage: "books.vertical")
				}

				Button(action: _addFiles) {
					Label(.localized("Add From Files"), systemImage: "folder")
				}
			} footer: {
				Text(.localized("Tap a tweak to choose where it loads. Drag to change the load order."))
			}

			NBSection(.localized("Defaults")) {
				SigningOptionsView.picker(
					.localized("Injection Path"),
					systemImage: "doc.badge.gearshape",
					selection: $options.injectPath,
					values: Options.InjectPath.allCases
				)
				SigningOptionsView.picker(
					.localized("Injection Folder"),
					systemImage: "folder.badge.gearshape",
					selection: $options.injectFolder,
					values: Options.InjectFolder.allCases
				)
			} footer: {
				Text(.localized("For tweaks without custom settings."))
			}
		}
		.sheet(isPresented: $_isLibraryPickerPresenting) {
			SigningLibraryTweakPicker(existingIds: Set(_specs.wrappedValue.map { $0.id })) { tweak in
				_addFromLibrary(tweak)
			}
		}
		.animation(.smooth, value: options.tweakInjections)
	}
}

// MARK: - Extension: View
extension SigningTweaksView {
	private func _row(spec: Binding<TweakInjectionSpec>) -> some View {
		NavigationLink {
			TweakInjectConfigView(app: app, spec: spec)
		} label: {
			HStack {
				Toggle(isOn: spec.enabled) {
					EmptyView()
				}
				.labelsHidden()

				VStack(alignment: .leading, spacing: 2) {
					Text(spec.wrappedValue.displayName)
						.lineLimit(1)
					Text(_summary(spec.wrappedValue))
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
			}
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button(role: .destructive) {
				_remove(spec.wrappedValue)
			} label: {
				Label(.localized("Remove"), systemImage: "minus.circle")
			}
		}
	}

	private func _addFiles() {
		DocumentPicker.open([.dylib, .deb], multiple: true, folder: .tweaks) { urls in
			var config = TweakInjectConfig.default
			if options.injectIntoExtensions { config.targeting = .all }

			for url in urls {
				FileManager.default.moveAndStore(url, with: "FeatherTweak") { url in
					let file = TweakInjectionFile(
						fileURL: url,
						fileName: url.lastPathComponent,
						fileType: TweakFileType(fileExtension: url.pathExtension),
						config: config
					)
					_specs.wrappedValue.append(TweakInjectionSpec(displayName: file.fileName, isManaged: false, files: [file]))
				}
			}
		}
	}

	private func _addFromLibrary(_ tweak: ManagedTweak) {
		guard !(_specs.wrappedValue.contains { $0.id == tweak.id }) else { return }
		let appex = AppExtensionEnumerator.appexNames(for: app)
		guard let spec = TweakManager.shared.injectionSpec(for: tweak, availableAppex: appex) else { return }
		_specs.wrappedValue.append(spec)
	}

	private func _remove(_ spec: TweakInjectionSpec) {
		_specs.wrappedValue.removeAll { $0.id == spec.id }
		guard !spec.isManaged else { return }
		for file in spec.files { FileManager.default.deleteStored(file.fileURL) { _ in } }
	}

	private func _summary(_ spec: TweakInjectionSpec) -> String {
		let targets = Set(spec.enabledFiles.filter(\.fileType.isInjectable).map(\.config.targetSummary))
		return [
			spec.files.count > 1 ? .localized("%lld files", arguments: spec.files.count) : nil,
			targets.count > 1 ? .localized("Mixed Targets") : targets.first
		].compactMap { $0 }.joined(separator: " · ")
	}
}

// MARK: - Library picker (sign-time)
private struct SigningLibraryTweakPicker: View {
	@Environment(\.dismiss) private var dismiss
	@ObservedObject private var manager = TweakManager.shared

	let existingIds: Set<UUID>
	let onPick: (ManagedTweak) -> Void

	@State private var _selection: Set<UUID> = []
	@State private var _query = ""

	private var _available: [ManagedTweak] {
		manager.injectableTweaks
			.filter { !existingIds.contains($0.id) }
			.filter(_matches)
	}

	private func _matches(_ tweak: ManagedTweak) -> Bool {
		let q = _query.trimmingCharacters(in: .whitespaces)
		guard !q.isEmpty else { return true }
		return tweak.name.localizedCaseInsensitiveContains(q)
			|| (tweak.notes ?? "").localizedCaseInsensitiveContains(q)
	}

	private var _isSearching: Bool { !_query.trimmingCharacters(in: .whitespaces).isEmpty }

	private func _inFolder(_ id: UUID?) -> [ManagedTweak] {
		_available.filter { $0.folderId == id }
	}

	private var _folders: [TweakFolder] {
		manager.folders
			.filter { !_inFolder($0.id).isEmpty }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	private var _allIds: Set<UUID> { Set(_available.map { $0.id }) }

	var body: some View {
		NBNavigationView(.localized("Add From Library")) {
			Group {
				if manager.injectableTweaks.allSatisfy({ existingIds.contains($0.id) }) {
					NBContentUnavailable(
						.localized("Nothing to Add"),
						systemImage: "books.vertical",
						description: .localized("Every tweak in your library is already added, disabled, or has no files.")
					)
					.frame(maxWidth: .infinity, maxHeight: .infinity)
					.background(Color(.systemGroupedBackground).ignoresSafeArea())
				} else {
					NBList(.localized("Add From Library")) {
						_pickerContent
					}
					.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(.localized("Search tweaks")))
				}
			}
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button(.localized("Cancel")) { dismiss() }
				}
				ToolbarItem(placement: .topBarTrailing) {
					Button(_selection.isEmpty ? .localized("Add") : String.localized("Add %lld", arguments: _selection.count)) {
						_addSelected()
					}
					.fontWeight(.semibold)
					.disabled(_selection.isEmpty)
				}
				ToolbarItem(placement: .bottomBar) {
					HStack {
						Button(_selection == _allIds && !_allIds.isEmpty ? .localized("Deselect All") : .localized("Select All")) {
							withAnimation(.smooth) {
								_selection = (_selection == _allIds) ? [] : _allIds
							}
						}
						.disabled(_available.isEmpty)
						Spacer()
						Text(verbatim: .localized("%lld selected", arguments: _selection.count))
							.font(.footnote)
							.foregroundStyle(Color.primary.opacity(0.6))
					}
				}
			}
		}
	}

	@ViewBuilder
	private var _pickerContent: some View {
		if _isSearching {
			NBSection(.localized("Results"), secondary: "\(_available.count)") {
				if _available.isEmpty {
					Text(verbatim: .localized("No matches."))
						.font(.footnote)
						.foregroundColor(.disabled())
				} else {
					ForEach(_available) { _row($0) }
				}
			}
		} else {
			ForEach(_folders) { folder in
				let tweaks = _inFolder(folder.id)
				NBSection(folder.name, secondary: "\(tweaks.count)") {
					ForEach(tweaks) { _row($0) }
				}
			}

			let loose = _inFolder(nil)
			NBSection(.localized("Tweaks"), secondary: loose.isEmpty ? nil : "\(loose.count)") {
				if loose.isEmpty {
					Text(verbatim: .localized("Nothing here. Tweaks you add land here unless filed in a folder."))
						.font(.footnote)
						.foregroundColor(.disabled())
				} else {
					ForEach(loose) { _row($0) }
				}
			}
		}
	}

	@ViewBuilder
	private func _row(_ tweak: ManagedTweak) -> some View {
		let isOn = _selection.contains(tweak.id)
		Button {
			if isOn { _selection.remove(tweak.id) } else { _selection.insert(tweak.id) }
		} label: {
			HStack(spacing: 12) {
				Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
					.foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
				TweakRowLabel(tweak: tweak)
			}
		}
	}

	private func _addSelected() {
		// Preserve library order for a predictable result.
		for tweak in _available where _selection.contains(tweak.id) {
			onPick(tweak)
		}
		dismiss()
	}
}
