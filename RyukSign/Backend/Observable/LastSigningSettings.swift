//
//  LastSigningSettings.swift
//  RyukSign
//
//  Remembers the exact signing setup used last time for each app, keyed by
//  its original bundle identifier, so updating to a new version can reuse
//  the same certificate, bundle id, name, icon, tweaks and options.
//

import UIKit

struct LastSigningSettings: Codable {
	var options: Options
	var certificateUUID: String?
	var savedAt: Date
	/// Whether "Use same settings as last time" is on for this app.
	var enabled: Bool = true
}

final class LastSigningSettingsStore {
	static let shared = LastSigningSettingsStore()

	private let _key = "RyukSign.lastSigningSettings"
	private let _certificatesKey = "RyukSign.appCertificates"
	private var _all: [String: LastSigningSettings] = [:]
	/// Certificate last used to sign each app, kept apart from the
	/// same-settings toggle: updating must preselect it even when the
	/// user does not reuse the rest of last time's setup, and even when
	/// the app was signed outside SigningView (auto-sign, batch).
	private var _certificates: [String: String] = [:]
	private static let _iconsDirectory = URL.applicationSupportDirectory
		.appendingPathComponent("LastSigningIcons", isDirectory: true)

	private init() {
		if
			let data = UserDefaults.standard.data(forKey: _key),
			let saved = try? JSONDecoder().decode([String: LastSigningSettings].self, from: data)
		{
			_all = saved
		}
		_certificates = UserDefaults.standard.dictionary(forKey: _certificatesKey) as? [String: String] ?? [:]
	}

	/// Original identifier survives bundle-id rewriting, so a new version of
	/// the same app finds the settings saved for the previous one.
	static func key(for app: AppInfoPresentable) -> String? {
		app.originalIdentifier ?? app.identifier
	}

	/// UUID of the certificate originally used to sign this app, if known.
	func certificateUUID(for app: AppInfoPresentable) -> String? {
		guard let key = Self.key(for: app) else { return nil }
		return _certificates[key] ?? _all[key]?.certificateUUID
	}

	/// Record the certificate a successful sign actually used. A nil
	/// certificate (ad-hoc / no-cert signing) never erases the memory.
	func rememberCertificate(uuid: String?, for app: AppInfoPresentable) {
		guard let uuid, !uuid.isEmpty, let key = Self.key(for: app) else { return }
		_certificates[key] = uuid
		UserDefaults.standard.set(_certificates, forKey: _certificatesKey)
	}

	func settings(for app: AppInfoPresentable) -> LastSigningSettings? {
		guard let key = Self.key(for: app) else { return nil }
		return _all[key]
	}

	func icon(for app: AppInfoPresentable) -> UIImage? {
		guard let key = Self.key(for: app) else { return nil }
		return UIImage(contentsOfFile: _iconURL(for: key).path)
	}

	/// Snapshot after a successful sign. The app version is dropped so an
	/// update never gets signed back down to the old version number.
	func save(options: Options, certificateUUID: String?, icon: UIImage?, for app: AppInfoPresentable) {
		guard let key = Self.key(for: app) else { return }
		var snapshot = options
		snapshot.appVersion = nil
		rememberCertificate(uuid: certificateUUID, for: app)
		_all[key] = LastSigningSettings(
			options: snapshot,
			certificateUUID: certificateUUID,
			savedAt: Date(),
			enabled: _all[key]?.enabled ?? true
		)
		if let data = icon?.pngData() {
			try? FileManager.default.createDirectory(at: Self._iconsDirectory, withIntermediateDirectories: true)
			try? data.write(to: _iconURL(for: key), options: .atomic)
		} else {
			try? FileManager.default.removeItem(at: _iconURL(for: key))
		}
		_persist()
	}

	func setEnabled(_ enabled: Bool, for app: AppInfoPresentable) {
		guard let key = Self.key(for: app), _all[key] != nil else { return }
		_all[key]?.enabled = enabled
		_persist()
	}

	func forget(for app: AppInfoPresentable) {
		guard let key = Self.key(for: app) else { return }
		_all.removeValue(forKey: key)
		_certificates.removeValue(forKey: key)
		UserDefaults.standard.set(_certificates, forKey: _certificatesKey)
		try? FileManager.default.removeItem(at: _iconURL(for: key))
		_persist()
	}

	/// Saved options cleaned of references that no longer exist on device.
	func applicableOptions(from settings: LastSigningSettings) -> Options {
		var options = settings.options
		options.appVersion = nil
		options.injectionFiles = options.injectionFiles.filter {
			FileManager.default.fileExists(atPath: $0.path)
		}
		if
			let entitlements = options.appEntitlementsFile,
			!FileManager.default.fileExists(atPath: entitlements.path)
		{
			options.appEntitlementsFile = nil
		}
		return options
	}

	private func _iconURL(for key: String) -> URL {
		let safe = key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
		return Self._iconsDirectory.appendingPathComponent(String(safe) + ".png")
	}

	private func _persist() {
		guard let data = try? JSONEncoder().encode(_all) else { return }
		UserDefaults.standard.set(data, forKey: _key)
	}
}
