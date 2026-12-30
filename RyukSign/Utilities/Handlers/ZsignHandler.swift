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
	var hadError: Error?
	
	private var _appUrl: URL
	private var _options: Options
	private var _certificate: CertificatePair?
	private var _isSelfBundle: Bool

	init(
		appUrl: URL,
		options: Options = OptionsManager.shared.options,
		cert: CertificatePair? = nil,
		isSelfBundle: Bool = false
	) {
		self._appUrl = appUrl
		self._options = options
		self._certificate = cert
		self._isSelfBundle = isSelfBundle
	}

	func disinject() async throws {
		// Self-update: the remove-dylibs list is a global signing
		// option for other apps. Never strip load commands from
		// WasmSign's own bundle.
		guard !_isSelfBundle else { return }
		// This runs after injection, so a bundled fix the user just
		// enabled must not be stripped again because its load path
		// is still sitting in the "remove dylibs" list from an
		// earlier sign. When the option is off, removal proceeds.
		let files = _options.disInjectionFiles.filter { path in
			let name = (path as NSString).lastPathComponent
			if _options.fixFilePicker, _isBundledCopy(name, of: "FilePickerFix.dylib") { return false }
			if _options.blockSandboxEscape, _isBundledCopy(name, of: "SandboxEscapeBlock.dylib") { return false }
			return true
		}
		guard !files.isEmpty else {
			return
		}

		SigningLog.shared.info(String.localized("Removing injected dylibs"))

		let bundle = Bundle(url: _appUrl)
		let execPath = _appUrl.appendingPathComponent(bundle?.exec ?? "").relativePath

		if !Zsign.removeDylibs(appExecutable: execPath, using: files) {
			throw SigningFileHandlerError.disinjectFailed
		}
	}

	private func _isBundledCopy(_ name: String, of bundled: String) -> Bool {
		if name == bundled { return true }
		let base = (bundled as NSString).deletingPathExtension
		guard name.hasPrefix(base + "-"), (name as NSString).pathExtension == (bundled as NSString).pathExtension else {
			return false
		}
		let suffix = (name as NSString).deletingPathExtension.dropFirst(base.count + 1)
		return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
	}
	
	func sign() async throws {
		guard let cert = _certificate else {
			throw SigningFileHandlerError.missingCertifcate
		}

		StdoutCapture.shared.start { SigningLog.shared.info($0) }
		defer { StdoutCapture.shared.stop() }

		let _ = Zsign.sign(
			appPath: _appUrl.relativePath,
			provisionPath: Storage.shared.getFile(.provision, from: cert)?.path ?? "",
			p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
			p12Password: cert.password ?? "",
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			removeProvision: _options.removeProvisioning,
			completion: { success in
				if !success {
					self.hadError = SigningFileHandlerError.signFailed
				}
			}
		)
	}
	
	func adhocSign() async throws {
		StdoutCapture.shared.start { SigningLog.shared.info($0) }
		defer { StdoutCapture.shared.stop() }

		let _ = Zsign.sign(
			appPath: _appUrl.relativePath,
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			adhoc: true,
			removeProvision: _options.removeProvisioning,
			completion: { success in
				if !success {
					self.hadError = SigningFileHandlerError.signFailed
				}
			}
		)
	}
}
