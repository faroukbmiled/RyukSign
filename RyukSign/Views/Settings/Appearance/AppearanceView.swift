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

	@AppStorage(LibraryRowStyle.key)
	private var _libraryRowStyleRaw: String = LibraryRowStyle.chips.rawValue
	private var _libraryRowStyle: LibraryRowStyle {
		LibraryRowStyle(rawValue: _libraryRowStyleRaw) ?? .chips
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
		NBList(.localized("Appearance")) {
			Section {
				Picker(.localized("Appearance"), selection: $_userIntefacerStyle) {
					ForEach(UIUserInterfaceStyle.allCases.sorted(by: { $0.rawValue < $1.rawValue }), id: \.rawValue) { style in
						Text(style.label).tag(style.rawValue)
					}
				}
				.pickerStyle(.segmented)
			}

			NBSection(.localized("Font")) {
				HStack(spacing: 8) {
					Text(.localized("App Font"))
					NewTag(setting: "appFont")
					Spacer()
					Text((AppFont(rawValue: _appFontRaw) ?? .rounded).title)
						.foregroundStyle(.secondary)
				}
				.settingsAnchor(.localized("App Font"))

				_fontGroup(.localized("Design"), AppFont.allCases.filter { !$0.isArabicPreset && !$0.isEnglishPreset })
				_fontGroup(.localized("Arabic Fonts"), AppFont.allCases.filter(\.isArabicPreset))
				_fontGroup(.localized("English Fonts"), AppFont.allCases.filter(\.isEnglishPreset))
			} footer: {
				Text(.localized("Rounded is the default. The font applies across the whole app right away."))
			}

			NBSection(.localized("Home")) {
				Picker(selection: $_heroStyleRaw) {
					ForEach(WasmHeroStyle.allCases, id: \.rawValue) { style in
						Text(style.title).tag(style.rawValue)
					}
				} label: {
					HStack(spacing: 8) {
						Text(.localized("Hero Style"))
						NewTag(setting: "heroStyle")
					}
				}
				.pickerStyle(.segmented)
				.settingsAnchor(.localized("Hero Style"))

				HStack(spacing: 12) {
					if let image = _bgPreview {
						Image(uiImage: image).resizable().scaledToFill()
							.frame(width: 54, height: 54)
							.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
							.id(_bgRevision + _bgPath)
							.transition(.opacity)
					} else {
						Image(systemName: "photo.on.rectangle.angled")
							.font(.title2).foregroundStyle(.secondary)
							.frame(width: 54, height: 54)
					}
					VStack(alignment: .leading, spacing: 2) {
						HStack(spacing: 8) {
							Text(.localized("Custom Background"))
							NewTag(setting: "customBackground")
						}
						Text(.localized("Photo or image link behind Home"))
							.font(.footnote).foregroundStyle(.secondary)
						// Explicit load state: busy / applied /
						// failed (stored but unreadable — used to
						// claim "applied" over a placeholder) /
						// none.
						if _bgBusy {
							Label(.localized("Applying…"), systemImage: "arrow.triangle.2.circlepath")
								.font(.footnote).foregroundStyle(.secondary)
						} else if _bgPreview != nil || (_bgPath.isEmpty && !_bgURL.isEmpty) {
							Label(.localized("Background applied"), systemImage: "checkmark.circle.fill")
								.font(.footnote).foregroundStyle(.green)
						} else if !_bgPath.isEmpty {
							Label(.localized("Couldn't load the saved background"), systemImage: "exclamationmark.triangle.fill")
								.font(.footnote).foregroundStyle(.orange)
						}
					}
					Spacer()
					if _bgBusy { ProgressView() }
				}
				.animation(.easeInOut(duration: 0.25), value: _bgRevision)
				.animation(.easeInOut(duration: 0.25), value: _bgBusy)
				.settingsAnchor(.localized("Custom Background"))

				PhotosPicker(selection: $_bgPickerItem, matching: .images) {
					Label(.localized("Choose Photo"), systemImage: "photo")
				}
				.disabled(_bgBusy)
				HStack(spacing: 10) {
					TextField(.localized("Image link"), text: $_bgLink)
						.keyboardType(.URL)
						.textContentType(.URL)
						.autocorrectionDisabled()
						.textInputAutocapitalization(.never)
					Button(.localized("Apply")) {
						_bgBusy = true
						Task { @MainActor in
							if await WasmBackgroundStore.download(from: _bgLink) {
								_bgPreview = WasmBackgroundStore.loadImage(
									path: UserDefaults.standard.string(
										forKey: WasmBackgroundStore.pathKey) ?? "")
							} else {
								Toast.error(.localized("Couldn't load that image"))
							}
							_bgBusy = false
						}
					}
					.disabled(_bgLink.trimmingCharacters(in: .whitespaces).isEmpty || _bgBusy)
				}
				if !_bgPath.isEmpty || !_bgURL.isEmpty {
					Button(.localized("Remove Background"), systemImage: "trash", role: .destructive) {
						WasmBackgroundStore.remove()
						_bgPreview = nil
						_bgLink = ""
					}
				}
			} footer: {
				Text(.localized("Full Screen runs the hero behind the status bar; Card keeps it in a rounded card. A custom background blends under the hero artwork, so Home always matches the hero."))
			}

			NBSection(.localized("Theme")) {
				AppearanceTintColorView()
					.listRowInsets(EdgeInsets())
					.listRowBackground(EmptyView())
			}

			Section {
				ColorPicker(
					.localized("Custom Theme Color"),
					selection: _tintColorBinding,
					supportsOpacity: false
				)
			}

			NBSection(.localized("Library")) {
				Picker(selection: $_libraryRowStyleRaw) {
					ForEach(LibraryRowStyle.allCases, id: \.rawValue) { style in
						Text(style.title).tag(style.rawValue)
					}
				} label: {
					HStack(spacing: 8) {
						Text(.localized("Library Rows"))
						NewTag(setting: "library.rowStyle")
					}
				}
				.pickerStyle(.segmented)
				.settingsAnchor(.localized("Library Rows"))

				_libraryRowPreview

				if #available(iOS 18.0, *) {
					Toggle(.localized("Dynamic Icons"), isOn: $_shouldChangeIconsBasedOffStyle)
						.settingsAnchor(.localized("Dynamic Icons"))
					if #available(iOS 18.2, *) {
						Toggle(.localized("Tinted Icons"), isOn: $_shouldTintIcons)
							.settingsAnchor(.localized("Tinted Icons"))
					}
				}
			} footer: {
				Text(.localized("Clean is one quiet line, Cards boxes every app, Chips shows version, size and certificate as pills. Applies to the Library right away."))
			}

			Section {
				NavigationLink(.localized("Menu Items"), destination: MenuActionsView())
				.settingsAnchor(.localized("Menu Items"))
			} footer: {
				Text(.localized("Choose which extra items show when you hold an app or tweak."))
			}

			if #available(iOS 19.0, *) {
				NBSection(.localized("Experiments")) {
					Toggle(.localized("Enable Liquid Glass"), isOn: $_ignoreSolariumLinkedOnCheck)
						.settingsAnchor(.localized("Enable Liquid Glass"))
				} footer: {
					Text(.localized("This enables liquid glass for this app, this requires a restart of the app to take effect."))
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
						Toast.error(.localized("Couldn't load that image"))
					}
				} else {
					Toast.error(.localized("Couldn't load that image"))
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
					.font(.system(.body, design: .rounded).weight(.semibold))
					.lineLimit(1)
				if _libraryRowStyle == .chips {
					HStack(spacing: 5) {
						AppMetaChip(text: "v5.8").equatable()
						AppMetaChip(text: "72 MB").equatable()
					}
					.environment(\.layoutDirection, .leftToRight)
				} else {
					Text(verbatim: "v5.8 · 72 MB")
						.font(.footnote).foregroundStyle(.secondary)
						.lineLimit(1)
						.environment(\.layoutDirection, .leftToRight)
				}
			}
			Spacer()
			Text(.localized("OPEN"))
				.font(.headline.bold())
				.foregroundStyle(Color.accentColor)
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

	@ViewBuilder
	private func _fontGroup(_ title: String, _ fonts: [AppFont]) -> some View {
		Text(title).font(.footnote).foregroundStyle(.secondary)
		ForEach(fonts, id: \.rawValue) { font in
			Button {
				_appFontRaw = font.rawValue
			} label: {
				HStack(spacing: 12) {
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: font.title)
							.font(font.font(size: 17, weight: .semibold))
							.foregroundStyle(.primary)
						Text(verbatim: "WasmSign \u{2022} \u{0648}\u{0633}\u{0645} 123")
							.font(font.font(size: 15))
							.foregroundStyle(.secondary)
					}
					Spacer()
					if font.rawValue == _appFontRaw {
						Image(systemName: "checkmark.circle.fill")
							.foregroundStyle(Color.accentColor)
					}
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.accessibilityAddTraits(font.rawValue == _appFontRaw ? [.isSelected] : [])
		}
	}

}
