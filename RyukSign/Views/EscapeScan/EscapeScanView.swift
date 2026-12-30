//
//  EscapeScanView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

@MainActor
final class EscapeScanModel: ObservableObject {
	enum State {
		case scanning(EscapeScanner.Progress?)
		case done(EscapeReport)
		case failed(String)
	}

	@Published private(set) var state: State
	private var _job: (@Sendable () async throws -> EscapeReport)?
	private var _task: Task<Void, Never>?

	init(report: EscapeReport) {
		state = .done(report)
	}

	/// Idle until `start()` so building the view is free
	init(scope: EscapeScanner.Scope, workDir: URL, targets: @escaping @Sendable () async throws -> [EscapeScanner.Target]) {
		state = .scanning(nil)
		let rawSyscalls = EscapeScanSettings.rawSyscalls
		_job = { [weak self] in
			defer { try? FileManager.default.removeItem(at: workDir) }
			let trusted = await EscapeTrust.fingerprints()
			return try EscapeScanner.scan(try await targets(), scope: scope, rawSyscalls: rawSyscalls, trusted: trusted) { progress in
				Task { @MainActor in self?._update(progress) }
			}
		}
	}

	func start() {
		guard let job = _job, _task == nil else { return }
		_task = Task.detached(priority: .userInitiated) { [weak self] in
			do {
				let report = try await job()
				await MainActor.run { self?.state = .done(report) }
			} catch is CancellationError {
			} catch {
				await MainActor.run { self?.state = .failed(error.localizedDescription) }
			}
		}
	}

	private func _update(_ progress: EscapeScanner.Progress) {
		if case .scanning = state { state = .scanning(progress) }
	}

	func allow(_ binary: EscapeBinaryReport) {
		EscapeAllowList.shared.allow(binary)
		guard case .done(var report) = state else { return }
		report.markAllowed(binary)
		state = .done(report)
	}

	func cancel() {
		_task?.cancel()
	}
}

struct EscapeScanView: View {
	@Environment(\.dismiss) private var _dismiss
	@StateObject var model: EscapeScanModel
	let title: String
	var isPushed = false
	/// Set when gating a sign, `true` signs anyway
	var decide: ((Bool) -> Void)?

	@State private var _allowing: EscapeBinaryReport?

	var body: some View {
		NBList(title, displayMode: .inline) {
			switch model.state {
			case .scanning(let progress): _scanning(progress)
			case .done(let report): _results(report)
			case .failed(let message):
				Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
			}
		}
		.toolbar { _toolbar }
		.interactiveDismissDisabled(decide != nil)
		.onAppear { model.start() }
		.onDisappear {
			model.cancel()
			decide?(false)
		}
		.alert(
			String.localized("Allow %@?", arguments: _allowing?.name ?? ""),
			isPresented: Binding(get: { _allowing != nil }, set: { if !$0 { _allowing = nil } }),
			presenting: _allowing
		) { binary in
			Button(.localized("Allow")) { model.allow(binary) }
			Button(.localized("Cancel"), role: .cancel) {}
		} message: { _ in
			Text(.localized("It won't be flagged again. Only this exact file is allowed, so a fake with the same name is still scanned."))
		}
	}

	@ToolbarContentBuilder
	private var _toolbar: some ToolbarContent {
		if let decide {
			ToolbarItem(placement: .cancellationAction) {
				Button(.localized("Cancel"), role: .cancel) { _finish(decide, false) }
			}
			ToolbarItem(placement: .confirmationAction) {
				Button(.localized("Sign Anyway")) { _finish(decide, true) }
			}
		} else if !isPushed {
			ToolbarItem(placement: .confirmationAction) {
				Button(.localized("Done")) { _dismiss() }
			}
		}
	}

	private func _finish(_ decide: (Bool) -> Void, _ sign: Bool) {
		_dismiss()
		decide(sign)
	}

	@ViewBuilder
	private func _scanning(_ progress: EscapeScanner.Progress?) -> some View {
		Section {
			if let progress, progress.total > 0 {
				ProgressView(value: Double(progress.done), total: Double(progress.total)) {
					Text(verbatim: .localized("Scanning %lld of %lld", arguments: progress.done, progress.total))
				}
			} else {
				HStack(spacing: 10) {
					ProgressView()
					Text(.localized("Finding binaries"))
				}
			}
		}
	}

	@ViewBuilder
	private func _results(_ report: EscapeReport) -> some View {
		Section {
			Label {
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: report.isClean ? .localized("No escape code found") : .localized("Contains code that can be used for sandbox escapes"))
						.font(.headline)
					Text(verbatim: .localized("Scanned %lld binaries", arguments: report.scanned))
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
			} icon: {
				Image(systemName: report.isClean ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
					.foregroundStyle(report.isClean ? .green : .orange)
			}
		} footer: {
			VStack(alignment: .leading, spacing: 4) {
				if !report.isClean {
					Text(.localized("Can be used, not necessarily is. Hold a binary to allow it."))
				}
				if !report.weak.isEmpty {
					Text(verbatim: .localized("%lld binaries only had signs common in normal apps", arguments: report.weak.count))
				}
				if report.allowed > 0 {
					Text(verbatim: .localized("Skipped %lld allowed binaries", arguments: report.allowed))
				}
			}
		}

		ForEach(report.flagged) { binary in
			Section {
				_binaryRow(binary)
				ForEach(binary.findings, id: \.rule) { finding in
					_findingRow(finding)
				}
			}
		}

		if !report.encrypted.isEmpty {
			NBSection(.localized("Partly Scanned")) {
				ForEach(report.encrypted) { binary in
					Text(binary.path).font(.footnote.monospaced())
				}
			} footer: {
				Text(.localized("Encrypted binaries hide their code. Only their unencrypted parts were checked."))
			}
		}

		if !report.isClean {
			Section {
				ShareLink(item: report.text) {
					Label(.localized("Share Report"), systemImage: "square.and.arrow.up")
				}
			}
		}
	}

	private func _binaryRow(_ binary: EscapeBinaryReport) -> some View {
		HStack(spacing: 12) {
			Image(systemName: binary.kind.systemImage)
				.font(.title3)
				.foregroundStyle(binary.kind == .disguised ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
				.frame(width: 28)

			VStack(alignment: .leading, spacing: 2) {
				Text(binary.name).font(.headline)
				Text(verbatim: binary.path == binary.name ? binary.kind.title : "\(binary.kind.title) · \(binary.path)")
					.font(.caption)
					.foregroundStyle(.secondary)
				if let note = _note(for: binary) {
					Text(note)
						.font(.caption)
						.foregroundStyle(.orange)
				}
			}
		}
		.contextMenu {
			Button(.localized("Copy Path"), systemImage: "doc.on.doc") {
				UIPasteboard.general.string = binary.path
			}
			if !binary.fingerprints.isEmpty {
				Button(.localized("Allow"), systemImage: "checkmark.shield") { _allowing = binary }
			}
		}
	}

	private func _note(for binary: EscapeBinaryReport) -> String? {
		if binary.looksLikeGuard { return .localized("Named like RyukSign's guard but not this version. Re-sign to replace it.") }
		if binary.kind == .disguised { return .localized("Code in a file named like something else") }
		return nil
	}

	private func _findingRow(_ finding: EscapeFinding) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(finding.rule.title).font(.subheadline.weight(.semibold))
			Text(finding.rule.exploits)
				.font(.caption.weight(.medium))
				.foregroundStyle(finding.rule.isWeak ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
			ForEach(finding.details, id: \.self) { detail in
				Text(detail)
					.font(.caption.monospaced())
					.foregroundStyle(.secondary)
			}
		}
		.padding(.vertical, 2)
		.contextMenu {
			Button(.localized("Copy"), systemImage: "doc.on.doc") {
				UIPasteboard.general.string = ([finding.rule.title] + finding.details).joined(separator: "\n")
			}
		}
	}
}

private extension EscapeBinaryReport.Kind {
	var title: String {
		switch self {
		case .app: .localized("App")
		case .appExtension: .localized("App Extension")
		case .framework: .localized("Framework")
		case .library: .localized("Library")
		case .helper: .localized("Helper Binary")
		case .disguised: .localized("Disguised Binary")
		case .engineModel: .localized("Neural Engine Model")
		}
	}

	var systemImage: String {
		switch self {
		case .app: "app"
		case .appExtension: "puzzlepiece.extension"
		case .framework: "shippingbox"
		case .library: "books.vertical"
		case .helper: "terminal"
		case .disguised: "theatermasks"
		case .engineModel: "cpu"
		}
	}
}
