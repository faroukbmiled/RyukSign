//
//  Int+Formatted.swift
//  NimbleKit
//
//  Created by samsam on 7/26/25.
//

import Foundation

extension Int64 {
	public var formattedByteCount: String {
		// Same output (.useAll is the default allowedUnits,
		// .file count style) without allocating a formatter
		// for every row that shows a size.
		ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
	}
}
