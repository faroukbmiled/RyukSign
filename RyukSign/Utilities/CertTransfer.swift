//
//  CertTransfer.swift
//  RyukSign
//
//  Moving an installed app to a certificate from a DIFFERENT team:
//  iOS refuses to install over the same bundle ID when the signing team
//  changes (installd rejects it; the OTA path surfaces only a generic
//  failure). There is no supported way around that from inside another
//  app: the old app's sandbox is inaccessible, so its data cannot be
//  backed up or migrated automatically, and no bundle-ID trick moves
//  data between containers.
//
//  The two routes that actually work:
//  1. Install as a copy under a new bundle ID. The old app and its data
//     stay untouched; the copy starts fresh. The user can move anything
//     the app itself lets them export, then delete the old one.
//  2. Delete the old app first, then install with the same bundle ID.
//     Works, but the old app's data is lost with it.
//  Same-team re-signs are unaffected: install-over keeps data as before.
//

import Foundation

enum CertTransfer {
	/// Team ID a certificate signs with, from its provisioning profile.
	static func teamID(for cert: CertificatePair?) -> String? {
		guard let cert else { return nil }
		return Storage.shared.getProvisionFileDecoded(for: cert)?.TeamIdentifier.first
	}

	/// True when the app is installed under a different team than the
	/// target certificate, so install-over will be refused by iOS.
	/// Unknown teams never count as a mismatch (no false alarms).
	static func isTeamMismatch(identifier: String?, targetTeamID: String?) -> Bool {
		guard
			let identifier, let targetTeamID,
			let installedTeam = InstalledAppState.current(for: identifier)?.teamID
		else { return false }
		return installedTeam != targetTeamID
	}

	/// Deterministic bundle ID for the copy route: re-running the same
	/// transfer targets the same copy instead of spawning a new one.
	static func copyBundleID(for identifier: String, targetTeamID: String?) -> String {
		let suffix = (targetTeamID ?? "copy").lowercased()
		return identifier.hasSuffix("." + suffix) ? identifier : identifier + "." + suffix
	}
}
