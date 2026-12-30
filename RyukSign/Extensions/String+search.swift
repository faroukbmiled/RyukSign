//
//  String+search.swift
//  RyukSign
//
//  Created by Ryuk
//

extension String {
	func matches(search query: String) -> Bool {
		query.isEmpty || localizedCaseInsensitiveContains(query)
	}
}
