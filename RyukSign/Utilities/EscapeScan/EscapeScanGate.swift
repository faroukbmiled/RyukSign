//
//  EscapeScanGate.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

enum EscapeScanSettings {
	static let scopeKey = "Feather.escapeScanScope"
	static let rawSyscallsKey = "Feather.escapeScanRawSyscalls"
	static let actionKey = "Feather.escapeScanAction"

	enum Action: String, CaseIterable, LocalizedDescribable {
		case ask, log

		var localizedDescription: String {
			switch self {
			case .ask: .localized("Ask Before Signing")
			case .log: .localized("Log Only")
			}
		}
	}

	static var scope: EscapeScanner.Scope {
		UserDefaults.standard.string(forKey: scopeKey).flatMap(EscapeScanner.Scope.init) ?? .all
	}

	static var rawSyscalls: Bool {
		UserDefaults.standard.object(forKey: rawSyscallsKey) as? Bool ?? true
	}

	static var action: Action {
		UserDefaults.standard.string(forKey: actionKey).flatMap(Action.init) ?? .ask
	}
}

enum EscapeScanGate {
	enum Review {
		case ask
		/// For queues, holds the app back instead of asking
		case hold
	}

	struct Cancelled: LocalizedError {
		var errorDescription: String? { .localized("Signing cancelled after the escape scan") }
	}

	struct Held: LocalizedError {
		let report: EscapeReport
		var errorDescription: String? { .localized("Held for review, it contains code that can be used for sandbox escapes") }
	}

	static func review(_ appURL: URL, appName: String, bundleIdentifier: String? = nil, review: Review) async throws {
		let log = SigningLog.shared
		if EscapeTrustedApps.isTrusted(bundleIdentifier: bundleIdentifier) {
			log.info(String.localized("Trusted app, skipping the escape scan warning"), category: "scan")
			return
		}
		log.info(String.localized("Scanning for sandbox escape code"), category: "scan")

		let scope = EscapeScanSettings.scope
		let rawSyscalls = EscapeScanSettings.rawSyscalls
		let trusted = await EscapeTrust.fingerprints()
		let report = try await Task.detached(priority: .userInitiated) {
			try EscapeScanner.scan([.init(url: appURL, label: "")], scope: scope, rawSyscalls: rawSyscalls, trusted: trusted)
		}.value

		if !report.isClean {
			log.error(String.localized("Found code that can be used for sandbox escapes"), category: "scan")
		}
		for binary in report.flagged {
			for finding in binary.findings {
				log.info("\(binary.path): \(finding.rule.title) (\(finding.details.joined(separator: "; ")))", category: "scan")
			}
		}
		for binary in report.encrypted {
			log.info(String.localized("%@ is encrypted and was only partly scanned", arguments: binary.path), category: "scan")
		}

		guard !report.isClean else {
			log.success(String.localized("No escape code found in %lld binaries", arguments: report.scanned), category: "scan")
			return
		}
		guard EscapeScanSettings.action == .ask else { return }
		switch review {
		case .ask:
			guard await EscapeScanPresenter.confirm(report, title: appName, bundleIdentifier: bundleIdentifier) else { throw Cancelled() }
		case .hold:
			throw Held(report: report)
		}
	}
}
