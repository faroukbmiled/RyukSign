//
//  TweakModels.swift
//  RyukSign
//

import Foundation
import NimbleExtensions
import Zip
import OSLog

enum TweakFileType: String, Codable, Equatable {
	case dylib
	case deb
	case framework
	case bundle
	/// Goes into `PlugIns/` and is signed there, no load command
	case appex
	case other

	init(fileExtension ext: String) {
		switch ext.lowercased() {
		case "dylib": self = .dylib
		case "deb": self = .deb
		case "framework": self = .framework
		case "bundle": self = .bundle
		case "appex": self = .appex
		default: self = .other
		}
	}

	var systemImage: String {
		switch self {
		case .dylib: 		return "doc.badge.gearshape"
		case .deb: 			return "shippingbox"
		case .framework: 	return "square.stack.3d.up"
		case .bundle: 		return "cube"
		case .appex: 		return "puzzlepiece.extension.fill"
		case .other: 		return "doc"
		}
	}

	var displayName: String {
		switch self {
		case .dylib: 		return "Dylib"
		case .deb: 			return .localized("Debian Package")
		case .framework: 	return "Framework"
		case .bundle: 		return "Bundle"
		case .appex: 		return .localized("App Extension")
		case .other: 		return .localized("File")
		}
	}

	/// App extensions are placed, not injected, so they skip path/folder/targeting config.
	var isInjectable: Bool { self != .appex && self != .other }
}

enum ExtensionTargeting: Codable, Equatable {
	case mainOnly
	case all
	/// Main binary + only the named extensions (appex bundle names).
	case selected([String])
}

/// Without `useCustom` the global inject path and folder apply
struct TweakInjectConfig: Codable, Equatable {
	var useCustom: Bool
	var injectPath: Options.InjectPath?
	var injectFolder: Options.InjectFolder?
	var targeting: ExtensionTargeting
	var frameworks: [String] = []
	var skipsMainApp = false

	static let `default` = TweakInjectConfig(
		useCustom: false,
		injectPath: nil,
		injectFolder: nil,
		targeting: .mainOnly
	)

	// Pickers show these when unset, so resolution must match.
	static let defaultPath: Options.InjectPath = .executable_path
	static let defaultFolder: Options.InjectFolder = .frameworks

	var hasOtherTargets: Bool { targeting != .mainOnly && targeting != .selected([]) || !frameworks.isEmpty }
	/// Something always has to load it
	var loadsInMainApp: Bool { !skipsMainApp || !hasOtherTargets }

	var targetSummary: String {
		func names(_ items: [String], _ count: String) -> String? {
			items.count > 1 ? .localized(count, arguments: items.count) : items.first.map { ($0 as NSString).deletingPathExtension }
		}

		var parts: [String?] = [loadsInMainApp ? .localized("Main App") : nil]
		switch targeting {
		case .mainOnly: break
		case .all: parts.append(.localized("All Extensions"))
		case .selected(let extensions): parts.append(names(extensions, "%lld Extensions"))
		}
		parts.append(names(frameworks, "%lld Frameworks"))
		return parts.compactMap { $0 }.joined(separator: " + ")
	}

	var customPath: Options.InjectPath { injectPath ?? Self.defaultPath }
	var customFolder: Options.InjectFolder { injectFolder ?? Self.defaultFolder }

	func resolvedPath(global: Options.InjectPath) -> Options.InjectPath {
		useCustom ? customPath : global
	}

	func resolvedFolder(global: Options.InjectFolder) -> Options.InjectFolder {
		useCustom ? customFolder : global
	}
}

/// Only sorts the library
struct TweakFolder: Codable, Identifiable, Equatable {
	var id: UUID
	var name: String
	var dateAdded: Date

	init(id: UUID = UUID(), name: String, dateAdded: Date = Date()) {
		self.id = id
		self.name = name
		self.dateAdded = dateAdded
	}
}

/// One file of a tweak version, each with its own injection config
struct TweakComponent: Codable, Identifiable, Equatable {
	var id: UUID
	var fileName: String
	var fileType: TweakFileType
	var fileSize: Int64
	var isEnabled: Bool
	/// nil inherits the tweak's `config`
	var config: TweakInjectConfig?

	init(
		id: UUID = UUID(),
		fileName: String,
		fileType: TweakFileType,
		fileSize: Int64,
		isEnabled: Bool = true,
		config: TweakInjectConfig? = nil
	) {
		self.id = id
		self.fileName = fileName
		self.fileType = fileType
		self.fileSize = fileSize
		self.isEnabled = isEnabled
		self.config = config
	}
}

struct TweakVersion: Codable, Identifiable, Equatable {
	var id: UUID
	var label: String
	var dateAdded: Date
	/// Always at least one.
	var components: [TweakComponent]

	init(
		id: UUID = UUID(),
		label: String,
		dateAdded: Date = Date(),
		components: [TweakComponent]
	) {
		self.id = id
		self.label = label
		self.dateAdded = dateAdded
		self.components = components
	}

	// MARK: Derived

	var primaryComponent: TweakComponent? { components.first }
	var fileType: TweakFileType { primaryComponent?.fileType ?? .other }
	var fileSize: Int64 { components.reduce(0) { $0 + $1.fileSize } }
	var enabledComponents: [TweakComponent] { components.filter { $0.isEnabled } }
	var displaySummary: String {
		switch components.count {
		case 0: 	return ""
		case 1: 	return components[0].fileName
		default: 	return String.localized("%lld files", arguments: components.count)
		}
	}

	// MARK: Migration

	// Older libraries stored one file per version
	enum CodingKeys: String, CodingKey {
		case id, label, dateAdded, components
		case fileName, fileType, fileSize // legacy single-file
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
		self.dateAdded = try c.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()

		if let comps = try c.decodeIfPresent([TweakComponent].self, forKey: .components) {
			self.components = comps
		} else if
			let fileName = try c.decodeIfPresent(String.self, forKey: .fileName),
			let fileType = try c.decodeIfPresent(TweakFileType.self, forKey: .fileType)
		{
			let fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
			self.components = [TweakComponent(fileName: fileName, fileType: fileType, fileSize: fileSize)]
		} else {
			self.components = []
		}
	}

	func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(id, forKey: .id)
		try c.encode(label, forKey: .label)
		try c.encode(dateAdded, forKey: .dateAdded)
		try c.encode(components, forKey: .components)
	}
}

struct ManagedTweak: Codable, Identifiable, Equatable {
	var id: UUID
	var name: String
	var notes: String?
	var dateAdded: Date
	var isEnabled: Bool
	var versions: [TweakVersion]
	/// `nil` resolves to the most recently added version.
	var selectedVersionId: UUID?
	var injectByDefault: Bool
	/// Allow list when `injectByDefault` is off, exclusion list when it is on.
	var autoInjectBundleIds: [String]
	var config: TweakInjectConfig
	/// Optional so older libraries still decode
	var folderId: UUID?

	init(
		id: UUID = UUID(),
		name: String,
		notes: String? = nil,
		dateAdded: Date = Date(),
		isEnabled: Bool = true,
		versions: [TweakVersion] = [],
		selectedVersionId: UUID? = nil,
		injectByDefault: Bool = false,
		autoInjectBundleIds: [String] = [],
		config: TweakInjectConfig = .default,
		folderId: UUID? = nil
	) {
		self.id = id
		self.name = name
		self.notes = notes
		self.dateAdded = dateAdded
		self.isEnabled = isEnabled
		self.versions = versions
		self.selectedVersionId = selectedVersionId
		self.injectByDefault = injectByDefault
		self.autoInjectBundleIds = autoInjectBundleIds
		self.config = config
		self.folderId = folderId
	}

	var activeVersion: TweakVersion? {
		if
			let selectedVersionId,
			let match = versions.first(where: { $0.id == selectedVersionId })
		{
			return match
		}
		return versions.sorted { $0.dateAdded > $1.dateAdded }.first
	}

	var hasAutoRule: Bool {
		injectByDefault || !autoInjectBundleIds.isEmpty
	}

	func autoInjects(into bundleId: String?) -> Bool {
		guard let bundleId else { return injectByDefault }
		let listed = autoInjectBundleIds.contains { $0.caseInsensitiveCompare(bundleId) == .orderedSame }
		return injectByDefault ? !listed : listed
	}
}

/// One resolved file inside a sign-time injection, with its effective config.
struct TweakInjectionFile: Codable, Equatable, Identifiable {
	var id: UUID
	var fileURL: URL
	var fileName: String
	var fileType: TweakFileType
	var enabled: Bool
	var config: TweakInjectConfig

	init(
		id: UUID = UUID(),
		fileURL: URL,
		fileName: String,
		fileType: TweakFileType,
		enabled: Bool = true,
		config: TweakInjectConfig
	) {
		self.id = id
		self.fileURL = fileURL
		self.fileName = fileName
		self.fileType = fileType
		self.enabled = enabled
		self.config = config
	}
}

/// A tweak and its files for one signing run
struct TweakInjectionSpec: Codable, Equatable, Identifiable {
	var id: UUID
	var displayName: String
	var enabled: Bool
	var isManaged: Bool
	var files: [TweakInjectionFile]

	init(
		id: UUID = UUID(),
		displayName: String,
		enabled: Bool = true,
		isManaged: Bool,
		files: [TweakInjectionFile]
	) {
		self.id = id
		self.displayName = displayName
		self.enabled = enabled
		self.isManaged = isManaged
		self.files = files
	}

	// Old values had a single file, they still have to decode
	enum CodingKeys: String, CodingKey {
		case id, displayName, enabled, isManaged, files
		case fileURL, config // legacy single-file
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
		self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
		self.isManaged = try c.decodeIfPresent(Bool.self, forKey: .isManaged) ?? true

		if let files = try c.decodeIfPresent([TweakInjectionFile].self, forKey: .files) {
			self.files = files
		} else if
			let url = try c.decodeIfPresent(URL.self, forKey: .fileURL),
			let config = try c.decodeIfPresent(TweakInjectConfig.self, forKey: .config)
		{
			self.files = [TweakInjectionFile(
				fileURL: url,
				fileName: url.lastPathComponent,
				fileType: TweakFileType(fileExtension: url.pathExtension),
				enabled: true,
				config: config
			)]
		} else {
			self.files = []
		}
	}

	func encode(to encoder: Encoder) throws {
		var c = encoder.container(keyedBy: CodingKeys.self)
		try c.encode(id, forKey: .id)
		try c.encode(displayName, forKey: .displayName)
		try c.encode(enabled, forKey: .enabled)
		try c.encode(isManaged, forKey: .isManaged)
		try c.encode(files, forKey: .files)
	}

	var enabledFiles: [TweakInjectionFile] { files.filter { $0.enabled } }
}

// MARK: - Tolerant decoding
// A field missing from older saved data defaults on its own instead of dropping the record.

extension TweakFolder {
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
		dateAdded = try c.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
	}
}

extension TweakInjectConfig {
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		useCustom = try c.decodeIfPresent(Bool.self, forKey: .useCustom) ?? false
		injectPath = try c.decodeIfPresent(Options.InjectPath.self, forKey: .injectPath)
		injectFolder = try c.decodeIfPresent(Options.InjectFolder.self, forKey: .injectFolder)
		targeting = try c.decodeIfPresent(ExtensionTargeting.self, forKey: .targeting) ?? .mainOnly
		frameworks = try c.decodeIfPresent([String].self, forKey: .frameworks) ?? []
		skipsMainApp = try c.decodeIfPresent(Bool.self, forKey: .skipsMainApp) ?? false
	}
}

extension TweakComponent {
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
		fileType = try c.decodeIfPresent(TweakFileType.self, forKey: .fileType) ?? .other
		fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
		isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
		config = try c.decodeIfPresent(TweakInjectConfig.self, forKey: .config)
	}
}

extension TweakInjectionFile {
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		fileURL = try c.decode(URL.self, forKey: .fileURL)
		fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? fileURL.lastPathComponent
		fileType = try c.decodeIfPresent(TweakFileType.self, forKey: .fileType) ?? TweakFileType(fileExtension: fileURL.pathExtension)
		enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
		config = try c.decodeIfPresent(TweakInjectConfig.self, forKey: .config) ?? .default
	}
}

extension ManagedTweak {
	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
		notes = try c.decodeIfPresent(String.self, forKey: .notes)
		dateAdded = try c.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
		isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
		versions = try c.decodeIfPresent([TweakVersion].self, forKey: .versions) ?? []
		selectedVersionId = try c.decodeIfPresent(UUID.self, forKey: .selectedVersionId)
		injectByDefault = try c.decodeIfPresent(Bool.self, forKey: .injectByDefault) ?? false
		autoInjectBundleIds = try c.decodeIfPresent([String].self, forKey: .autoInjectBundleIds) ?? []
		config = try c.decodeIfPresent(TweakInjectConfig.self, forKey: .config) ?? .default
		folderId = try c.decodeIfPresent(UUID.self, forKey: .folderId)
	}
}

// MARK: - Model extension: sorting
extension ManagedTweak: SortableItem {
	var sortName: String { name }
	var sortDate: Date { dateAdded }
	var sortSize: Int64 { activeVersion?.fileSize ?? 0 }
}
