//
//  DebArchive.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

enum DebArchive {
	private static let _dataMembers: Set<String> = ["data.tar.lzma", "data.tar.gz", "data.tar.xz", "data.tar.bz2", "data.tar.zst"]

	static func extractData(from deb: URL, into directory: URL) async throws -> [URL] {
		try FileManager.default.createDirectoryIfNeeded(at: directory)

		var roots: [URL] = []
		for member in try await AR(with: deb).extract() where _dataMembers.contains(member.name) {
			var file = directory.appendingPathComponent(member.name)
			try member.content.write(to: file)
			try extractFile(at: &file)
			try extractFile(at: &file)
			roots.append(file)
		}
		return roots
	}
}
