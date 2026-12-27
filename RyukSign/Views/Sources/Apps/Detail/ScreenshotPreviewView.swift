//
//  ScreenshotPreviewView.swift
//  RyukSign
//
//  Created by Nagata Asami on 2/8/25.
//

import SwiftUI
import NukeUI

// MARK: - App Store screenshot carousel

/// App Store product-page previews: one large portrait card, the next
/// peeking in from the trailing edge, snapping card-to-card.
///
/// `scrollTargetBehavior` is iOS 17+, so the snap is manual (GeometryReader
/// sizing + a direction-locked drag) and works on iOS 16. The drag is
/// simultaneous with the page's vertical scroll view: a mostly-vertical
/// swipe starting on a screenshot still scrolls the page, a mostly
/// horizontal one drives the carousel.
struct AppStoreScreenshotCarousel: View {
    let screenshotURLs: [URL]
    let onSelect: (Int) -> Void

    @Environment(\.layoutDirection) private var _layoutDirection
    @State private var _index = 0
    @State private var _dragX: CGFloat = 0
    /// nil until the drag picks an axis, then true = carousel, false = page.
    @State private var _isHorizontalDrag: Bool?
    /// A swipe must not also tap the card it ends on.
    @State private var _suppressTapUntil = Date.distantPast

    private static let _spacing: CGFloat = 12
    private static let _inset: CGFloat = 16
    private static let _cornerRadius: CGFloat = 20
    /// iPhone preview ratio (9 : 19.5), as on the App Store.
    private static let _aspect: CGFloat = 9.0 / 19.5
    private static let _maxCardHeight: CGFloat = 540

    /// +1 in LTR, -1 in RTL: flips the offset/drag math so the first
    /// screenshot starts at the leading edge in both directions.
    private var _direction: CGFloat {
        _layoutDirection == .rightToLeft ? -1 : 1
    }

    private static func _cardSize(containerWidth: CGFloat) -> CGSize {
        var width = min(containerWidth * 0.64, 272)
        var height = width / _aspect
        if height > _maxCardHeight {
            height = _maxCardHeight
            width = height * _aspect
        }
        return CGSize(width: width, height: height)
    }

    var body: some View {
        GeometryReader { geometry in
            let cardSize = Self._cardSize(containerWidth: geometry.size.width)
            let step = cardSize.width + Self._spacing
            // Last card snaps to the trailing inset instead of the leading
            // edge when the whole strip is shorter than one page of cards.
            let contentWidth = Self._inset * 2
                + cardSize.width * CGFloat(screenshotURLs.count)
                + Self._spacing * CGFloat(max(screenshotURLs.count - 1, 0))
            let maxIndexOffset = min(
                CGFloat(max(screenshotURLs.count - 1, 0)) * step,
                max(contentWidth - geometry.size.width, 0)
            )
            let restingOffset = -min(CGFloat(_index) * step, maxIndexOffset) * _direction

            HStack(spacing: Self._spacing) {
                ForEach(screenshotURLs.indices, id: \.self) { index in
                    _card(url: screenshotURLs[index], index: index, size: cardSize)
                }
            }
            .padding(.horizontal, Self._inset)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .offset(x: restingOffset + _rubberBanded(_dragX, resting: restingOffset, maxIndexOffset: maxIndexOffset))
            .contentShape(Rectangle())
            .simultaneousGesture(_dragGesture(step: step))
        }
        // Height follows the card width (0.64 of the container at the
        // preview ratio), capped like the card itself.
        .aspectRatio(1 / (0.64 / Self._aspect), contentMode: .fit)
        .frame(maxHeight: Self._maxCardHeight)
        .clipped()
        .onChange(of: screenshotURLs) { _ in
            _index = 0
            _dragX = 0
        }
    }

    @ViewBuilder
    private func _card(url: URL, index: Int, size: CGSize) -> some View {
        Button {
            guard Date() >= _suppressTapUntil, abs(_dragX) < 12 else { return }
            onSelect(index)
        } label: {
            LazyImage(url: url) { state in
                if let image = state.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color(.tertiarySystemFill)
                        ProgressView()
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: Self._cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self._cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            String.localized(
                "Screenshot %lld of %lld",
                arguments: index + 1, screenshotURLs.count
            )
        )
    }

    private func _dragGesture(step: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if _isHorizontalDrag == nil {
                    _isHorizontalDrag = abs(value.translation.width) > abs(value.translation.height)
                }
                guard _isHorizontalDrag == true else { return }
                _dragX = value.translation.width
            }
            .onEnded { value in
                defer {
                    _isHorizontalDrag = nil
                    _dragX = 0
                }
                guard _isHorizontalDrag == true else { return }
                if abs(value.translation.width) > 12 {
                    _suppressTapUntil = Date().addingTimeInterval(0.35)
                }
                // Project the flick, then snap to the nearest card.
                let projected = value.predictedEndTranslation.width
                let delta = (-projected * _direction / step).rounded()
                _move(to: _index + Int(delta))
            }
    }

    private func _move(to newIndex: Int) {
        let clamped = min(max(newIndex, 0), max(screenshotURLs.count - 1, 0))
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            _index = clamped
        }
    }

    /// Resistance past the first/last card, like a scroll view's bounce.
    private func _rubberBanded(_ dragX: CGFloat, resting: CGFloat, maxIndexOffset: CGFloat) -> CGFloat {
        let proposed = resting + dragX
        let limit = maxIndexOffset * _direction
        let lower = min(0, -limit)
        let upper = max(0, -limit)
        if proposed < lower {
            return (lower - resting) + (proposed - lower) * 0.35
        }
        if proposed > upper {
            return (upper - resting) + (proposed - upper) * 0.35
        }
        return dragX
    }
}

// MARK: - Fullscreen viewer

/// App Store preview viewer: black backdrop, swipe between screenshots,
/// glass close button, counter pill and page dots. Tap toggles the
/// chrome, dragging down dismisses.
struct ScreenshotPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var _currentIndex: Int
    @State private var _showsChrome = true
    @State private var _dragY: CGFloat = 0
    @State private var _isVerticalDrag: Bool?

    let screenshotURLs: [URL]

    init(
        screenshotURLs: [URL],
        initialIndex: Int = 0
    ) {
        self.screenshotURLs = screenshotURLs
        self.__currentIndex = State(
            initialValue: min(max(initialIndex, 0), max(screenshotURLs.count - 1, 0))
        )
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(max(_dragY, 0) / 600, 0.45))
                .ignoresSafeArea()

            TabView(selection: $_currentIndex) {
                ForEach(screenshotURLs.indices, id: \.self) { index in
                    _page(url: screenshotURLs[index], index: index)
                        .tag(index)
                }
            }
            .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
            .offset(y: max(_dragY, 0))
            .scaleEffect(1 - min(max(_dragY, 0) / 2400, 0.06))
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    _showsChrome.toggle()
                }
            }
            .simultaneousGesture(_dismissDrag)

            if _showsChrome {
                _chrome
                    .transition(.opacity)
            }
        }
        .statusBarHidden(!_showsChrome)
    }

    @ViewBuilder
    private func _page(url: URL, index: Int) -> some View {
        LazyImage(url: url) { state in
            if let image = state.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                    ProgressView()
                        .tint(.white)
                }
                .aspectRatio(9.0 / 19.5, contentMode: .fit)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(
            String.localized(
                "Screenshot %lld of %lld",
                arguments: index + 1, screenshotURLs.count
            )
        )
    }

    private var _chrome: some View {
        VStack {
            HStack {
                Text(verbatim: "\(_currentIndex + 1) / \(screenshotURLs.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .environment(\.colorScheme, .dark)
                }
                .accessibilityLabel(String.localized("Close"))
            }

            Spacer()

            if screenshotURLs.count > 1, screenshotURLs.count <= 12 {
                HStack(spacing: 7) {
                    ForEach(screenshotURLs.indices, id: \.self) { index in
                        Circle()
                            .fill(Color.white.opacity(index == _currentIndex ? 1 : 0.35))
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .environment(\.colorScheme, .dark)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .animation(.easeInOut(duration: 0.2), value: _currentIndex)
    }

    private var _dismissDrag: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                if _isVerticalDrag == nil {
                    _isVerticalDrag = abs(value.translation.height) > abs(value.translation.width)
                }
                guard _isVerticalDrag == true else { return }
                _dragY = value.translation.height
            }
            .onEnded { value in
                defer { _isVerticalDrag = nil }
                guard _isVerticalDrag == true else {
                    _dragY = 0
                    return
                }
                if value.translation.height > 110
                    || value.predictedEndTranslation.height > 260 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        _dragY = 0
                    }
                }
            }
    }
}
