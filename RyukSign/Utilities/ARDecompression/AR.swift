//
//  SwiftAR.swift
//  SwiftAR
//
//  Created by nekohaxx on 8/18/24.
//

import Foundation

class AR: NSObject {
	private var _data: Data
	
	init(with url: URL) throws {
		self._data = try Data(contentsOf: url)
		super.init()
	}
	
	func extract() async throws -> [ARFileModel] {
		guard _data.starts(with: [0x21, 0x3c, 0x61, 0x72, 0x63, 0x68, 0x3e, 0x0a]) else {
			throw ARError.badArchive("Invalid magic")
		}
		
		let data = _data.subdata(in: 8..<_data.endIndex)
		
		var offset = 0
		var files: [ARFileModel] = []
		while offset < data.count {
			let fileInfo = try _getFileInfo(data, offset)
			files.append(fileInfo)
			offset += fileInfo.size + 60
			offset += offset % 2
		}
		return files
	}
	
	private func _getFileInfo(_ data: Data, _ offset: Int) throws -> ARFileModel {
		guard offset + 60 <= data.count else {
			throw ARError.badArchive("Invalid header")
		}

		func field(_ start: Int, _ length: Int) -> String {
			_removePadding(String(data: data.subdata(in: offset+start..<offset+start+length), encoding: .ascii) ?? "")
		}

		guard let size = Int(field(48, 10)), size > 0, offset + 60 + size <= data.count else {
			throw ARError.badArchive("Invalid size")
		}
		
		let name = field(0, 16)
		guard name != "" else {
			throw ARError.badArchive("Invalid name")
		}
		
		return ARFileModel(
			name: name,
			modificationDate: Date(timeIntervalSince1970: Double(field(16, 12)) ?? 0),
			ownerId: Int(field(28, 6)) ?? 0,
			groupId: Int(field(34, 6)) ?? 0,
			mode: Int(field(40, 8)) ?? 0,
			size: size,
			content: data.subdata(in: offset+60..<offset+60+size)
		)
	}
	
	private func _removePadding(_ paddedString: String) -> String {
		let data = paddedString.data(using: .utf8)!
		
		guard let firstNonSpaceIndex = data.firstIndex(of: UInt8(ascii: " ")) else {
			return paddedString
		}
		
		let actualData = data[..<firstNonSpaceIndex]
		return String(data: actualData, encoding: .utf8)!
	}
}

enum ARError: Error {
	case badArchive(String)
}
