//
//  DebDylibConverterView.swift
//  RyukSign
//
//  Standalone Deb <-> Dylib converter page (Settings > Signing).
//  Pick any .deb or .dylib file and convert it for real, both
//  ways, fully on-device via TweakConverter — then save the
//  result to Files, share it, or keep it in Saved Tweaks.
//

import SwiftUI
import NimbleViews
import UniformTypeIdentifiers

struct DebDylibConverterView: View {
	@State private var _source: URL?
	@State private var _companionPlist: URL?
	@State private var _results: [URL] = []
	@State private var _metadata: DebMetadata?
	@State private var _name = ""
	@State private var _version = "1.0"
	@State private var _isConverting = false
	@State private var _error: String?
	@State private var _savedToTweaks = false

	private var _isDeb: Bool {
		_source?.pathExtension.lowercased() == "deb"
	}

	var body: some View {
		NBList(String.localized("Deb / Dylib Converter")) {
			Section {
				_header
					.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
					.listRowBackground(Color.clear)
					.settingsAnchor(String.localized("Deb / Dylib Converter"))
			}

			Section {
				Button {
					_pickSource()
				} label: {
					Label(
						_source == nil
							? String.localized("Choose a .deb or .dylib File")
							: String.localized("Choose a Different File"),
						systemImage: "doc.badge.plus"
					)
				}
				.disabled(_isConverting)

				if let source = _source {
					_fileRow(source)
					if !_isDeb {
						Button {
							_pickPlist()
						} label: {
							Label(
								_companionPlist == nil
									? String.localized("Add Filter Plist (Optional)")
									: String.localized("Filter Plist: %@", arguments: _companionPlist?.lastPathComponent ?? ""),
								systemImage: "list.bullet.rectangle"
							)
						}
						.disabled(_isConverting)
					}
				}
			} footer: {
				Text(verbatim: .localized("A .deb converts to the .dylib inside it, with its filter plist. A .dylib converts to a real rootless .deb package. Everything happens on this device."))
			}

			if let _source, !_isDeb {
				Section(String.localized("Package")) {
					TextField(String.localized("Name"), text: $_name)
						.autocorrectionDisabled()
					TextField(String.localized("Version"), text: $_version)
						.autocorrectionDisabled()
						.keyboardType(.numbersAndPunctuation)
				}
			}

			if _source != nil {
				Section {
					Button {
						_convert()
					} label: {
						HStack(spacing: 10) {
							if _isConverting {
								ProgressView()
							} else {
								Image(systemName: "arrow.triangle.2.circlepath")
							}
							Text(_isConverting
								? String.localized("Converting…")
								: (_isDeb
									? String.localized("Convert to Dylib")
									: String.localized("Convert to Deb")))
								.font(.wasm(.body).weight(.semibold))
							Spacer()
						}
						.padding(.vertical, 4)
						.contentShape(Rectangle())
					}
					.disabled(_isConverting)
				}
			}

			if let _error {
				Section {
					Label(_error, systemImage: "exclamationmark.triangle")
						.foregroundStyle(.red)
						.font(.wasm(.subheadline))
				}
			}

			if !_results.isEmpty {
				Section(String.localized("Result")) {
					ForEach(_results, id: \.self) { _fileRow($0) }

					if let metadata = _metadata {
						if let name = metadata.name {
							_metaRow(String.localized("Name"), name)
						}
						if let version = metadata.version {
							_metaRow(String.localized("Version"), version)
						}
						if let architecture = metadata.architecture {
							_metaRow(String.localized("Architecture"), architecture)
						}
					}

					Button {
						DocumentPicker.export(_results)
					} label: {
						Label(String.localized("Save to Files"), systemImage: "folder")
					}

					ShareLink(items: _results) {
						Label(String.localized("Share"), systemImage: "square.and.arrow.up")
					}

					Button {
						_saveToTweaks()
					} label: {
						Label(
							_savedToTweaks
								? String.localized("Saved to Tweaks")
								: String.localized("Save to Saved Tweaks"),
							systemImage: _savedToTweaks ? "checkmark.circle" : "wrench.and.screwdriver"
						)
					}
					.disabled(_savedToTweaks)
				}
			}
		}
	}

	// MARK: - Pieces

	private var _header: some View {
		HStack(spacing: 14) {
			Image(systemName: "arrow.triangle.2.circlepath")
				.font(.wasm(size: 26, weight: .semibold))
				.foregroundStyle(.teal)
				.frame(width: 56, height: 56)
				.wasmGlassButton(corner: 18)
			VStack(alignment: .leading, spacing: 3) {
				HStack(spacing: 8) {
					Text(verbatim: ".deb ⇄ .dylib")
						.font(.wasm(.title3).weight(.bold))
					NewTag(setting: "converter.debDylib")
				}
				Text(verbatim: .localized("Real conversion, both ways, on-device."))
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
			}
			Spacer()
		}
		.padding(14)
		.wasmGlassSurface(corner: 24)
	}

	private func _fileRow(_ url: URL) -> some View {
		HStack(spacing: 12) {
			Image(systemName: url.pathExtension.lowercased() == "deb" ? "shippingbox" : "puzzlepiece.extension")
				.font(.wasm(size: 17, weight: .medium))
				.foregroundStyle(url.pathExtension.lowercased() == "deb" ? Color.orange : Color.teal)
				.frame(width: 36, height: 36)
				.wasmGlassButton(corner: 11)
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: url.lastPathComponent)
					.font(.wasm(.subheadline).weight(.medium))
					.lineLimit(2)
				Text(verbatim: _sizeText(url))
					.font(.wasm(.caption))
					.foregroundStyle(.secondary)
			}
			Spacer()
		}
		.padding(.vertical, 2)
	}

	private func _metaRow(_ title: String, _ value: String) -> some View {
		HStack {
			Text(verbatim: title)
				.foregroundStyle(.secondary)
			Spacer()
			Text(verbatim: value)
		}
		.font(.wasm(.subheadline))
	}

	private func _sizeText(_ url: URL) -> String {
		let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
		return Int64(bytes).formattedFileSize
	}

	// MARK: - Actions

	private func _pickSource() {
		DocumentPicker.open([.deb, .dylib], folder: .tweaks) { urls in
			guard let url = urls.first else { return }
			_source = url
			_companionPlist = nil
			_results = []
			_metadata = nil
			_error = nil
			_savedToTweaks = false
			_name = url.deletingPathExtension().lastPathComponent
			_version = "1.0"
		}
	}

	private func _pickPlist() {
		DocumentPicker.open([.plist], folder: .tweaks) { urls in
			_companionPlist = urls.first
		}
	}

	private func _convert() {
		guard let source = _source, !_isConverting else { return }
		let isDeb = _isDeb
		let plist = _companionPlist
		let name = _name
		let version = _version.isEmpty ? "1.0" : _version
		_isConverting = true
		_error = nil
		_results = []
		_metadata = nil
		_savedToTweaks = false

		Task.detached(priority: .userInitiated) {
			let outDir = FileManager.default.uniqueTemporaryDirectory("DebDylibConvert")
			do {
				try FileManager.default.createDirectoryIfNeeded(at: outDir)
				let files: [URL]
				var metadata: DebMetadata?
				if isDeb {
					let result = try await TweakConverter.dylibs(fromDeb: source, into: outDir)
					files = result.files
					metadata = result.metadata
				} else {
					files = [try TweakConverter.deb(
						fromDylib: source,
						companionPlist: plist,
						name: name,
						version: version,
						into: outDir
					)]
				}
				await MainActor.run {
					_results = files
					_metadata = metadata
					_isConverting = false
					Toast.success(
						String.localized("Converted %@",
										 arguments: source.lastPathComponent),
						systemImage: "arrow.triangle.2.circlepath"
					)
				}
			} catch {
				await MainActor.run {
					_error = error.localizedDescription
					_isConverting = false
					Toast.error(error.localizedDescription, duration: .long)
				}
			}
		}
	}

	private func _saveToTweaks() {
		guard !_results.isEmpty else { return }
		let name = _metadata?.name
			?? _source?.deletingPathExtension().lastPathComponent
			?? String.localized("Converted Tweak")
		let label = _metadata?.version ?? _version
		if TweakManager.shared.addTweak(name: name, fromFiles: _results, versionLabel: label) != nil {
			_savedToTweaks = true
			Toast.success(
				String.localized("Added to Saved Tweaks"),
				systemImage: "wrench.and.screwdriver"
			)
		} else {
			Toast.error(String.localized("Couldn't save the converted tweak"), duration: .long)
		}
	}
}
