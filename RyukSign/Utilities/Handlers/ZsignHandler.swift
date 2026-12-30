//
//  ZsignHandler.swift
//  RyukSign
//
//  Created by samara on 17.04.2025.
//

import Foundation
import Zsign
import UIKit

final class ZsignHandler {
	private var _appUrl: URL
	private var _options: Options
	private var _certificate: CertificatePair?
	private let _profile: ProvisioningProfile?
	private let _extensionProfiles: [String: (provision: String, entitlements: String)]
	
	init(
		appUrl: URL,
		options: Options = OptionsManager.shared.options,
		cert: CertificatePair? = nil,
		profile: ProvisioningProfile? = nil,
		extensionProfiles: [String: (provision: String, entitlements: String)] = [:]
	) {
		self._appUrl = appUrl
		self._options = options
		self._certificate = cert
		self._profile = profile
		self._extensionProfiles = extensionProfiles
	}
	
	func disinject() async throws {
		guard !_options.disInjectionFiles.isEmpty else {
			return
		}
		
		SigningLog.shared.info(.localized("Removing injected dylibs"))

		let bundle = Bundle(url: _appUrl)
		let execPath = _appUrl.appendingPathComponent(bundle?.exec ?? "").relativePath

		if !Zsign.removeDylibs(appExecutable: execPath, using: _options.disInjectionFiles) {
			throw SigningFileHandlerError.disinjectFailed
		}
	}
	
	func sign() async throws {
		guard let cert = _certificate else {
			throw SigningFileHandlerError.missingCertifcate
		}

		StdoutCapture.shared.start { SigningLog.shared.info($0) }
		defer { StdoutCapture.shared.stop() }

		let mainProfile = Storage.shared.getFile(.provision, from: cert)
		let provision = _profile?.url ?? mainProfile
		let isSigned = Zsign.sign(
			appPath: _appUrl.relativePath,
			provisionPath: provision?.path ?? "",
			p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
			p12Password: cert.password ?? "",
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			profiles: _extensionProfiles,
			// The device only knows the main one already
			removeProvision: _options.removeProvisioning && provision?.lastPathComponent == mainProfile?.lastPathComponent,
			completion: { _ in }
		)
		guard isSigned else { throw SigningFileHandlerError.signFailed }
	}
}
