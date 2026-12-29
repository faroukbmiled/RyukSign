//
//  StorageView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

// MARK: - Presentation
extension StorageCategory {
	var title: String {
		switch self {
		case .signed: .localized("Signed Apps")
		case .imported: .localized("Imported Apps")
		case .archives: .localized("Exported IPAs")
		case .tweaks: .localized("Tweaks")
		case .certificates: .localized("Certificates")
		case .caches: .localized("Caches")
		case .logs: .localized("Logs")
		case .temporary: .localized("Temp Files")
		case .leftovers: .localized("Leftovers")
		case .other: .localized("Other")
		}
	}

	var symbol: String {
		switch self {
		case .signed: "checkmark.seal"
		case .imported: "square.and.arrow.down"
		case .archives: "archivebox"
		case .tweaks: TabEnum.tweaks.icon
		case .certificates: "lock.doc"
		case .caches: "photo.stack"
		case .logs: "text.alignleft"
		case .temporary: "clock.arrow.circlepath"
		case .leftovers: "questionmark.folder"
		case .other: "ellipsis.circle"
		}
	}

	var tint: Color {
		switch self {
		case .signed: .blue
		case .imported: .indigo
		case .archives: .teal
		case .tweaks: .orange
		case .certificates: .green
		case .caches: .pink
		case .logs: .brown
		case .temporary: .yellow
		case .leftovers: .red
		case .other: .gray
		}
	}

	var explanation: String? {
		switch self {
		case .leftovers: .localized("Left behind by imports and signings that got interrupted. Nothing uses them.")
		case .temporary: .localized("Work files from importing and signing. Recreated when needed.")
		case .archives: .localized("Saved every time you export or share an IPA. Safe to delete.")
		case .caches: .localized("Icons and web data WasmSign downloaded. Rebuilt as you browse.")
		case .other: .localized("Anything outside WasmSign's own folders, including files you added yourself. The app database is locked so it can't be deleted here.")
		default: nil
		}
	}
}

// MARK: - View
struct StorageView: View {
	@ObservedObject private var _manager = StorageManager.shared
	@State private var _pullRefresh = HomePullRefreshModel()
	@State private var _isClearing = false

	// MARK: Body
	var body: some View {
		NBList(String.localized("Storage")) {
			WasmPullMarker(model: _pullRefresh, space: "wasmStorageScroll")
			Section {
				StorageUsageBar(report: _manager.report)
					.listRowInsets(EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20))
			}

			if let report = _manager.report {
				Section {
					ForEach(report.usages) { usage in
						_row(usage)
					}
				}
			} else {
				StorageSkeletonSection()
			}

			_cleanup
		}
		.disabled(_isClearing)
		.wasmPullRefresh(model: _pullRefresh, space: "wasmStorageScroll") { _manager.refresh() }
		.task { _manager.refresh() }
	}
}

// MARK: - View extension
@MainActor
private extension StorageView {
	@ViewBuilder
	func _row(_ usage: StorageUsage) -> some View {
		if usage.category.isBrowsable, usage.count > 0 {
			NavigationLink(destination: StorageDetailView(category: usage.category)) {
				StorageRowLabel(usage: usage)
			}
		} else {
			StorageRowLabel(usage: usage)
		}
	}

	var _cleanup: some View {
		Section {
			Button(role: .destructive) {
				Confirmation.freeUpSpace.ask(
					String.localized("Free Up Space"),
					message: .localized("Clears caches, logs, temp files and leftovers. Your apps, tweaks and certificates stay."),
					button: .localized("Free Up Space")
				) {
					_clear()
				}
			} label: {
				HStack {
					Label(String.localized("Free Up Space"), systemImage: "trash")
					Spacer()
					if let report = _manager.report, !_isClearing {
						Text(report.reclaimable.formattedFileSize)
							.foregroundColor(.secondary)
					} else {
						ProgressView()
					}
				}
			}
			.settingsAnchor(String.localized("Free Up Space"))
			.disabled((_manager.report?.reclaimable ?? 0) == 0)

			NavigationLink(destination: AutoCleanupView()) {
				Label {
					HStack(spacing: 8) {
						Text(verbatim: .localized("Automatic Cleanup"))
						NewTag(.storage)
					}
				} icon: {
					Image(systemName: "sparkles")
				}
			}
			.settingsAnchor(String.localized("Automatic Cleanup"))
		} footer: {
			Text(verbatim: .localized("Signing keeps the imported copy too, so an app you signed is stored twice. Delete the import if you won't sign it again."))
		}
	}

	func _clear() {
		_isClearing = true
		Task {
			await _manager.clear(StorageCategory.safeToClear)
			_isClearing = false
			Toast.success(String.localized("Space freed"))
		}
	}
}

// MARK: - View: row
struct StorageRowLabel: View {
	let usage: StorageUsage

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: usage.category.symbol)
				.font(.wasm(size: 14, weight: .semibold))
				.foregroundStyle(.white)
				.frame(width: 28, height: 28)
				.background(usage.category.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

			VStack(alignment: .leading, spacing: 1) {
				Text(usage.category.title)
				if usage.count > 0 {
					Text(verbatim: .localized("%lld items", arguments: usage.count))
						.font(.wasm(.caption))
						.foregroundStyle(.secondary)
				}
			}

			Spacer(minLength: 8)

			Text(usage.size.formattedFileSize)
				.font(.wasm(.subheadline))
				.foregroundStyle(.secondary)
		}
	}
}

// MARK: - View: skeleton
private struct StorageSkeletonSection: View {
	@State private var _pulse = false

	var body: some View {
		Section {
			ForEach(StorageCategory.allCases.prefix(5)) { category in
				StorageRowLabel(usage: StorageUsage(category: category, size: 0, count: 1))
			}
		}
		.redacted(reason: .placeholder)
		.opacity(_pulse ? 0.5 : 1)
		.animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: _pulse)
		.onAppear { _pulse = true }
		.accessibilityHidden(true)
	}
}

// MARK: - View: usage bar
struct StorageUsageBar: View {
	let report: StorageReport?

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .firstTextBaseline) {
				Text(verbatim: (report?.total ?? 0).formattedFileSize)
					.font(.wasm(size: 30, weight: .semibold))
					.contentTransition(.numericText())
					.redacted(reason: report == nil ? .placeholder : [])
				Text(verbatim: .localized("used by WasmSign"))
					.font(.wasm(.subheadline))
					.foregroundStyle(.secondary)
			}

			_bar

			Text(verbatim: .localized("%@ free on device", arguments: (report?.deviceFree ?? 0).formattedFileSize))
				.font(.wasm(.caption))
				.foregroundStyle(.secondary)
				.redacted(reason: report == nil ? .placeholder : [])
		}
		.animation(.snappy, value: report?.total)
	}

	private var _bar: some View {
		GeometryReader { geometry in
			HStack(spacing: 1) {
				ForEach(_segments, id: \.category) { usage in
					Rectangle()
						.fill(usage.category.tint)
						.frame(width: geometry.size.width * _fraction(of: usage))
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.frame(height: 10)
		.background(Color(.tertiarySystemFill))
		.clipShape(Capsule())
	}

	private var _segments: [StorageUsage] {
		(report?.usages ?? []).sorted { $0.size > $1.size }
	}

	private func _fraction(of usage: StorageUsage) -> Double {
		guard let total = report?.total, total > 0 else { return 0 }
		return Double(usage.size) / Double(total)
	}
}
