//
//  DownloadProgressAttributes.swift
//  RyukSign
//

import Foundation
import ActivityKit

enum DownloadPhase: String, Codable, Hashable {
	case queued
	case downloading
	case paused
	case importing
	case signing
	case installing
	case completed

	var isProcessing: Bool {
		self == .importing || self == .signing
	}

	var icon: String {
		switch self {
		case .queued: return "clock"
		case .downloading: return "arrow.down"
		case .paused: return "pause.fill"
		case .importing: return "shippingbox.fill"
		case .signing: return "signature"
		case .installing: return "square.and.arrow.down"
		case .completed: return "checkmark"
		}
	}
}

#if !targetEnvironment(macCatalyst)
struct DownloadActivityAttributes: ActivityAttributes {
	public struct ContentState: Codable, Hashable {
		var currentDownload: Int
		var totalDownloads: Int
		var overallProgress: Double
		var currentFileName: String
		var appNames: [String]
		var totalBytesDownloaded: Int64
		var totalBytesExpected: Int64
		var bytesPerSecond: Int64
		var lastUpdateTime: Date
		var estimatedCompletionDate: Date?
		var isCompleted: Bool
		var isPaused: Bool
		// Optional so older builds' activities still decode.
		var phase: DownloadPhase?
		/// The app's tint as red, green and blue
		var tint: [Double]?
		var needsReview: Bool?

		var resolvedPhase: DownloadPhase {
			if let phase { return phase }
			if isCompleted { return .completed }
			return isPaused ? .paused : .downloading
		}

		/// Updates are limited to 4 KB, and only the first few names fit on screen anyway
		static func shortened(_ names: [String]) -> [String] {
			names.prefix(4).map { String($0.prefix(40)) }
		}
	}

	var startTime: Date
	/// Signing or installing without a download, optional so older builds' activities still decode
	var isJob: Bool?
}
#endif
