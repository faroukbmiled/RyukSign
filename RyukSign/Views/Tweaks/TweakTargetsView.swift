//
//  TweakTargetsView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct TweakTargetsView: View {
	let appURL: URL
	@Binding var config: TweakInjectConfig

	@State private var _extensions: [String] = []
	@State private var _frameworks: [String] = []
	@State private var _query = ""

	private var _selectedExtensions: Set<String> {
		switch config.targeting {
		case .mainOnly: []
		case .all: Set(_extensions)
		case .selected(let names): Set(names)
		}
	}

	// MARK: Body
	var body: some View {
		NBList(.localized("Inject Into")) {
			if _query.isEmpty {
				Section {
					_row(.localized("Main App"), isOn: config.loadsInMainApp) {
						config.skipsMainApp = config.loadsInMainApp
					}
					.disabled(!config.hasOtherTargets)
				}
			}

			let extensions = _matching(_extensions)
			if !extensions.isEmpty {
				NBSection(.localized("Extensions")) {
					if _query.isEmpty, extensions.count > 1 {
						_row(.localized("All Extensions"), isOn: config.targeting == .all) {
							config.targeting = config.targeting == .all ? .mainOnly : .all
						}
					}
					ForEach(extensions, id: \.self) { name in
						_row(_title(name), isOn: _selectedExtensions.contains(name)) { _toggleExtension(name) }
					}
				}
			}

			let frameworks = _matching(_frameworks)
			if !frameworks.isEmpty {
				NBSection(.localized("Frameworks")) {
					ForEach(frameworks, id: \.self) { name in
						_row(_title(name), isOn: config.frameworks.contains(name)) {
							if config.frameworks.contains(name) {
								config.frameworks.removeAll { $0 == name }
							} else {
								config.frameworks.append(name)
							}
						}
					}
				}
			}
		}
		.noResults(!_query.isEmpty && _matching(_extensions + _frameworks).isEmpty)
		.searchable(text: $_query, placement: .navigationBarDrawer(displayMode: .automatic))
		.onAppear {
			_extensions = AppExtensionEnumerator.appexNames(in: appURL).sorted(using: .localizedStandard)
			_frameworks = AppExtensionEnumerator.frameworks(in: appURL).map(\.lastPathComponent).sorted(using: .localizedStandard)
		}
	}

	private func _row(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 12) {
				Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
					.foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
				Text(title)
					.foregroundStyle(Color.primary)
			}
		}
		.accessibilityAddTraits(isOn ? .isSelected : [])
	}

	private func _matching(_ names: [String]) -> [String] {
		names.filter { $0.matches(search: _query) }
	}

	private func _title(_ name: String) -> String {
		(name as NSString).deletingPathExtension
	}

	private func _toggleExtension(_ name: String) {
		let selection = _selectedExtensions.symmetricDifference([name])
		config.targeting = selection.isEmpty ? .mainOnly : .selected(_extensions.filter(selection.contains))
	}
}
