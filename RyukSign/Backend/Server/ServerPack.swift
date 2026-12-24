//
//  ServerPack.swift
//  RyukSign
//
//  Created by Ryuk
//

import Foundation
import SwiftASN1
import X509

struct ServerPack: Decodable {
	let chain: String
	let key: String
	let host: String
	let issued: Date
	let expires: Date

	private enum CodingKeys: String, CodingKey {
		case cert, ca, key1, key2, info
	}

	private struct Info: Decodable {
		struct Name: Decodable {
			let commonName: String
		}

		let domains: Name
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let certificate = try container.decode(String.self, forKey: .cert)
		chain = try certificate + "\n" + container.decode(String.self, forKey: .ca)
		key = try container.decode(String.self, forKey: .key1) + container.decode(String.self, forKey: .key2)

		// A wildcard CN is not a hostname; any concrete label under it both matches the cert and resolves.
		let name = try container.decode(Info.self, forKey: .info).domains.commonName
		host = name.hasPrefix("*.") ? "local" + name.dropFirst() : name

		let leaf = try X509.Certificate(pemEncoded: certificate)
		issued = leaf.notValidBefore
		expires = leaf.notValidAfter
	}
}
