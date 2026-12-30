//
//  BottomCard.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

extension View {
	/// A floating card with a small gap under it, like the
	/// install card; the content is its own glass surface
	/// and reports its height with `cardHeight(_:)`. The
	/// host stays transparent so no grey sheet box shows
	/// around the glass.
	@ViewBuilder
	func bottomCard<Card: View>(isPresented: Binding<Bool>, onDismiss: @escaping () -> Void, @ViewBuilder content: @escaping () -> Card) -> some View {
		if UIDevice.current.userInterfaceIdiom == .phone {
			background(BottomCardPresenter(isPresented: isPresented, onDismiss: onDismiss, content: content))
		} else {
			sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
		}
	}

	func cardHeight(_ height: CGFloat) -> some View { modifier(CardHeight(height: height)) }
}

private struct CardHeightKey: EnvironmentKey {
	static let defaultValue: ((CGFloat) -> Void)? = nil
}

private extension EnvironmentValues {
	var reportCardHeight: ((CGFloat) -> Void)? {
		get { self[CardHeightKey.self] }
		set { self[CardHeightKey.self] = newValue }
	}
}

private struct CardHeight: ViewModifier {
	static let bottomMargin: CGFloat = 20

	let height: CGFloat
	@Environment(\.reportCardHeight) private var _report

	func body(content: Content) -> some View {
		if let _report {
			content
				// Report during layout, not on appear: the
				// presentation frame is calculated from this
				// height, and onAppear fires too late — the
				// card was framed for a stale height and its
				// content overflowed past the bottom edge.
				.onGeometryChange(for: CGFloat.self) { _ in height } action: { _report($0) }
				.onAppear { _report(height) }
				.onChange(of: height, perform: _report)
		} else {
			content.presentationDetents([.height(height + Self.bottomMargin)])
		}
	}
}

// MARK: - Presenting
private struct BottomCardPresenter<Card: View>: UIViewControllerRepresentable {
	@Binding var isPresented: Bool
	let onDismiss: () -> Void
	let content: () -> Card

	func makeUIViewController(context: Context) -> UIViewController {
		let controller = UIViewController()
		controller.view.isUserInteractionEnabled = false
		return controller
	}

	func makeCoordinator() -> Coordinator { Coordinator() }

	func updateUIViewController(_ host: UIViewController, context: Context) {
		let coordinator = context.coordinator
		coordinator.didDismiss = {
			isPresented = false
			onDismiss()
		}
		if isPresented, coordinator.card == nil {
			let card = UIHostingController(rootView: AnyView(EmptyView()))
			card.view.backgroundColor = .clear
			card.view.isOpaque = false
			card.rootView = AnyView(content().wasmRootEnvironment().environment(\.reportCardHeight) { [weak card] height in
				guard let card, abs(card.preferredContentSize.height - height) > 0.5 else { return }
				card.preferredContentSize = CGSize(width: 0, height: height)
				// preferredContentSizeDidChange alone does not
				// reliably reframe a custom presentation, so
				// move the card to its new frame explicitly.
				(card.presentationController as? BottomCardController)?.relayout()
			})
			card.modalPresentationStyle = .custom
			card.transitioningDelegate = coordinator
			coordinator.card = card
			DispatchQueue.main.async { host.present(card, animated: true) }
		} else if !isPresented, let card = coordinator.card, !card.isBeingDismissed {
			DispatchQueue.main.async { card.dismiss(animated: true) }
		}
	}

	final class Coordinator: NSObject, UIViewControllerTransitioningDelegate {
		weak var card: UIViewController?
		var didDismiss: () -> Void = {}

		func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
			let controller = BottomCardController(presentedViewController: presented, presenting: presenting)
			controller.didDismiss = { [weak self] in
				self?.card = nil
				self?.didDismiss()
			}
			return controller
		}

		func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
			BottomCardTransition(isPresenting: true)
		}

		func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
			BottomCardTransition(isPresenting: false)
		}
	}
}

private final class BottomCardController: UIPresentationController, UIGestureRecognizerDelegate {
	/// Gap under the floating card, above the screen edge
	private static let _bottomGap: CGFloat = 12

	var didDismiss: () -> Void = {}
	private let _dim = UIView()

	override var frameOfPresentedViewInContainerView: CGRect {
		guard let container = containerView else { return .zero }
		// Sit above the safe area (home indicator / tab bar
		// zone), never clipped by the bottom edge, and keep
		// a clear margin under the status bar.
		let bottomGap = container.safeAreaInsets.bottom + Self._bottomGap
		let maxHeight = container.bounds.height - container.safeAreaInsets.top - bottomGap - 24
		let height = min(max(presentedViewController.preferredContentSize.height, 0), max(maxHeight, 0))
		let width = min(container.bounds.width, 640)
		return CGRect(x: (container.bounds.width - width) / 2, y: container.bounds.height - height - bottomGap, width: width, height: height)
	}

	/// Move the card to its current frame, preserving any
	/// in-flight presentation/drag translation. Setting
	/// `frame` under a transform is undefined, so go
	/// through center + bounds.
	func relayout(animated: Bool = true) {
		guard let card = presentedView, containerView != nil, !presentedViewController.isBeingDismissed else { return }
		let target = frameOfPresentedViewInContainerView
		guard target.height > 0 else { return }
		let apply = {
			card.bounds.size = target.size
			card.center = CGPoint(x: target.midX, y: target.midY + card.transform.ty)
		}
		if animated, card.window != nil, !presentedViewController.isBeingPresented {
			_spring(apply)
		} else {
			apply()
		}
	}

	override func presentationTransitionWillBegin() {
		guard let container = containerView, let card = presentedView else { return }
		_dim.frame = container.bounds
		_dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		_dim.backgroundColor = .clear // no fade/dim: page stays at normal brightness behind the card
		_dim.alpha = 0
		_dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(_close)))
		container.insertSubview(_dim, at: 0)

		// No corner clip here: the content's own glass
		// surface carries the corners and its soft shadow
		// must not be cut off by the host.
		card.backgroundColor = .clear
		card.isOpaque = false
		card.clipsToBounds = false
		card.accessibilityViewIsModal = false // no focus trap: page behind stays reachable
		let pan = UIPanGestureRecognizer(target: self, action: #selector(_panned))
		pan.delegate = self
		card.addGestureRecognizer(pan)

		presentedViewController.transitionCoordinator?.animate { _ in self._dim.alpha = 1 }
	}

	override func dismissalTransitionWillBegin() {
		presentedViewController.transitionCoordinator?.animate { _ in self._dim.alpha = 0 }
	}

	override func dismissalTransitionDidEnd(_ completed: Bool) {
		guard completed else { return }
		_dim.removeFromSuperview()
		didDismiss()
	}

	override func presentationTransitionDidEnd(_ completed: Bool) {
		super.presentationTransitionDidEnd(completed)
		// The height may have been reported mid-transition;
		// settle on the real frame once presenting finishes.
		if completed { relayout() }
	}

	override func containerViewDidLayoutSubviews() {
		super.containerViewDidLayoutSubviews()
		guard !presentedViewController.isBeingDismissed, let card = presentedView else { return }
		let target = frameOfPresentedViewInContainerView
		guard target.height > 0,
			abs(card.bounds.height - target.height) > 0.5 || abs(card.bounds.width - target.width) > 0.5
		else { return }
		relayout(animated: false)
	}

	override func preferredContentSizeDidChange(forChildContentContainer container: UIContentContainer) {
		super.preferredContentSizeDidChange(forChildContentContainer: container)
		relayout()
	}

	private func _spring(velocity: CGFloat = 0, _ changes: @escaping () -> Void) {
		UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: velocity, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
	}

	@objc private func _close() { presentedViewController.dismiss(animated: true) }

	// MARK: Dragging

	func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
		guard let pan = gesture as? UIPanGestureRecognizer, let card = presentedView else { return true }
		let velocity = pan.velocity(in: card)
		guard abs(velocity.y) > abs(velocity.x) else { return false }

		var view = card.hitTest(pan.location(in: card), with: nil)
		while let current = view, current !== card {
			if let scroll = current as? UIScrollView, scroll.isScrollEnabled {
				return velocity.y > 0 && scroll.contentOffset.y <= -scroll.adjustedContentInset.top
			}
			view = current.superview
		}
		return true
	}

	func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
		other is UIPanGestureRecognizer && other.view is UIScrollView
	}

	@objc private func _panned(_ pan: UIPanGestureRecognizer) {
		guard let card = presentedView else { return }
		let height = card.bounds.height
		let distance = pan.translation(in: containerView).y

		switch pan.state {
		case .changed:
			card.transform = CGAffineTransform(translationX: 0, y: distance > 0 ? distance : max(distance * 0.15, -24))
			_dim.alpha = 1 - max(distance, 0) / height
		case .ended, .cancelled:
			let velocity = pan.velocity(in: containerView).y
			if distance + velocity * 0.15 > height * 0.45 {
				_close()
			} else {
				_spring(velocity: abs(velocity / max(abs(distance), 1))) {
					card.transform = .identity
					self._dim.alpha = 1
				}
			}
		default: break
		}
	}
}

private final class BottomCardTransition: NSObject, UIViewControllerAnimatedTransitioning {
	let isPresenting: Bool

	init(isPresenting: Bool) { self.isPresenting = isPresenting }

	func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval {
		UIAccessibility.isReduceMotionEnabled ? 0.15 : (isPresenting ? 0.42 : 0.28)
	}

	func animateTransition(using context: UIViewControllerContextTransitioning) {
		guard let controller = context.viewController(forKey: isPresenting ? .to : .from), let card = controller.view else {
			return context.completeTransition(false)
		}
		let duration = transitionDuration(using: context)

		if isPresenting {
			context.containerView.addSubview(card)
			card.frame = context.finalFrame(for: controller)
			card.layoutIfNeeded()
			// The content has only reported its height now
			card.frame = context.finalFrame(for: controller)
			if UIAccessibility.isReduceMotionEnabled {
				card.alpha = 0
				UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
					card.alpha = 1
				} completion: { _ in context.completeTransition(!context.transitionWasCancelled) }
			} else {
				card.transform = CGAffineTransform(translationX: 0, y: card.bounds.height)
				UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: .allowUserInteraction) {
					card.transform = .identity
				} completion: { _ in context.completeTransition(!context.transitionWasCancelled) }
			}
		} else {
			UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
				if UIAccessibility.isReduceMotionEnabled {
					card.alpha = 0
				} else {
					card.transform = CGAffineTransform(translationX: 0, y: card.bounds.height)
				}
			} completion: { _ in context.completeTransition(!context.transitionWasCancelled) }
		}
	}
}
