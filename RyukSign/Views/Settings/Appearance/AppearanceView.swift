//
//  AppearanceView.swift
//  RyukSign
//
//  Created by samara on 7.05.2025.
//
import SwiftUI
import NimbleViews
import UIKit
import PhotosUI
// MARK: - View
struct AppearanceView: View {
	@AppStorage("Feather.userInterfaceStyle")
	private var _userIntefacerStyle: Int = UIUserInterfaceStyle.unspecified.rawValue
	
	@AppStorage("com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck")
	private var _ignoreSolariumLinkedOnCheck: Bool = false

	@AppStorage("Feather.shouldTintIcons")
	private var _shouldTintIcons: Bool = false

	@AppStorage("Feather.shouldChangeIconsBasedOffStyle")
	private var _shouldChangeIconsBasedOffStyle: Bool = false

	@AppStorage("Feather.userTintColor")
	private var _selectedColorHex: String = "#848ef9"

	@AppStorage(AppFont.storageKey)
	private var _appFontRaw: String = AppFont.rounded.rawValue

	@AppStorage(WasmHeroStyle.key)
	private var _heroStyleRaw: String = WasmHeroStyle.fullBleed.rawValue

	@AppStorage("wasm.hero.sources") private var _heroSourcesRaw = ""
	@AppStorage("wasm.top10.sources") private var _top10SourcesRaw = ""
	@AppStorage(WasmHeroArtworkStyle.key)
	private var _heroArtworkStyleRaw: String = WasmHeroArtworkStyle.fullArtwork.rawValue

	@AppStorage(LibraryRowStyle.key)
	private var _libraryRowStyleRaw: String = LibraryRowStyle.clean.rawValue
	private var _libraryRowStyle: LibraryRowStyle {
		LibraryRowStyle(rawValue: _libraryRowStyleRaw) ?? .clean
	}

	@AppStorage(WasmBackgroundStore.pathKey) private var _bgPath = ""
	@AppStorage(WasmBackgroundStore.urlKey) private var _bgURL = ""
	@AppStorage(WasmBackgroundStore.revisionKey) private var _bgRevision = ""
	/// Live preview shown the moment a photo/link is applied,
	/// without waiting for defaults observers to catch up.
	@State private var _bgPreview: UIImage?
	@State private var _bgPickerItem: PhotosPickerItem?
	@State private var _bgLink = ""
	@State private var _bgBusy = false

	private var _tintColorBinding: Binding<Color> {
		Binding(
			get: { Color(hex: _selectedColorHex) },
			set: { _selectedColorHex = $0.toHex() }
		)
	}

	// MARK: Body
	var body: some View {
		NBList(String.localized("Appearance")) {
			Section {
				Picker(String.localized("Appearance"), selection: $_userIntefacerStyle) {
					ForEach(UIUserInterfaceStyle.allCases.sorted(by: { $0.rawValue < $1.rawValue }), id: \.rawValue) { style in
						Text(style.label).tag(style.rawValue)
					}
				}
				.pickerStyle(.segmented)
			}

			NBSection(String.localized("Liquid Glass")) {
				GlassTransparencySlider()
					.settingsAnchor(String.localized("Glass Transparency"))
			} footer: {
				Text(verbatim: .localized("How clear the glass is across WasmSign — the tab bar, glass buttons and glass cards. Slide to Clear for fully transparent Liquid Glass, or to Frosted for a tinted, frosted look. Applies right away."))
			}

			NBSection(String.localized("Font")) {
				NavigationLink {
					FontsView()
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("App Font"))
						NewTag(setting: "appFont")
						NewTag(setting: "fonts.page")
						Spacer()
						Text((AppFont(rawValue: _appFontRaw) ?? .rounded).title)
							.foregroundStyle(.secondary)
					}
				}
				.settingsAnchor(String.localized("App Font"))
			} footer: {
				Text(verbatim: .localized("Rounded is the default. The font applies across the whole app right away."))
			}

			NBSection(String.localized("Home")) {
				Picker(selection: $_heroStyleRaw) {
					ForEach(WasmHeroStyle.allCases, id: \.rawValue) { style in
						Text(style.title).tag(style.rawValue)
					}
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Hero Style"))
						NewTag(setting: "heroStyle")
					}
				}
				.pickerStyle(.segmented)
				.settingsAnchor(String.localized("Hero Style"))

				Picker(selection: $_heroArtworkStyleRaw) {
					ForEach(WasmHeroArtworkStyle.allCases, id: \.rawValue) { style in
						Text(style.title).tag(style.rawValue)
					}
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Full Hero"))
						NewTag(setting: "heroArtworkStyle")
					}
				}
				.pickerStyle(.segmented)
				.settingsAnchor(String.localized("Full Hero"))

				NavigationLink {
					MaxThreeSourcesPicker(
						title: .localized("Hero Sources"),
						footerFormat: .localized("%d/3 selected. Choose up to 3 sources for the hero. None chosen means every source."),
						raw: $_heroSourcesRaw)
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Hero Sources"))
						NewTag(setting: "heroSources")
						Spacer()
						Text(_heroSourcesRaw.isEmpty ? .localized("All") : "\(min(_heroSourcesRaw.split(separator: ",").count, 3))/3")
							.foregroundStyle(.secondary)
					}
				}
				.settingsAnchor(String.localized("Hero Sources"))

				NavigationLink {
					MaxThreeSourcesPicker(
						title: .localized("Top 10 Sources"),
						footerFormat: .localized("%d/3 selected. Choose up to 3 sources for Top 10. None chosen means every source."),
						raw: $_top10SourcesRaw)
				} label: {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Top 10 Sources"))
						NewTag(setting: "top10Sources")
						Spacer()
						Text(_top10SourcesRaw.isEmpty ? .localized("All") : "\(min(_top10SourcesRaw.split(separator: ",").count, 3))/3")
							.foregroundStyle(.secondary)
					}
				}
				.settingsAnchor(String.localized("Top 10 Sources"))

				HStack(spacing: 12) {
					if let image = _bgPreview {
						Image(uiImage: image).resizable().scaledToFill()
							.frame(width: 54, height: 54)
							.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
							.id(_bgRevision + _bgPath)
							.transition(.opacity)
					} else {
						Image(systemName: "photo.on.rectangle.angled")
							.font(.wasm(.title2)).foregroundStyle(.secondary)
							.frame(width: 54, height: 54)
					}
					VStack(alignment: .leading, spacing: 2) {
						HStack(spacing: 8) {
							Text(verbatim: .localized("Custom Background"))
							NewTag(setting: "customBackground")
						}
						Text(verbatim: .localized("Photo or image link behind Home"))
							.font(.wasm(.footnote)).foregroundStyle(.secondary)
						// Explicit load state: busy / applied /
						// failed (stored but unreadable — used to
						// claim "applied" over a placeholder) /
						// none.
						if _bgBusy {
							Label(String.localized("Applying…"), systemImage: "arrow.triangle.2.circlepath")
								.font(.wasm(.footnote)).foregroundStyle(.secondary)
						} else if _bgPreview != nil || (_bgPath.isEmpty && !_bgURL.isEmpty) {
							Label(String.localized("Background applied"), systemImage: "checkmark.circle.fill")
								.font(.wasm(.footnote)).foregroundStyle(.green)
						} else if !_bgPath.isEmpty {
							Label(String.localized("Couldn't load the saved background"), systemImage: "exclamationmark.triangle.fill")
								.font(.wasm(.footnote)).foregroundStyle(.orange)
						}
					}
					Spacer()
					if _bgBusy { ProgressView() }
				}
				.animation(.easeInOut(duration: 0.25), value: _bgRevision)
				.animation(.easeInOut(duration: 0.25), value: _bgBusy)
				.settingsAnchor(String.localized("Custom Background"))

				PhotosPicker(selection: $_bgPickerItem, matching: .images) {
					Label(String.localized("Choose Photo"), systemImage: "photo")
				}
				.disabled(_bgBusy)
				HStack(spacing: 10) {
					TextField(String.localized("Image link"), text: $_bgLink)
						.keyboardType(.URL)
						.textContentType(.URL)
						.autocorrectionDisabled()
						.textInputAutocapitalization(.never)
					Button(String.localized("Apply")) {
						_bgBusy = true
						Task { @MainActor in
							if await WasmBackgroundStore.download(from: _bgLink) {
								_bgPreview = WasmBackgroundStore.loadImage(
									path: UserDefaults.standard.string(
										forKey: WasmBackgroundStore.pathKey) ?? "")
							} else {
								Toast.error(String.localized("Couldn't load that image"))
							}
							_bgBusy = false
						}
					}
					.disabled(_bgLink.trimmingCharacters(in: .whitespaces).isEmpty || _bgBusy)
				}
				if !_bgPath.isEmpty || !_bgURL.isEmpty {
					Button(String.localized("Remove Background"), systemImage: "trash", role: .destructive) {
						WasmBackgroundStore.remove()
						_bgPreview = nil
						_bgLink = ""
					}
				}
			} footer: {
				Text(verbatim: .localized("Full Screen runs the hero behind the status bar; Card keeps it in a rounded card. A custom background blends under the hero artwork, so Home always matches the hero."))
			}

			NBSection(String.localized("Theme")) {
				AppearanceTintColorView()
					.listRowInsets(EdgeInsets())
					.listRowBackground(EmptyView())
			}

			Section {
				ColorPicker(
					String.localized("Custom Theme Color"),
					selection: _tintColorBinding,
					supportsOpacity: false
				)
			}

			NBSection(String.localized("Icons")) {
				if #available(iOS 18.0, *) {
					Toggle(String.localized("Dynamic Icons"), isOn: $_shouldChangeIconsBasedOffStyle)
						.settingsAnchor(String.localized("Dynamic Icons"))
					if #available(iOS 18.2, *) {
						Toggle(String.localized("Tinted Icons"), isOn: $_shouldTintIcons)
							.settingsAnchor(String.localized("Tinted Icons"))
					}
				}
			}

			Section {
				NavigationLink(String.localized("Menu Items"), destination: MenuActionsView())
				.settingsAnchor(String.localized("Menu Items"))
			} footer: {
				Text(verbatim: .localized("Choose which extra items show when you hold an app or tweak."))
			}

			if #available(iOS 19.0, *) {
				NBSection(String.localized("Experiments")) {
					Toggle(String.localized("Enable Liquid Glass"), isOn: $_ignoreSolariumLinkedOnCheck)
						.settingsAnchor(String.localized("Enable Liquid Glass"))
				} footer: {
					Text(verbatim: .localized("This enables liquid glass for this app, this requires a restart of the app to take effect."))
				}
			}
		}
		.onChange(of: _bgPickerItem) { item in
			guard let item else { return }
			_bgBusy = true
			Task { @MainActor in
				if let data = try? await item.loadTransferable(type: Data.self),
				   let image = UIImage(data: data) {
					// Preview first, so the indicator reacts the
					// moment the photo is chosen; the save then
					// bumps the revision for Home + this row.
					_bgPreview = image
					if !WasmBackgroundStore.save(image) {
						// Never leave an unsaved photo looking applied.
						_bgPreview = WasmBackgroundStore.loadImage(
							path: UserDefaults.standard.string(
								forKey: WasmBackgroundStore.pathKey) ?? "")
						Toast.error(String.localized("Couldn't load that image"))
					}
				} else {
					Toast.error(String.localized("Couldn't load that image"))
				}
				_bgBusy = false
				_bgPickerItem = nil
			}
		}
		.onAppear {
			if _bgPreview == nil {
				_bgPreview = WasmBackgroundStore.loadImage(path: _bgPath)
			}
		}
		.onChange(of: _bgRevision) { _ in
			// Keep the preview in sync with the stored file
			// (e.g. after a link download or a removal). Read the
			// path from defaults directly: the @AppStorage copy
			// can still hold the old value when this fires, which
			// would pin the preview to the previous photo.
			_bgPreview = WasmBackgroundStore.loadImage(
				path: UserDefaults.standard.string(
					forKey: WasmBackgroundStore.pathKey) ?? "")
		}
		.onChange(of: _userIntefacerStyle) { value in
			UIUserInterfaceStyle(rawValue: value)?.apply()
		}
		.onChange(of: _ignoreSolariumLinkedOnCheck) { _ in
			UIApplication.shared.suspendAndReopen()
		}
	}
	/// Live preview of the chosen Library row shape, so the
	/// switch is visible before leaving Settings.
	@ViewBuilder
	private var _libraryRowPreview: some View {
		HStack(spacing: 12) {
			RoundedRectangle(cornerRadius: 14, style: .continuous)
				.fill(Color.accentColor.opacity(0.85))
				.frame(width: 52, height: 52)
			VStack(alignment: .leading, spacing: 5) {
				Text(verbatim: "WasmSign")
					.font(.wasm(.body).weight(.semibold))
					.lineLimit(1)
				if _libraryRowStyle == .chips {
					HStack(spacing: 5) {
						AppMetaChip(text: "v5.8").equatable()
						AppMetaChip(text: "72 MB").equatable()
					}
					.environment(\.layoutDirection, .leftToRight)
				} else {
					Text(verbatim: "v5.8 · 72 MB")
						.font(.wasm(.footnote)).foregroundStyle(.secondary)
						.lineLimit(1)
						.environment(\.layoutDirection, .leftToRight)
				}
			}
			Spacer()
			Text(verbatim: .localized("OPEN"))
				.font(.wasm(.headline).bold())
				.foregroundStyle(Color.wasmAction)
				.lineLimit(1)
				.padding(.horizontal, 14)
				.frame(minHeight: 38)
				.wasmGlassButton(corner: 14)
		}
		.padding(_libraryRowStyle == .cards ? 12 : 4)
		.background(
			_libraryRowStyle == .cards ? Color(.tertiarySystemFill) : .clear,
			in: RoundedRectangle(cornerRadius: 18, style: .continuous)
		)
		.animation(.easeInOut(duration: 0.25), value: _libraryRowStyleRaw)
		.accessibilityHidden(true)
	}

}




/// Pick up to 3 sources (empty = all), shared by Hero
/// Sources and Top 10 Sources. At 3 chosen, every
/// unchosen source is locked (disabled, lock shown,
/// faded) until one is deselected — never silently
/// swapped out.
struct MaxThreeSourcesPicker: View {
	let title: String
	let footerFormat: String
	@Binding var raw: String
	@ObservedObject private var _sourcesVM = SourcesViewModel.shared

	private var _picked: [String] {
		Array(raw.split(separator: ",").prefix(3).map(String.init))
	}

	private var _options: [(key: String, name: String)] {
		var seen = Set<String>()
		return _sourcesVM.sources.values.compactMap { repo in
			let key = [repo.id, repo.name].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
				.first { !$0.isEmpty }
			guard let key, seen.insert(key).inserted else { return nil }
			return (key, repo.name ?? key)
		}.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	var body: some View {
		NBList(title) {
			NBSection(title) {
				ForEach(_options, id: \.key) { option in
					let isPicked = _picked.contains(option.key)
					let isLocked = !isPicked && _picked.count >= 3
					Button {
						_toggle(option.key)
					} label: {
						HStack {
							Text(option.name)
								.foregroundStyle(isLocked ? .secondary : .primary)
							Spacer()
							if isPicked {
								Image(systemName: "checkmark").foregroundStyle(Color.wasmSeeAll)
							} else if isLocked {
								Image(systemName: "lock.fill")
									.font(.wasm(.footnote))
									.foregroundStyle(.secondary)
							}
						}
						.opacity(isLocked ? 0.55 : 1)
					}
					.disabled(isLocked)
					.accessibilityAddTraits(isPicked ? .isSelected : [])
				}
			} footer: {
				Text(verbatim: String(
					format: footerFormat,
					min(_picked.count, 3)))
			}
		}
	}

	private func _toggle(_ key: String) {
		var picked = _picked
		if picked.contains(key) {
			picked.removeAll { $0 == key }
		} else if picked.count < 3 {
			picked.append(key)
		} else {
			// Full: locked rows are disabled, and a tap that
			// somehow lands changes nothing.
			return
		}
		raw = picked.joined(separator: ",")
	}
}
