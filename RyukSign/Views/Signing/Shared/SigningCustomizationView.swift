//
//  SigningCustomizationView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import PhotosUI
import NimbleViews

struct SigningCustomizationView: View {
	@State private var _isAltPickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _selectedPhoto: PhotosPickerItem?
	@State private var _displayedDescription: String?

	let app: AppInfoPresentable
	@Binding var options: Options
	@Binding var appIcon: UIImage?
	var identifierSuggestion: String?

	init(
		app: AppInfoPresentable,
		options: Binding<Options>,
		appIcon: Binding<UIImage?>,
		identifierSuggestion: String? = nil
	) {
		self.app = app
		self._options = options
		self._appIcon = appIcon
		self.identifierSuggestion = identifierSuggestion
		__displayedDescription = State(initialValue: app.appDescription)
	}

	// MARK: Body
	var body: some View {
		NBSection(String.localized("Customization")) {
			Menu {
				Button(String.localized("Select Alternative Icon"), systemImage: "app.dashed") {
					Presentation.afterDismiss { _isAltPickerPresenting = true }
				}
				Button(String.localized("Choose from Files"), systemImage: "folder") {
					DocumentPicker.open([.image], folder: .icons) { urls in
						guard let url = urls.first else { return }
						appIcon = UIImage.fromFile(url)?.resizeToSquare()
					}
				}
				Button(String.localized("Choose from Photos"), systemImage: "photo") {
					Presentation.afterDismiss { _isImagePickerPresenting = true }
				}
			} label: {
				if let appIcon {
					Image(uiImage: appIcon)
						.appIconStyle()
				} else {
					FRAppIconView(app: app, size: 56)
				}
			}
			.sheet(isPresented: $_isAltPickerPresenting) {
				NavigationStack {
					SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: true)
				}
			}
			.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
			.onChange(of: _selectedPhoto) { newValue in
				guard let newValue else { return }

				Task {
					if
						let data = try? await newValue.loadTransferable(type: Data.self),
						let image = UIImage(data: data)?.resizeToSquare()
					{
						appIcon = image
					}
				}
			}

			_infoCell(String.localized("Name"), desc: options.appName ?? app.name) {
				SigningPropertiesView(
					title: .localized("Name"),
					initialValue: options.appName ?? (app.name ?? ""),
					bindingValue: $options.appName,
					originalValue: app.name
				)
			}
			_infoCell(String.localized("Identifier"), desc: options.appIdentifier ?? app.identifier) {
				SigningPropertiesView(
					title: .localized("Identifier"),
					initialValue: options.appIdentifier ?? (app.identifier ?? ""),
					bindingValue: $options.appIdentifier,
					originalValue: app.originalIdentifier ?? app.identifier,
					suggestion: identifierSuggestion,
					identitiesOf: app
				)
			}
			_infoCell(String.localized("Version"), desc: options.appVersion ?? app.version) {
				SigningPropertiesView(
					title: .localized("Version"),
					initialValue: options.appVersion ?? (app.version ?? ""),
					bindingValue: $options.appVersion,
					originalValue: app.version
				)
			}
			NavigationLink {
				SigningDescriptionView(
					title: .localized("Description"),
					initialValue: _displayedDescription ?? "",
					onSave: { newValue in
						Storage.shared.updateDescription(for: app, description: newValue)
						_displayedDescription = newValue
					}
				)
			} label: {
				LabeledContent(String.localized("Description")) {
					Text(verbatim: _displayedDescription ?? String.localized("None"))
						.lineLimit(1)
				}
			}
			.copyableText(_displayedDescription ?? "")
		}
	}

	@ViewBuilder
	private func _infoCell<V: View>(_ title: String, desc: String?, @ViewBuilder destination: () -> V) -> some View {
		NavigationLink {
			destination()
		} label: {
			LabeledContent(title) {
				Text(verbatim: desc ?? String.localized("Unknown"))
			}
		}
	}
}
