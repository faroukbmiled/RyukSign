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

	@AppStorage(WasmHeroStyle.key)
	private var _heroStyleRaw: String = WasmHeroStyle.fullBleed.rawValue

	@AppStorage(WasmBackgroundStore.pathKey) private var _bgPath = ""
	@AppStorage(WasmBackgroundStore.urlKey) private var _bgURL = ""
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

			NBSection(.localized("Home")) {
				Picker(.localized("Hero Style"), selection: $_heroStyleRaw) {
					ForEach(WasmHeroStyle.allCases, id: \.rawValue) { style in
						Text(style.title).tag(style.rawValue)
					}
				}
				.pickerStyle(.segmented)
				.settingsAnchor(.localized("Hero Style"))

				HStack(spacing: 12) {
					if let image = WasmBackgroundStore.loadImage(path: _bgPath) {
						Image(uiImage: image).resizable().scaledToFill()
							.frame(width: 54, height: 54)
							.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
					} else {
						Image(systemName: "photo.on.rectangle.angled")
							.font(.title2).foregroundStyle(.secondary)
							.frame(width: 54, height: 54)
					}
					VStack(alignment: .leading, spacing: 2) {
						Text(.localized("Custom Background"))
						Text(.localized("Photo or image link behind Home"))
							.font(.footnote).foregroundStyle(.secondary)
					}
					Spacer()
					if _bgBusy { ProgressView() }
				}
				.settingsAnchor(.localized("Custom Background"))

				PhotosPicker(selection: $_bgPickerItem, matching: .images) {
					Label(.localized("Choose Photo"), systemImage: "photo")
				}
				HStack(spacing: 10) {
					TextField(.localized("Image link"), text: $_bgLink)
						.keyboardType(.URL)
						.textContentType(.URL)
						.autocorrectionDisabled()
						.textInputAutocapitalization(.never)
					Button(.localized("Apply")) {
						_bgBusy = true
						Task {
							_ = await WasmBackgroundStore.download(from: _bgLink)
							_bgBusy = false
						}
					}
					.disabled(_bgLink.trimmingCharacters(in: .whitespaces).isEmpty || _bgBusy)
				}
				if WasmBackgroundStore.hasImage {
					Button(.localized("Remove Background"), systemImage: "trash", role: .destructive) {
						WasmBackgroundStore.remove()
						_bgLink = ""
					}
				}
			} footer: {
				Text(.localized("Full Screen runs the hero behind the status bar; Card keeps it in a rounded card. A custom background replaces the hero artwork behind Home."))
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

			if #available(iOS 18.0, *) {
				NBSection(.localized("Library")) {
					Toggle(.localized("Dynamic Icons"), isOn: $_shouldChangeIconsBasedOffStyle)
						.settingsAnchor(.localized("Dynamic Icons"))
					if #available(iOS 18.2, *) {
						Toggle(.localized("Tinted Icons"), isOn: $_shouldTintIcons)
							.settingsAnchor(.localized("Tinted Icons"))
					}
				}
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
			Task {
				if let data = try? await item.loadTransferable(type: Data.self),
				   let image = UIImage(data: data) {
					await MainActor.run { _ = WasmBackgroundStore.save(image) }
				}
				_bgBusy = false
				_bgPickerItem = nil
			}
		}
		.onChange(of: _userIntefacerStyle) { value in
			UIUserInterfaceStyle(rawValue: value)?.apply()
		}
		.onChange(of: _ignoreSolariumLinkedOnCheck) { _ in
			UIApplication.shared.suspendAndReopen()
		}
	}
}
