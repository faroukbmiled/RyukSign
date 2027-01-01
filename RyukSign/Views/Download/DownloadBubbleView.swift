//
//  DownloadBubbleView.swift
//  RyukSign
//
//  Created by Ryuk on 13.10.2025.
//

import SwiftUI

enum DownloadBubble {
	static let sizeKey = "RyukSign.downloadBubbleSize"
	static let defaultSize = 51.0
	static let sizes = 40.0...72.0
}

struct DownloadBubbleOverlay: View {
	@ObservedObject private var _manager = DownloadManager.shared
	@ObservedObject private var _navigator = DownloadsNavigator.shared
	@ObservedObject private var _tabs = TabBarPreferences.shared
	@StateObject private var _model = DownloadsSummaryModel()
	@AppStorage(DownloadBubble.sizeKey) private var _size = DownloadBubble.defaultSize

	@State private var _isOpen = false
	@State private var _afterClose: (() -> Void)?
	@State private var _isDone = false
	@State private var _last: [Download] = []
	/// What was running when the button was put away, it's back with anything new
	@State private var _dismissed: Set<String> = []

	private var _ids: Set<String> {
		Set(_manager.downloads.map(\.id) + _manager.failedDownloads.map(\.id))
	}

	private var _isShown: Bool {
		!_navigator.isPageVisible && (_isDone || !_ids.isSubset(of: _dismissed))
	}

	private var _face: DownloadBubbleFace.State {
		if !_manager.downloads.isEmpty { return .running(_model.summary, count: _manager.downloads.count) }
		return _isDone || _manager.failedDownloads.isEmpty ? .done : .failed(_manager.failedDownloads.count)
	}

	var body: some View {
		FloatingButton(
			isShown: _isShown,
			size: _size,
			trailingClearance: _tabs.extraTab == nil ? 0 : ExtraTabButton.size + ExtraTabButton.margin,
			title: .localized("Downloads"),
			onOpen: _open,
			onDismiss: { _dismissed = _ids; _isDone = false }
		) {
			DownloadBubbleFace(state: _face, size: _size)
		}
		.ignoresSafeArea()
		.onReceive(_manager.$downloads, perform: _update)
		.bottomCard(isPresented: $_isOpen, onDismiss: _closed) {
			DownloadMenu(isPresented: $_isOpen, afterClose: $_afterClose)
		}
		.allowsHitTesting(false)
	}

	private func _open() {
		if _manager.downloads.isEmpty, _manager.recent.isEmpty {
			DownloadsNavigator.shared.open()
		} else {
			_isOpen = true
		}
	}

	private func _update(_ downloads: [Download]) {
		// Cancelled ones never finished unpacking
		let hasFinished = downloads.isEmpty && !_last.isEmpty && _last.allSatisfy { $0.unpackageProgress >= 1 }
		_last = downloads
		_model.bind(to: downloads)
		_dismissed.formIntersection(downloads.map(\.id) + _manager.failedDownloads.map(\.id))

		guard hasFinished, _manager.failedDownloads.isEmpty else { return _isDone = false }
		_isDone = true
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { _isDone = false }
	}

	private func _closed() {
		_afterClose?()
		_afterClose = nil
	}
}

struct DownloadBubbleFace: View {
	enum State: Equatable {
		case running(DownloadProgressSummary, count: Int)
		case failed(Int)
		case done
	}

	let state: State
	let size: CGFloat
	/// Follows the state with a delay, quick downloads would flash through every symbol otherwise
	@SwiftUI.State private var _look: Look?

	private struct Look: Equatable {
		var symbol: String
		var tint: Color
	}

	private var _target: Look {
		switch state {
		case .running(let summary, _):
			Look(symbol: summary.phase == .queued ? "arrow.down" : summary.phase.icon, tint: summary.phase == .paused ? .orange : .accentColor)
		case .failed: Look(symbol: "exclamationmark", tint: .red)
		case .done: Look(symbol: "checkmark", tint: .green)
		}
	}

	/// How the last run ended never shows on a new one
	private var _shownLook: Look {
		guard let _look else { return _target }
		if case .running = state, ["checkmark", "exclamationmark"].contains(_look.symbol) { return _target }
		return _look
	}

	/// Stays full while a download is unpacked and signed, so it never starts over
	private var _progress: Double {
		guard case .running(let summary, _) = state else { return 1 }
		return summary.phase.isProcessing && !summary.isLocal ? 1 : summary.progress
	}

	private var _percent: Int? {
		guard case .running(let summary, _) = state, summary.phase == .queued || summary.phase == .downloading else { return nil }
		return Int(summary.progress * 100)
	}

	private var _scale: CGFloat { size / DownloadBubble.defaultSize }

	private var _badge: Int {
		switch state {
		case .running(_, let count), .failed(let count): count
		case .done: 0
		}
	}

	var body: some View {
		ZStack {
			Circle().stroke(_shownLook.tint.opacity(0.2), lineWidth: 3 * _scale)
			Circle()
				.trim(from: 0, to: max(_progress, 0.03))
				.stroke(_shownLook.tint, style: StrokeStyle(lineWidth: 3 * _scale, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.animation(_progress > 0.05 ? .easeOut(duration: 0.35) : nil, value: _progress)
			if let _percent, _shownLook.symbol == "arrow.down" {
				VStack(spacing: 0) {
					Text(verbatim: "\(_percent)")
						.font(.system(size: 12.5 * _scale, weight: .semibold, design: .rounded).monospacedDigit())
						.foregroundStyle(.primary)
					Image(systemName: "arrow.down")
						.font(.system(size: 7.5 * _scale, weight: .heavy))
						.foregroundStyle(_shownLook.tint)
				}
				.transaction { $0.animation = nil }
			} else {
				Image(systemName: _shownLook.symbol)
					.font(.system(size: 14 * _scale, weight: .bold))
					.foregroundStyle(_shownLook.tint)
					.id(_shownLook.symbol)
					.transition(.opacity)
			}
		}
		.padding(5 * _scale)
		.animation(_shownLook == _look ? .easeInOut(duration: 0.2) : nil, value: _shownLook)
		.overlay(alignment: .topTrailing) {
			if _badge > 1 {
				Text(verbatim: "\(_badge)")
					.font(.system(size: 11, weight: .bold, design: .rounded))
					.foregroundStyle(.white)
					.padding(.horizontal, 5)
					.frame(minWidth: 18, minHeight: 18)
					.background(_shownLook.tint, in: Capsule())
					.offset(x: 4, y: -4)
			}
		}
		.task(id: _target) {
			try? await Task.sleep(for: .milliseconds(250))
			if !Task.isCancelled { _look = _target }
		}
	}
}
