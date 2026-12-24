//
//  Storage+ProvisionIdentifier.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

extension Storage {
	/// The bundle identifier `certificate`'s profile wants for an app, nil when any will do
	func provisionIdentifier(for certificate: CertificatePair?, app identifier: String?) -> String? {
		guard
			let certificate,
			let entitlements = getProvisionFileDecoded(for: certificate)?.Entitlements,
			let applicationIdentifier = entitlements["application-identifier"]?.value as? String
		else { return nil }

		return Self.matching(applicationIdentifier.drop { $0 != "." }.dropFirst(), identifier: identifier)
	}

	/// `com.example.*` keeps the app's own identifier behind the prefix
	static func matching(_ pattern: Substring, identifier: String?) -> String? {
		guard pattern.hasSuffix("*") else { return pattern.isEmpty ? nil : String(pattern) }

		let prefix = pattern.dropLast()
		guard !prefix.isEmpty, let identifier, !identifier.hasPrefix(prefix) else { return nil }
		return prefix + identifier
	}
}
