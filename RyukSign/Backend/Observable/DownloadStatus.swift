//
//  DownloadStatus.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import Combine

/// Coarse state for the tab bar and widgets, which can't redraw on every received byte
@MainActor
final class DownloadStatus: ObservableObject {
	static let shared = DownloadStatus()

	/// Every change rebuilds the whole tab bar, so it only hears about downloads while they have a tab in it
	final class Bar: ObservableObject {
		@Published fileprivate(set) var state = State()
	}

	let bar = Bar()

	struct State: Equatable {
		var phase = DownloadPhase.queued
		var count = 0
		var failures = 0
		var step = 0

		static let steps = 16

		var isActive: Bool { count > 0 }
		var progress: Double { Double(step) / Double(Self.steps) }
		var isWaiting: Bool { step == 0 || phase == .signing }
		/// The ring already shows a single download
		var badge: Int { failures > 0 ? failures : count > 1 ? count : 0 }
	}

	@Published private(set) var state = State()

	private let _model = DownloadsSummaryModel()
	private var _cancellables = Set<AnyCancellable>()

	private init() {
		let manager = DownloadManager.shared
		manager.$downloads
			.receive(on: DispatchQueue.main)
			.sink { [weak self] in
				self?._model.bind(to: $0)
				self?._update()
			}
			.store(in: &_cancellables)
		Publishers.Merge(_model.$summary.map { _ in }, manager.$recent.map { _ in })
			.receive(on: DispatchQueue.main)
			.sink { [weak self] in self?._update() }
			.store(in: &_cancellables)
		TabBarPreferences.shared.objectWillChange
			.receive(on: DispatchQueue.main)
			.sink { [weak self] in self?._updateBar() }
			.store(in: &_cancellables)
	}

	private func _updateBar() {
		let new = TabBarPreferences.shared.barTabs.contains(.downloads) ? state : State()
		if new != bar.state { bar.state = new }
	}

	private func _update() {
		let manager = DownloadManager.shared
		let new = State(
			phase: _model.summary.phase,
			count: manager.downloads.count,
			failures: manager.failedDownloads.count,
			step: Int(_model.summary.progress * Double(State.steps))
		)
		if new != state { state = new }
		_updateBar()
	}
}

enum DownloadTabIcon {
	private static let _size = CGSize(width: 27, height: 27)
	private static var _cache: [String: UIImage] = [:]

	@MainActor
	static func image(for state: DownloadStatus.State) -> UIImage {
		let key = "\(state.phase.rawValue)\(state.step)"
		if let image = _cache[key] { return image }

		let image = UIGraphicsImageRenderer(size: _size).image { context in
			let rect = CGRect(origin: .zero, size: _size).insetBy(dx: 2, dy: 2)
			let center = CGPoint(x: rect.midX, y: rect.midY)
			let track = UIBezierPath(ovalIn: rect)
			track.lineWidth = 2.4
			UIColor.black.withAlphaComponent(0.28).setStroke()
			track.stroke()

			let progress = CGFloat(state.step) / CGFloat(DownloadStatus.State.steps)
			let ring = UIBezierPath(arcCenter: center, radius: rect.width / 2, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi * max(progress, 0.02), clockwise: true)
			ring.lineWidth = 2.4
			ring.lineCapStyle = .round
			UIColor.black.setStroke()
			ring.stroke()

			let configuration = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
			guard let symbol = UIImage(systemName: state.phase.icon, withConfiguration: configuration) else { return }
			symbol.draw(at: CGPoint(x: center.x - symbol.size.width / 2, y: center.y - symbol.size.height / 2))
		}.withRenderingMode(.alwaysTemplate)

		_cache[key] = image
		return image
	}
}

struct TabLabel: View {
	let tab: TabEnum
	let status: DownloadStatus.State
	var showsName = true

	private var _icon: Image {
		tab == .downloads && status.isActive ? Image(uiImage: DownloadTabIcon.image(for: status)) : Image(systemName: tab.icon)
	}

	var body: some View {
		// Leaving the text out keeps the old name on screen
		Label { Text(showsName ? tab.title : "") } icon: { _icon }
			.accessibilityLabel(tab.title)
	}
}
