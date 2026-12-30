//
//  JSONFormatter.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation

enum JSONFormatter {
	/// Only touches whitespace, `JSONSerialization` would shuffle the keys. Expects valid JSON
	static func format(_ json: String) -> String {
		var output = ""
		var depth = 0
		var isInString = false
		var isEscaped = false
		var opened = false

		func breakLine() { output += "\n" + String(repeating: "  ", count: depth) }

		for character in json.unicodeScalars {
			if isInString {
				output.unicodeScalars.append(character)
				if isEscaped { isEscaped = false }
				else if character == "\\" { isEscaped = true }
				else if character == "\"" { isInString = false }
				continue
			}
			if CharacterSet.whitespacesAndNewlines.contains(character) { continue }

			let closes = character == "}" || character == "]"
			if closes { depth -= 1 }
			if opened != closes { breakLine() }
			opened = false

			output.unicodeScalars.append(character)
			switch character {
			case "\"": isInString = true
			case "{", "[":
				depth += 1
				opened = true
			case ",": breakLine()
			case ":": output += " "
			default: break
			}
		}
		return output
	}
}
