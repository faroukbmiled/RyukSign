//
//  SigningPresetManager.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

struct SigningPreset: Codable, Identifiable, Equatable {
	var id = UUID()
	var name: String
	var options: Options

	var icon: UIImage? { UIImage(contentsOfFile: iconURL.path) }
	var iconURL: URL { SigningPresetManager.iconsDirectory.appendingPathComponent("\(id.uuidString).png") }

	func matches(_ other: Options) -> Bool {
		var options = options
		options.copyIdentity(from: other)
		return options == other
	}
}

final class SigningPresetManager: ObservableObject {
	static let shared = SigningPresetManager()

	@Published private(set) var presets: [SigningPreset] = []
	private let _key = "RyukSign.signingPresets"
	static let iconsDirectory = URL.applicationSupportDirectory.appendingPathComponent("PresetIcons", isDirectory: true)

	private init() {
		if
			let data = UserDefaults.standard.data(forKey: _key),
			let saved = try? JSONDecoder().decode([SigningPreset].self, from: data)
		{
			presets = saved
		}
	}

	func save(_ options: Options, icon: UIImage?, as name: String) {
		let preset: SigningPreset
		if let index = presets.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
			presets[index].options = options
			preset = presets[index]
		} else {
			preset = SigningPreset(name: name, options: options)
			presets.append(preset)
		}

		if let data = icon?.pngData() {
			try? FileManager.default.createDirectory(at: Self.iconsDirectory, withIntermediateDirectories: true)
			try? data.write(to: preset.iconURL, options: .atomic)
		} else {
			try? FileManager.default.removeItem(at: preset.iconURL)
		}
		_persist()
	}

	func rename(_ preset: SigningPreset, to name: String) {
		guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
		presets[index].name = name
		_persist()
	}

	func delete(_ preset: SigningPreset) {
		presets.removeAll { $0.id == preset.id }
		try? FileManager.default.removeItem(at: preset.iconURL)
		_persist()
	}

	private func _persist() {
		guard let data = try? JSONEncoder().encode(presets) else { return }
		UserDefaults.standard.set(data, forKey: _key)
	}
}
