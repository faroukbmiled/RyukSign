//
//  InstallQueueWindow.swift
//  RyukSign
//
//  Created by Ryuk on 24.08.2026.
//

import SwiftUI
import UIKit
import NimbleExtensions

/// Own window, a sheet on the root gets dropped while something else is presenting
final class InstallQueueWindow {
	static let shared = InstallQueueWindow()

	private var _window: UIWindow?
	private var _retries = 0

	private init() {}

	func ensure() {
		guard _window == nil else { return }

		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
			?? scenes.first(where: { $0.activationState == .foregroundInactive })
			?? scenes.first
		else {
			guard _retries < 20 else { return }
			_retries += 1
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.ensure() }
			return
		}

		_retries = 0

		let host = UIHostingController(rootView: InstallQueueHostView().wasmRootEnvironment())
		host.view.backgroundColor = .clear
		host.view.isOpaque = false

		let window = InstallPassthroughWindow(windowScene: scene)
		window.windowLevel = .alert
		window.tintColor = UIColor(Color.userTint)
		window.overrideUserInterfaceStyle = .saved
		window.backgroundColor = .clear
		window.isOpaque = false
		window.rootViewController = host
		window.isHidden = false

		_window = window
	}

	var presenter: UIViewController? {
		UIApplication.topViewController(controller: _window?.rootViewController) ?? UIApplication.topViewController()
	}

	func teardown() {
		DispatchQueue.main.async {
			guard InstallQueue.shared.current == nil else { return }
			self._window?.isHidden = true
			self._window = nil
		}
	}
}

/// Nothing but the sheet lives here, so other touches belong to the app.
private final class InstallPassthroughWindow: UIWindow {
	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		guard rootViewController?.presentedViewController != nil else { return nil }
		return super.hitTest(point, with: event)
	}
}

// MARK: - View: Host
private struct InstallQueueHostView: View {
	@ObservedObject private var queue = InstallQueue.shared

	var body: some View {
		Color.clear
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.sheet(isPresented: $queue.isSheetPresented, onDismiss: queue.sheetDismissed) {
				InstallQueueSheet(queue: queue)
			}
	}
}

// MARK: - View: Sheet
private struct InstallQueueSheet: View {
	@ObservedObject var queue: InstallQueue

	var body: some View {
		Group {
			if let installer = queue.installer, let current = queue.current {
				InstallCardView(installer: installer, upcoming: queue.upcoming, onCancel: queue.skip, onRetry: queue.retry)
					.id(current.id)
					.transition(.opacity)
			} else {
				ProgressView()
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}
		.animation(.easeInOut(duration: 0.22), value: queue.index)
		.presentationDetents([.height(196)])
		.presentationDragIndicator(.hidden)
		.modifier(InstallSheetClearBackground())
		.onAppear {
			// One light success haptic as the install card pops up.
			NBHaptic.notify(.success)
			queue.activate()
		}
		.onDisappear { queue.isSheetPresented = false }
	}
}

// MARK: - View: Pill
/// Sits in the app's own hierarchy so a dismissed install stays reachable.
struct InstallQueuePill: View {
	@ObservedObject private var queue = InstallQueue.shared

	var body: some View {
		ZStack {
			if queue.showsPill, let current = queue.current {
				StatusPill(app: current.base, title: current.base.name ?? String.localized("App"), subtitle: _subtitle(for: current)) {
					InstallQueueWindow.shared.ensure()
					queue.isSheetPresented = true
				}
			}
		}
		.animation(.spring(response: 0.4, dampingFraction: 0.85), value: queue.showsPill)
	}

	private func _subtitle(for current: AnyApp) -> String {
		if !queue.upcoming.isEmpty {
			return .localized("%lld queued", arguments: queue.upcoming.count)
		}

		return current.archive ? String.localized("Exporting") : String.localized("Installing")
	}
}

/// The install card is its own floating glass surface, so
/// the sheet behind it must be transparent — no grey sheet
/// box around the glass (iOS 16.4+; older keeps the sheet).
private struct InstallSheetClearBackground: ViewModifier {
	@ViewBuilder
	func body(content: Content) -> some View {
		if #available(iOS 16.4, *) {
			content.presentationBackground(.clear)
		} else {
			content
		}
	}
}
