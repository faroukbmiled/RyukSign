//
//  CertificateHealth.swift
//  RyukSign
//

import SwiftUI
import NimbleViews
import Zsign

struct CertificateHealthResult {
	enum Verdict { case healthy, warning, problem }

	let verdict: Verdict
	let expiryText: String
	let daysLeft: Int?
	let revokedText: String
	let isRevoked: Bool
	let teamText: String
	let entitlementsText: String
	let filesText: String
}

enum CertificateHealth {
	static func check(_ cert: CertificatePair) async -> CertificateHealthResult {
		let decoded = Storage.shared.getProvisionFileDecoded(for: cert)
		let expiration = decoded?.ExpirationDate ?? cert.expiration
		let daysLeft = expiration.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 }
		let expired = (daysLeft ?? -1) < 0

		let provision = Storage.shared.getFile(.provision, from: cert)
		let p12 = Storage.shared.getFile(.certificate, from: cert)
		let filesOK = provision != nil && p12 != nil

		// Live revocation (OCSP) check through Zsign; status 1 = revoked.
		let status = await _revocationStatus(provision: provision, p12: p12, password: cert.password ?? "")
		let revoked = cert.revoked || status == 1
		if status == 1, !cert.revoked {
			await MainActor.run {
				cert.revoked = true
				Storage.shared.saveContext()
			}
		}

		let entitlements = decoded?.Entitlements ?? [:]
		var entitlementParts = [String(format: .localized("%d entitlements"), entitlements.count)]
		if let appID = entitlements["application-identifier"]?.value as? String {
			entitlementParts.append(appID)
		}
		if let aps = entitlements["aps-environment"]?.value as? String {
			entitlementParts.append("aps: \(aps)")
		}
		if let debug = entitlements["get-task-allow"]?.value as? Bool {
			entitlementParts.append(debug ? String.localized("debug allowed") : String.localized("debug not allowed"))
		}

		let team = [decoded?.TeamName, decoded?.TeamIdentifier.first]
			.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

		let verdict: CertificateHealthResult.Verdict =
			(revoked || expired || !filesOK || decoded == nil) ? .problem
			: ((daysLeft ?? 0) <= 7 || status == nil) ? .warning
			: .healthy

		return CertificateHealthResult(
			verdict: verdict,
			expiryText: expiration.map { $0.expirationInfo().formatted } ?? String.localized("Unknown"),
			daysLeft: daysLeft,
			revokedText: revoked ? String.localized("Revoked")
				: status == nil ? String.localized("Couldn't verify (no connection?)")
				: String.localized("Not revoked"),
			isRevoked: revoked,
			teamText: team.isEmpty ? String.localized("Unknown") : team,
			entitlementsText: entitlementParts.joined(separator: "\n"),
			filesText: filesOK ? String.localized("Certificate + profile present")
				: String.localized("Missing certificate or profile file")
		)
	}

	private static func _revocationStatus(provision: URL?, p12: URL?, password: String) async -> Int? {
		guard let provision, let p12 else { return nil }
		return await withCheckedContinuation { continuation in
			let box = _OnceBox(continuation)
			Zsign.checkRevokage(
				provisionPath: provision.path,
				p12Path: p12.path,
				p12Password: password
			) { (status, _, _) in
				box.resume(Int(status))
			}
			DispatchQueue.global().asyncAfter(deadline: .now() + 20) { box.resume(nil) }
		}
	}

	private final class _OnceBox: @unchecked Sendable {
		private let _lock = NSLock()
		private var _continuation: CheckedContinuation<Int?, Never>?

		init(_ continuation: CheckedContinuation<Int?, Never>) { _continuation = continuation }

		func resume(_ value: Int?) {
			_lock.lock()
			let continuation = _continuation
			_continuation = nil
			_lock.unlock()
			continuation?.resume(returning: value)
		}
	}
}

struct CertificateHealthView: View {
	@Environment(\.dismiss) private var _dismiss
	@State private var _result: CertificateHealthResult?
	@State private var _checking = false

	let cert: CertificatePair

	var body: some View {
		NavigationStack {
			Form {
				if let result = _result {
					Section {
						HStack(spacing: 12) {
							Image(systemName: _icon(result.verdict))
								.font(.wasm(.title))
								.foregroundStyle(_color(result.verdict))
							VStack(alignment: .leading, spacing: 2) {
								Text(_title(result.verdict)).font(.wasm(.headline))
								Text(cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name ?? "")
									.font(.wasm(.subheadline)).foregroundStyle(.secondary)
							}
						}
					}
					Section {
						LabeledContent(String.localized("Expires"), value: result.expiryText)
						if let days = result.daysLeft {
							LabeledContent(String.localized("Days Left"), value: "\(max(0, days))")
						}
						LabeledContent(String.localized("Revocation (OCSP)"), value: result.revokedText)
							.foregroundStyle(result.isRevoked ? .red : .primary)
					} header: { Text(verbatim: .localized("Validity")) }
					Section {
						Text(result.teamText)
					} header: { Text(verbatim: .localized("Team")) }
					Section {
						Text(result.entitlementsText)
					} header: { Text(verbatim: .localized("Entitlements")) }
					Section {
						Text(result.filesText)
					} header: { Text(verbatim: .localized("Files")) }
					Section {
						Button(String.localized("Check Again"), systemImage: "arrow.clockwise") { _run() }
							.disabled(_checking)
					}
				} else {
					Section {
						HStack(spacing: 12) {
							ProgressView()
							Text(verbatim: .localized("Checking certificate health…"))
						}
					}
				}
			}
			.navigationTitle(String.localized("Certificate Health"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(String.localized("Done")) { _dismiss() }
				}
			}
		}
		.task { _run() }
	}

	private func _run() {
		guard !_checking else { return }
		_checking = true
		Task {
			_result = await CertificateHealth.check(cert)
			_checking = false
		}
	}

	private func _icon(_ verdict: CertificateHealthResult.Verdict) -> String {
		switch verdict {
		case .healthy: "checkmark.seal.fill"
		case .warning: "exclamationmark.triangle.fill"
		case .problem: "xmark.seal.fill"
		}
	}

	private func _color(_ verdict: CertificateHealthResult.Verdict) -> Color {
		switch verdict {
		case .healthy: .green
		case .warning: .orange
		case .problem: .red
		}
	}

	private func _title(_ verdict: CertificateHealthResult.Verdict) -> String {
		switch verdict {
		case .healthy: .localized("Healthy")
		case .warning: .localized("Needs Attention")
		case .problem: .localized("Problem Found")
		}
	}
}
