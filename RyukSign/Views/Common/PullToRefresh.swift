//
//  PullToRefresh.swift
//  RyukSign
//
//  Created by S. SHAJON (github.com/shajon-dev) on 17.12.2026
//
//  Shared pull-to-refresh for the list tabs. Most of their work is local and
//  finishes in milliseconds, so the plain `.refreshable` spinner flashes past
//  before it reads as a refresh. This keeps it on screen for a beat without
//  slowing a refresh that genuinely takes longer. The spinner's colour comes
//  from the UIRefreshControl appearance set in RyukSignApp.
//

import SwiftUI
import NimbleExtensions

private let _minimumSpin: UInt64 = 800_000_000

extension View {
	/// `.refreshable` with a tap and a floor on how briefly the spinner may show.
	func nbRefreshable(_ action: @escaping @Sendable () async -> Void) -> some View {
		refreshable {
			await MainActor.run { NBHaptic.tap() }
			async let floor: Void? = try? await Task.sleep(nanoseconds: _minimumSpin)
			await action()
			_ = await floor
		}
	}
}
