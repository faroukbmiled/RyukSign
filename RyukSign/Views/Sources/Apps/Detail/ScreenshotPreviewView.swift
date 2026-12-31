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
/// This is a native horizontal `ScrollView`, not a hand-rolled drag:
/// UIKit owns the gesture arbitration with the page's vertical scroll
/// view (direction lock, momentum, rubber-banding), so paging is smooth
/// and a scroll that merely starts on a card can never end as a tap —
/// the button's touch is cancelled the moment either axis scrolls, and
/// only a deliberate tap opens the fullscreen viewer. On iOS 17+ the
/// scroll view snaps card-to-card (`viewAligned`); on iOS 16 it free
/// scrolls with the same native feel, just without the snap.
///
/// Best-effort aspect (width / height) from dimensions embedded in a
/// screenshot URL (App Store URLs carry e.g. `392x696bb` / `696x392bb`),
/// so a landscape preview is wide from the first frame instead of
/// starting as a tall portrait card and reshaping after load.
fileprivate func _screenshotURLAspect(_ url: URL) -> CGFloat? {
    let text = url.absoluteString
    guard let regex = try? NSRegularExpression(pattern: #"(\d{3,4})x(\d{3,4})"#),
          let match = regex.firstMatch(
              in: text, range: NSRange(text.startIndex..., in: text)
          ),
          let widthRange = Range(match.range(at: 1), in: text),
          let heightRange = Range(match.range(at: 2), in: text),
          let width = Double(text[widthRange]),
          let height = Double(text[heightRange]),
          width > 0, height > 0
    else { return nil }
    return CGFloat(width / height)
}

struct AppStoreScreenshotCarousel: View {
    let screenshotURLs: [URL]
    let onSelect: (Int) -> Void

    private static let _spacing: CGFloat = 12
    private static let _inset: CGFloat = 16
    private static let _cornerRadius: CGFloat = 20
    /// iPhone preview ratio (9 : 19.5), the fallback until a
    /// screenshot's real aspect is known.
    private static let _portraitAspect: CGFloat = 9.0 / 19.5
    @Environment(\.verticalSizeClass) private var _verticalSizeClass
    /// Real aspect (width / height) per screenshot, learned on load.
    /// A landscape screenshot gets a wide, short preview card; a
    /// portrait one keeps the tall App Store card — the preview
    /// outside follows the image, never the other way round.
    @State private var _aspects: [URL: CGFloat] = [:]
    @State private var _containerWidth: CGFloat = 390
    /// 540 in portrait (unchanged); a landscape phone is
    /// only ~390pt tall, so cards cap at 280 there and
    /// more of them peek in from the trailing edge.
    private var _maxCardHeight: CGFloat {
        _verticalSizeClass == .compact ? 280 : 540
    }

    private func _aspect(for url: URL) -> CGFloat {
        let aspect = _aspects[url] ?? _screenshotURLAspect(url) ?? Self._portraitAspect
        // Clamp freak ratios (banners, strips) so one odd image
        // cannot blow up the strip; normal phone/tablet shots
        // (0.46 portrait … 2.17 landscape) pass through untouched.
        return min(max(aspect, 0.4), 2.6)
    }

    private func _cardSize(url: URL, containerWidth: CGFloat) -> CGSize {
        let aspect = _aspect(for: url)
        var width: CGFloat
        if aspect < 0.9 {
            // Portrait: the classic tall card, next one peeking.
            width = min(containerWidth * 0.64, 272)
        } else if _verticalSizeClass == .compact {
            // Landscape shot on a landscape phone: wide card,
            // still leaving a peek of the next preview.
            width = min(containerWidth * 0.72, 560)
        } else {
            // Landscape/square shot on a portrait phone: nearly
            // full width and short, exactly like the image.
            width = min(containerWidth * 0.88, 560)
        }
        var height = width / aspect
        if height > _maxCardHeight {
            height = _maxCardHeight
            width = height * aspect
        }
        return CGSize(width: width, height: height)
    }

    /// The strip is as tall as its tallest card: all-landscape
    /// sets collapse to a short wide strip, mixed sets keep the
    /// portrait height with landscape cards top-aligned.
    private var _stripHeight: CGFloat {
        screenshotURLs
            .map { _cardSize(url: $0, containerWidth: _containerWidth).height }
            .max() ?? _maxCardHeight
    }

    var body: some View {
        _scrollView
            .frame(height: _stripHeight)
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { _containerWidth = geometry.size.width }
                        .onChange(of: geometry.size.width) { width in
                            _containerWidth = width
                        }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: _stripHeight)
            .animation(.easeInOut(duration: 0.25), value: _aspects)
    }

    @ViewBuilder
    private var _scrollView: some View {
        let scrollView = ScrollView(.horizontal, showsIndicators: false) {
            _stack
        }
        if #available(iOS 17.0, *) {
            scrollView
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, Self._inset, for: .scrollContent)
        } else {
            scrollView
        }
    }

    @ViewBuilder
    private var _stack: some View {
        let stack = LazyHStack(alignment: .top, spacing: Self._spacing) {
            ForEach(screenshotURLs.indices, id: \.self) { index in
                _card(url: screenshotURLs[index], index: index)
            }
        }
        if #available(iOS 17.0, *) {
            stack.scrollTargetLayout()
        } else {
            // No contentMargins before iOS 17: pad the strip instead.
            stack.padding(.horizontal, Self._inset)
        }
    }

    @ViewBuilder
    private func _card(url: URL, index: Int) -> some View {
        let size = _cardSize(url: url, containerWidth: _containerWidth)
        Button {
            onSelect(index)
        } label: {
            LazyImage(url: url) { state in
                if let image = state.image {
                    // Fit, never fill: the whole screenshot shows,
                    // no crop and no stretch, whatever its aspect.
                    image
                        .resizable()
                        .scaledToFit()
                } else {
                    ZStack {
                        Color(.tertiarySystemFill)
                        ProgressView()
                    }
                }
            }
            // Constant decode width: resizing the card (aspect
            // learned, rotation) must not restart the load.
            .processors([.resize(width: 900)])
            // Nuke 12's LazyImage reports completion as a
            // Result wrapping the same response.
            .onCompletion { result in
                guard case .success(let response) = result else { return }
                let imageSize = response.container.image.size
                guard imageSize.width > 0, imageSize.height > 0 else { return }
                let aspect = imageSize.width / imageSize.height
                if abs((_aspects[url] ?? 0) - aspect) > 0.02 {
                    _aspects[url] = aspect
                }
            }
            .frame(width: size.width, height: size.height)
            .background(Color(.tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: Self._cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self._cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: Self._cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            String.localized(
                "Screenshot %lld of %lld",
                arguments: index + 1, screenshotURLs.count
            )
        )
    }
}

// MARK: - Fullscreen viewer

/// App Store preview viewer: black backdrop, swipe between screenshots,
/// glass close button, counter pill and page dots. Tap toggles the
/// chrome, dragging down dismisses.
struct ScreenshotPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var _verticalSizeClass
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
                .aspectRatio(_screenshotURLAspect(url) ?? 9.0 / 19.5, contentMode: .fit)
            }
        }
        // Landscape phone: slim vertical padding so a landscape
        // screenshot actually fills the wide screen; portrait
        // keeps the roomy chrome clearance.
        // Cap the decode at screen width: full-size store
        // screenshots decoded at native resolution for every
        // page of the pager.
        .processors([.resize(width: 1170)])
        .padding(.horizontal, _verticalSizeClass == .compact ? 56 : 20)
        .padding(.vertical, _verticalSizeClass == .compact ? 20 : 64)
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
                    .font(.wasm(.subheadline).weight(.semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .wasmGlassSurface(corner: 15, tone: .onDarkSurface)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.wasm(.body).weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .modifier(ClearGlassCircle(tone: .onDark))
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
                .wasmGlassSurface(corner: 15, tone: .onDarkSurface)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .animation(.easeInOut(duration: 0.2), value: _currentIndex)
    }

    private var _dismissDrag: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                if _isVerticalDrag == nil {
                    _isVerticalDrag = abs(value.translation.height) > abs(value.translation.width) * 1.4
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
