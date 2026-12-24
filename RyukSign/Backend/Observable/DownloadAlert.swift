//
//  DownloadAlert.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

/// System notifications about downloads, imports and signing, only sent from the background
enum DownloadAlert: String, CaseIterable {
	case finished, problem

	var key: String { "RyukSign.downloadAlert.\(rawValue)" }
	var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
	var mark: String { self == .finished ? "✅" : "❌" }

	var title: String {
		switch self {
		case .finished: .localized("Finished")
		case .problem: .localized("Failed or Paused")
		}
	}

	var systemImage: String {
		switch self {
		case .finished: "checkmark.circle"
		case .problem: "exclamationmark.triangle"
		}
	}
}
