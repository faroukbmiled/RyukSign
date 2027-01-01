//
//  Toast.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleExtensions

// MARK: - Model

enum ToastDuration {
	case short, normal, long, sticky

	var seconds: TimeInterval? {
		switch self {
		case .short: return 1.6
		case .normal: return 2.4
		case .long: return 5.0
		case .sticky: return nil
		}
	}
}

struct ToastItem: Identifiable, Equatable {
	let id = UUID()
	let kind: ToastKind
	let message: String
	let systemImage: String
	let duration: TimeInterval?
	var action: ToastAction? = nil

	static func == (lhs: ToastItem, rhs: ToastItem) -> Bool { lhs.id == rhs.id }
}

struct ToastAction {
	let title: String
	/// `true` when the action was tapped.
	let onFinish: (_ performed: Bool) -> Void
}

struct ToastRecord: Identifiable {
	let id = UUID()
	let kind: ToastKind
	let message: String
	let date = Date()
}

// MARK: - Manager

final class ToastManager: ObservableObject {
	static let shared = ToastManager()

	@Published private(set) var current: ToastItem?
	@Published private(set) var history: [ToastRecord] = []
	var bannerFrame: CGRect = .zero

	private var _queue: [ToastItem] = []
	private var _dismissWork: DispatchWorkItem?

	private init() {}

	func show(
		_ message: String,
		kind: ToastKind,
		systemImage: String? = nil,
		duration: ToastDuration = .normal,
		action: ToastAction? = nil
	) {
		DispatchQueue.main.async {
			self._record(kind, message)

			guard ToastPreferences.isEnabled(kind) else {
				action?.onFinish(false)
				return
			}

			let item = ToastItem(
				kind: kind,
				message: message,
				systemImage: systemImage ?? kind.systemImage,
				duration: duration.seconds.map { $0 * ToastPreferences.pace.scale },
				action: action
			)
			ToastWindowManager.shared.ensure()

			if ToastPreferences.stacking == .replace {
				self._queue.forEach { $0.action?.onFinish(false) }
				self._queue = [item]
				if self.current != nil {
					self._dismissWork?.cancel()
					self._advance()
					return
				}
			} else {
				if action == nil {
					if self.current?.message == message {
						if let secs = item.duration { self._scheduleDismiss(after: secs) }
						return
					}
					if self._queue.last?.message == message { return }
				}

				self._queue.append(item)
				if self._queue.count > 4 {
					self._queue.prefix(self._queue.count - 4).forEach { $0.action?.onFinish(false) }
					self._queue.removeFirst(self._queue.count - 4)
				}
			}

			// Hop a runloop so the first toast animates in.
			if self.current == nil {
				DispatchQueue.main.async { self._presentNext() }
			}
		}
	}

	func dismiss() {
		_dismissWork?.cancel()
		_advance()
	}

	func performAction() {
		_dismissWork?.cancel()
		_advance(performed: true)
	}

	func clearHistory() {
		history.removeAll()
	}

	// MARK: Internal

	private func _record(_ kind: ToastKind, _ message: String) {
		history.insert(ToastRecord(kind: kind, message: message), at: 0)
		if history.count > 50 { history.removeLast() }
	}

	private func _presentNext() {
		guard current == nil, !_queue.isEmpty else { return }
		let item = _queue.removeFirst()
		withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
			current = item
		}
		if ToastPreferences.hapticsEnabled { _haptic(for: item.kind) }
		if let secs = item.duration {
			_scheduleDismiss(after: secs)
		} else {
			_dismissWork?.cancel()
		}
	}

	private func _haptic(for kind: ToastKind) {
		switch kind {
		case .success: NBHaptic.notify(.success)
		case .error: NBHaptic.notify(.error)
		case .info, .undo: NBHaptic.tap()
		}
	}

	private func _scheduleDismiss(after duration: TimeInterval) {
		_dismissWork?.cancel()
		let work = DispatchWorkItem { [weak self] in self?._advance() }
		_dismissWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
	}

	private func _advance(performed: Bool = false) {
		guard let item = current else { return }
		item.action?.onFinish(performed)
		withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
			current = nil
		}
		bannerFrame = .zero
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
			self?._presentNext()
		}
	}
}

// MARK: - Convenience

enum Toast {
	static func success(_ message: String, systemImage: String? = nil, duration: ToastDuration = .normal) {
		ToastManager.shared.show(message, kind: .success, systemImage: systemImage, duration: duration)
	}
	static func error(_ message: String, systemImage: String? = nil, duration: ToastDuration = .long) {
		ToastManager.shared.show(message, kind: .error, systemImage: systemImage, duration: duration)
	}
	static func error(_ message: String, action title: String, perform: @escaping @MainActor () -> Void) {
		ToastManager.shared.show(message, kind: .error, duration: .long, action: ToastAction(title: title) { if $0 { Task { @MainActor in perform() } } })
	}
	static func info(_ message: String, systemImage: String? = nil, duration: ToastDuration = .normal) {
		ToastManager.shared.show(message, kind: .info, systemImage: systemImage, duration: duration)
	}
	/// Runs either `restore` or `commit`, hidden Undo toasts commit right away
	static func undo(_ message: String, systemImage: String? = nil, restore: @escaping () -> Void, commit: @escaping () -> Void) {
		ToastManager.shared.show(
			message,
			kind: .undo,
			systemImage: systemImage,
			duration: .long,
			action: ToastAction(title: .localized("Undo")) { $0 ? restore() : commit() }
		)
	}
}
