//
//  RyukSignWidgetExtensionBundle.swift
//  RyukSignWidgetExtension
//
//  Created by Ryuk Dev on 10/8/25.
//

import WidgetKit
import SwiftUI

@main
struct RyukSignWidgetExtensionBundle: WidgetBundle {
    var body: some Widget {
        OverviewWidget()
        CertificateWidget()
        UpdatesWidget()
        DownloadsWidget()
        VPNWidget()
        DownloadLiveActivity()
        if #available(iOS 18.0, *) { VPNControl() }
    }
}
