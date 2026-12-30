//
//  ProvisioningProfile.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

struct ProvisioningProfile: Identifiable {
	enum Failure: LocalizedError {
		case unreadable, otherCertificate, duplicate

		var errorDescription: String? {
			switch self {
			case .unreadable: .localized("Couldn't read this profile.")
			case .otherCertificate: .localized("This profile belongs to another certificate.")
			case .duplicate: .localized("This profile is already added.")
			}
		}
	}

	let url: URL
	let certificate: Certificate

	init?(_ url: URL) {
		guard let certificate = CertificateReader(url).decoded else { return nil }
		self.url = url
		self.certificate = certificate
	}

	var id: String { certificate.UUID }
	var isExpired: Bool { certificate.ExpirationDate < Date() }
	var entitlements: [String: Any] { certificate.Entitlements?.mapValues(\.value) ?? [:] }
	private var _applicationID: [Substring] {
		(entitlements["application-identifier"] as? String)?.split(separator: ".", maxSplits: 1) ?? []
	}

	/// `com.example.app`, `com.example.*` or `*`
	var appID: String { _applicationID.last.map(String.init) ?? "" }

	/// Higher is a closer match, nil when it doesn't cover the app
	func coverage(of bundleID: String) -> Int? {
		guard appID.hasSuffix("*") else { return appID == bundleID ? .max : nil }
		return bundleID.hasPrefix(appID.dropLast()) ? appID.count : nil
	}

	func entitlements(for bundleID: String) -> [String: Any] {
		var entitlements = entitlements
		if let team = _applicationID.first { entitlements["application-identifier"] = "\(team).\(bundleID)" }
		return entitlements
	}
}

extension [ProvisioningProfile] {
	func closest(to bundleID: String) -> ProvisioningProfile? {
		compactMap { profile in profile.coverage(of: bundleID).map { (profile, $0) } }
			.max { $0.1 < $1.1 }?.0 ?? first
	}
}

// MARK: - Class extension: Profiles
extension Storage {
	private func _profilesDirectory(for cert: CertificatePair) -> URL? {
		getUuidDirectory(for: cert)?.appendingPathComponent("Profiles", isDirectory: true)
	}

	func extraProfiles(for cert: CertificatePair) -> [ProvisioningProfile] {
		guard let directory = _profilesDirectory(for: cert) else { return [] }
		return ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
			.compactMap(ProvisioningProfile.init)
			.sorted { $0.appID.localizedStandardCompare($1.appID) == .orderedAscending }
	}

	func profiles(for cert: CertificatePair) -> [ProvisioningProfile] {
		[getFile(.provision, from: cert).flatMap(ProvisioningProfile.init)].compactMap { $0 }
			+ extraProfiles(for: cert).filter { !$0.isExpired }
	}

	func addProfile(_ url: URL, to cert: CertificatePair) throws {
		guard let profile = ProvisioningProfile(url), let directory = _profilesDirectory(for: cert) else { throw ProvisioningProfile.Failure.unreadable }
		guard let main = getProvisionFileDecoded(for: cert) else { throw ProvisioningProfile.Failure.unreadable }

		let shared = Set(main.DeveloperCertificates ?? []).intersection(profile.certificate.DeveloperCertificates ?? [])
		guard main.TeamIdentifier == profile.certificate.TeamIdentifier, !shared.isEmpty else { throw ProvisioningProfile.Failure.otherCertificate }
		guard main.UUID != profile.id, !extraProfiles(for: cert).contains(where: { $0.id == profile.id }) else { throw ProvisioningProfile.Failure.duplicate }

		try FileManager.default.createDirectoryIfNeeded(at: directory)
		try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent(UUID().uuidString + ".mobileprovision"))
	}
}
