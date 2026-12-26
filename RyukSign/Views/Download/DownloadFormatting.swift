//
//  DownloadFormatting.swift
//  RyukSign
//

import SwiftUI
import Foundation
import Combine
import NimbleExtensions

extension Int64 {
	var formattedByteCount: String {
		ByteCountFormatter.string(fromByteCount: self, countStyle: .binary)
	}

	var formattedFileSize: String {
		ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
	}
}

// MARK: - Date
extension Date {
    func stripTime() -> Date {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: self)
        return Calendar.current.date(from: components) ?? self
    }
}

struct DownloadNavigationHelper {
    static func handleAppNameTap(for download: Download) {
        AppNavigationManager.shared.navigateToApp(
            appId: download.sourceAppID,
            appName: download.fileName,
            sourceIdentifier: nil
        )
    }
}
