//
//  SourceTabBarView.swift
//  RyukSign
//

import SwiftUI
import AltSourceKit
import CoreData

// MARK: - Tab Bar View
struct SourceTabBarView: View {
    static let height: CGFloat = 48
    static let pinsKey = "RyukSign.sourcesPinsTabs"

    let selectedTab: SourceAppsView.SourceTab
    let updateCount: Int
    let onTabSelected: (SourceAppsView.SourceTab) -> Void

    var body: some View {
        Picker("", selection: Binding(
            get: { selectedTab },
            set: { onTabSelected($0) }
        )) {
            Text(verbatim: .localized("All")).tag(SourceAppsView.SourceTab.all)
            Text(verbatim: .localized("Updates") + " (\(updateCount))").tag(SourceAppsView.SourceTab.updates)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .frame(height: Self.height)
    }
}
