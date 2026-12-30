//
//  Repository.swift
//  Feather
//
//  Created by Lakhan Lothiyi on 19/04/2025.
//

import Foundation
import SwiftUI

// Evidently, every repo is silly, they all have slightly different formats :c
// only altstore repo (ofc) has the correct format.
// we're going to use a defensive approach and try to parse many repos.

// MARK: - Repository

public struct ASRepository: Sendable, Decodable, Hashable, Identifiable {
	// Core data
	public var id: String?
	public var name: String?

	// descriptive fields
	public var subtitle: String?
	public var description: String?
	public var website: URL?
	public var iconURL: URL?
	public var headerURL: URL?
	public var tintColor: Color?

	// special fields
	public var patreonURL: URL?
	public var userInfo: UserInfo?

	// apps, news etc.
	public var apps: [App]
	public var featuredApps: [App.ID]?
	public var news: [News]?

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.id = try container.decodeIfPresent(String.self, forKey: .id)
		self.name = try container.decodeIfPresent(String.self, forKey: .name)

		self.subtitle = try container.decodeIfPresent(
			String.self,
			forKey: .subtitle
		)
		self.description = try container.decodeIfPresent(
			String.self,
			forKey: .description
		)
		self.website = try container.decodeIfPresent(URL.self, forKey: .website)
		self.iconURL = try container.decodeIfPresent(
			URL.self,
			forKey: .iconURL
		)
		self.headerURL = try container.decodeIfPresent(
			URL.self,
			forKey: .headerURL
		)
		self.tintColor =
			try container.decodeIfPresent(Color.self, forKey: .tintColor)

		let patreonString = try container.decodeIfPresent(String.self, forKey: .patreonURL)
		
		// another case of inconsistent altstore stuff
		if
			let string = patreonString,
			!string.isEmpty,
			let url = URL(string: string)
		{
			self.patreonURL = url
		} else {
			self.patreonURL = nil
		}

		self.userInfo = try container.decodeIfPresent(
			UserInfo.self,
			forKey: .userInfo
		)

		let decodedApps = try container.decodeIfPresent([App].self, forKey: .apps)
		guard
			let apps = decodedApps,
			!apps.isEmpty
		else {
			throw NSError(
				domain: "FeatherSources",
				code: 44521,
				userInfo: [
					NSLocalizedDescriptionKey: "This source does not contain any apps."
				]
			)
		}
		
		self.apps = apps
		self.featuredApps =
			try container.decodeIfPresent([App.ID].self, forKey: .featuredApps) ?? []
		self.news = try container.decodeIfPresent([News].self, forKey: .news) ?? []
	}

	public enum CodingKeys: String, CodingKey {
		case id = "identifier"
		case name,
			 subtitle,
			 description,
			 website,
			 patreonURL,
			 userInfo,
			 iconURL,
			 headerURL,
			 tintColor,
			 apps,
			 featuredApps,
			 news
	}
	
	/// Memberwise init for restoring a persisted Home snapshot
	/// entry without a JSON round-trip per shelf row.
	public init(
		id: String? = nil, name: String? = nil,
		subtitle: String? = nil, description: String? = nil,
		website: URL? = nil, iconURL: URL? = nil,
		headerURL: URL? = nil, apps: [App] = [],
		featuredApps: [App.ID]? = [], news: [News]? = []
	) {
		self.id = id
		self.name = name
		self.subtitle = subtitle
		self.description = description
		self.website = website
		self.iconURL = iconURL
		self.headerURL = headerURL
		self.apps = apps
		self.featuredApps = featuredApps
		self.news = news
	}

	public var currentIconURL: URL? {
		iconURL ?? apps.first?.iconURL
	}

	//	func encode(to encoder: any Encoder) throws {
	//		var container = encoder.container(keyedBy: CodingKeys.self)
	//		try container.encode(id, forKey: .id)
	//		try container.encode(name, forKey: .name)
	//
	//		try container.encodeIfPresent(subtitle, forKey: .subtitle)
	//		try container.encodeIfPresent(description, forKey: .description)
	//		try container.encodeIfPresent(website, forKey: .website)
	//
	//		try container.encodeIfPresent(patreonURL, forKey: .patreonURL)
	//		try container.encodeIfPresent(userInfo, forKey: .userInfo)
	//
	//		try container.encodeIfPresent(apps, forKey: .apps)
	//		try container.encodeIfPresent(featuredApps, forKey: .featuredApps)
	//		try container.encodeIfPresent(news, forKey: .news)
	//	}
}

// MARK: - App

extension ASRepository {
	public struct App: Sendable, Decodable, Hashable, Identifiable {
		public var uuid = UUID()
		
		public var id: String?
		public var name: String?

		public var subtitle: String?
		public var description: String?

		public var developer: String?

		public var versions: [Version]?

		public var version: String?

		public var versionDate: DateParsed?
		
		public var date: DateParsed?

		public var versionDescription: String?

		public var downloadURL: URL?

		public var localizedDescription: String?

		public var iconURL: URL?

		/// App banner/header artwork when the source ships
		/// one (bannerURL / bannerImage / banner /
		/// headerImage / headerURL / featuredImage /
		/// heroImage / tintImage in source JSON).
		public var bannerURL: URL?

		public var tintColor: Color?

		public var size: Int64?

		public var category: String?

		public var beta: Bool?

		public var permissions: [Permission]?

		public var appPermissions: AppPermissions?

		public var screenshots: Screenshots?

		public var screenshotURLs: [URL]?
		
		public var marketplaceID: String?
		/// Real download count when the source provides one
		/// (GitHub release assets, or downloadCount/downloads/
		/// download_count/totalDownloads in source JSON).
		public var downloadCount: Int64?

		public struct Screenshots: Decodable, Hashable, Sendable {
			public var iPhone: [URL]?
			public var iPad: [URL]?

			/// One screenshot entry: a plain URL string, or an object
			/// `{imageURL|url, width, height}`.
			struct Entry: Decodable {
				var url: URL?

				init(from decoder: any Decoder) throws {
					let single = try decoder.singleValueContainer()
					if let string = try? single.decode(String.self) {
						url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines))
						return
					}
					let keyed = try decoder.container(keyedBy: DynamicKey.self)
					for key in ["imageURL", "url", "image", "src"] {
						if let string = try? keyed.decode(String.self, forKey: DynamicKey(key)),
							let parsed = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) {
							url = parsed
							return
						}
					}
					url = nil
				}
			}

			struct DynamicKey: CodingKey {
				var stringValue: String
				var intValue: Int? { nil }
				init(_ string: String) { stringValue = string }
				init?(stringValue: String) { self.stringValue = stringValue }
				init?(intValue: Int) { nil }
			}

			static func urls(from entries: [Entry]?) -> [URL] {
				(entries ?? []).compactMap(\.url).filter { $0.scheme != nil }
			}

			public init(from decoder: any Decoder) throws {
				// Formats seen in the wild:
				// 1. ["https://…", …]
				// 2. [{imageURL, width, height}, …] (or {url, …}), mixed with 1
				// 3. {"iphone": […], "ipad": […]} with either entry type,
				//    keys in any case (iphone/iPhone/iPHONE…)
				let single = try decoder.singleValueContainer()
				if let entries = try? single.decode([Entry].self) {
					self.iPhone = Self.urls(from: entries)
					self.iPad = []
					return
				}
				let keyed = try decoder.container(keyedBy: DynamicKey.self)
				var phone: [URL] = []
				var pad: [URL] = []
				for key in keyed.allKeys {
					let entries = try? keyed.decode([Entry].self, forKey: key)
					switch key.stringValue.lowercased() {
					case "iphone", "phone", "ios":
						phone += Self.urls(from: entries)
					case "ipad", "tablet":
						pad += Self.urls(from: entries)
					default:
						// Unknown device bucket: still show its screenshots.
						phone += Self.urls(from: entries)
					}
				}
				self.iPhone = phone
				self.iPad = pad
			}
		}

		/// Memberwise init for Home snapshot restore.
		public init(
			id: String? = nil, name: String? = nil,
			subtitle: String? = nil, description: String? = nil,
			developer: String? = nil, version: String? = nil,
			versionDate: DateParsed? = nil, downloadURL: URL? = nil,
			localizedDescription: String? = nil, iconURL: URL? = nil,
			bannerURL: URL? = nil,
			size: Int64? = nil, category: String? = nil,
			beta: Bool? = nil, screenshotURLs: [URL]? = nil,
			downloadCount: Int64? = nil
		) {
			self.id = id
			self.name = name
			self.subtitle = subtitle
			self.description = description
			self.developer = developer
			self.version = version
			self.versionDate = versionDate
			self.downloadURL = downloadURL
			self.localizedDescription = localizedDescription
			self.iconURL = iconURL
			self.bannerURL = bannerURL
			self.size = size
			self.category = category
			self.beta = beta
			self.screenshotURLs = screenshotURLs
			self.downloadCount = downloadCount
		}

		public init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.id = try container.decodeIfPresent(String.self, forKey: .id)
			self.name = try container.decodeIfPresent(String.self, forKey: .name)

			self.subtitle = try container.decodeIfPresent(
				String.self,
				forKey: .subtitle
			)
			self.description = try container.decodeIfPresent(
				String.self,
				forKey: .description
			)

			self.developer = try container.decodeIfPresent(String.self, forKey: .developer)

			self.versions = try container.decodeIfPresent(
				[Version].self,
				forKey: .versions
			)

			self.version = try container.decodeIfPresent(
				String.self,
				forKey: .version
			)

			self.versionDate = try container.decodeIfPresent(
				DateParsed.self,
				forKey: .versionDate
			)
			
			self.date = try container.decodeIfPresent(
				DateParsed.self,
				forKey: .date
			)

			self.versionDescription = try container.decodeIfPresent(
				String.self,
				forKey: .versionDescription
			)

			self.downloadURL = try container.decodeIfPresent(URL.self, forKey: .downloadURL)

			self.localizedDescription =
				try container.decodeIfPresent(
					String.self,
					forKey: .localizedDescription
				)

			self.iconURL = try container.decode(URL.self, forKey: .iconURL)

			// Banner/header artwork under any of its source
			// spellings; first valid http(s) URL wins.
			self.bannerURL = nil
			if let dynamic = try? decoder.container(keyedBy: Screenshots.DynamicKey.self) {
				for key in ["bannerURL", "bannerImage", "banner",
							"headerImage", "headerURL", "featuredImage",
							"heroImage", "tintImage"] {
					if let raw = try? dynamic.decode(String.self, forKey: Screenshots.DynamicKey(key)),
					   let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
					   url.scheme == "http" || url.scheme == "https" {
						self.bannerURL = url
						break
					}
				}
			}

			self.tintColor =
				try container.decodeIfPresent(Color.self, forKey: .tintColor)

			self.size =
				(try? container.decodeIfPresent(Int64.self, forKey: .size))
				?? (try? container.decodeIfPresent(String.self, forKey: .size))
				.flatMap { Int64($0) }

			self.category = try container.decodeIfPresent(
				String.self,
				forKey: .category
			)

			self.beta =
				(try? container.decodeIfPresent(Bool.self, forKey: .beta)) ?? false

			func count(_ key: CodingKeys) -> Int64? {
				(try? container.decodeIfPresent(Int64.self, forKey: key)) ?? nil
					?? ((try? container.decodeIfPresent(String.self, forKey: key)) ?? nil)
						.flatMap { Int64($0.filter { $0.isNumber }) }
			}
			self.downloadCount = count(.downloadCount) ?? count(.downloads)
				?? count(.downloadCountSnake) ?? count(.totalDownloads)

			self.permissions = try container.decodeIfPresent(
				[Permission].self,
				forKey: .permissions
			)
			self.appPermissions = try container.decodeIfPresent(
				AppPermissions.self,
				forKey: .appPermissions
			)

			self.screenshots = try container.decodeIfPresent(
				Screenshots.self,
				forKey: .screenshots
			)

			// screenshotURLs is usually [String], but some sources put
			// {imageURL,…} objects or a device dictionary here too.
			if let urls = try? container.decodeIfPresent([URL].self, forKey: .screenshotURLs) {
				self.screenshotURLs = urls
			} else if let shots = try? container.decodeIfPresent(Screenshots.self, forKey: .screenshotURLs) {
				self.screenshotURLs = (shots.iPhone ?? []) + (shots.iPad ?? [])
			} else {
				self.screenshotURLs = nil
			}
			
			if
				let marketplaceID = try container.decodeIfPresent(String.self, forKey: .marketplaceID),
				!marketplaceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			{
				throw NSError(
					domain: "FeatherSources",
					code: 112789, userInfo: [NSLocalizedDescriptionKey: "AltStore PAL repositories aren't supported: \(id ?? "")"]
				)
			}
		}

		//		func encode(to encoder: any Encoder) throws {
		//			var container = encoder.container(keyedBy: CodingKeys.self)
		//			try container.encode(id, forKey: .id)
		//			try container.encode(name, forKey: .name)
		//
		//			try container.encodeIfPresent(subtitle, forKey: .subtitle)
		//			try container.encodeIfPresent(description, forKey: .description)
		//
		//			try container.encode(developer, forKey: .developer)
		//
		//			try container.encode(versions, forKey: .versions)
		//
		//			try container.encode(version, forKey: .version)
		//
		//			try container.encode(versionDate, forKey: .versionDate)
		//
		//			try container.encodeIfPresent(versionDescription, forKey: .versionDescription)
		//
		//			try container.encode(downloadURL, forKey: .downloadURL)
		//
		//			try container.encode(localizedDescription, forKey: .localizedDescription)
		//
		//			try container.encode(iconURL, forKey: .iconURL)
		//
		//			try container.encodeIfPresent(tintColor, forKey: .tintColor)
		//
		//			if let size = size {
		//				try container.encode(size, forKey: .size)
		//			}
		//
		//			try container.encode(category, forKey: .category)
		//			try container.encode(beta, forKey: .beta)
		//
		//			// try container.encode(permissions, forKey: .permissions)
		//			// try container.encode(appPermissions, forKey: .appPermissions)
		//
		//			try container.encode(screenshots, forKey: .screenshots)
		//		}

		public enum CodingKeys: String, CodingKey {
			case id = "bundleIdentifier"
			case name, subtitle, description
			case developer = "developerName"
			case versions, version, versionDate, date, versionDescription, downloadURL,
				localizedDescription, iconURL, tintColor, size, category, beta
			case permissions, appPermissions
			case screenshots, screenshotURLs
			case marketplaceID
			case downloadCount, downloads, totalDownloads
			case downloadCountSnake = "download_count"
		}
		
		public var currentAppVersion: Version? {
			versions?.first
		}
		
		public var currentName: String {
			var name = [name, id]
				.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
				.first { !$0.isEmpty } ?? "Unknown"
			
			if let id, id.hasSuffix("Beta") {
				name += " (BETA)"
			}
			
			return name
		}
		
		public var currentVersion: String? {
			currentAppVersion?.version ?? version
		}
		
		public var currentDownloadUrl: URL? {
			currentAppVersion?.downloadURL ?? downloadURL
		}
		
		public var currentDate: DateParsed? {
			currentAppVersion?.date ?? versionDate ?? date
		}
		
		/// Best known real download count: app-level, else the
		/// sum across versions that carry one.
		public var currentDownloadCount: Int64? {
			if let downloadCount, downloadCount > 0 { return downloadCount }
			let versions = (versions ?? []).compactMap(\.downloadCount).filter { $0 > 0 }
			return versions.isEmpty ? nil : versions.reduce(0, +)
		}

		public var currentDescription: String? {
			subtitle ?? localizedDescription
		}

		/// All screenshots from every field/format, de-duplicated,
		/// iPhone first. This is what the detail page shows.
		public var currentScreenshotURLs: [URL] {
			var seen = Set<String>()
			var result: [URL] = []
			for url in (screenshotURLs ?? [])
				+ (screenshots?.iPhone ?? [])
				+ (screenshots?.iPad ?? []) {
				if seen.insert(url.absoluteString).inserted {
					result.append(url)
				}
			}
			return result
		}
		
		/// First screenshot only, without building the full
		/// de-duplicated list: Home rows/hero ask this on every
		/// render and for every catalog app on every rebuild,
		/// where allocating a Set + array per app was pure churn.
		public var firstScreenshotURL: URL? {
			screenshotURLs?.first ?? screenshots?.iPhone?.first ?? screenshots?.iPad?.first
		}

		// "UNIQUE" hahaha
		public var currentUniqueId: String {
			"\(id ?? uuid.uuidString).\(downloadURL?.absoluteString ?? uuid.uuidString)"
		}

		public struct Version: Decodable, Hashable, Identifiable, Comparable, Sendable {
			public var id: String { version + (build ?? "") }
			public var version: String
			public var build: String?
			public var date: DateParsed?
			public var localizedDescription: String?
			public var downloadURL: URL?
			public var size: UInt?
			public var minOSVersion: OSVersion?
			public var downloadCount: Int64?

			public init(from decoder: any Decoder) throws {
				let container = try decoder.container(keyedBy: CodingKeys.self)
				self.version = try container.decode(String.self, forKey: .version)
				self.build = try container.decodeIfPresent(
					String.self,
					forKey: .build
				)
				self.date = try? container.decodeIfPresent(
					DateParsed.self,
					forKey: .date
				)
				self.localizedDescription =
					try container.decodeIfPresent(
						String.self,
						forKey: .localizedDescription
					)
				self.downloadURL = try container.decodeIfPresent(
					URL.self,
					forKey: .downloadURL
				)
				self.size =
					(try? container.decodeIfPresent(UInt.self, forKey: .size))
					?? (try? container.decodeIfPresent(String.self, forKey: .size))
					.flatMap { UInt($0) }
				self.minOSVersion = try container.decodeIfPresent(
					OSVersion.self,
					forKey: .minOSVersion
				)
				self.downloadCount =
					((try? container.decodeIfPresent(Int64.self, forKey: .downloadCount)) ?? nil)
					?? ((try? container.decodeIfPresent(Int64.self, forKey: .downloadCountSnake)) ?? nil)
			}

			static public func < (lhs: Self, rhs: Self) -> Bool {
				// compare id
				lhs.id < rhs.id
			}

			public enum CodingKeys: String, CodingKey {
				case version
				case build = "buildVersion"
				case date, localizedDescription, downloadURL, size, minOSVersion, downloadCount
				case downloadCountSnake = "download_count"
			}
		}
	}
}

// MARK: - News

extension ASRepository {
	public struct News: Sendable, Decodable, Hashable, Identifiable {
		public struct Button: Sendable, Decodable, Hashable, Identifiable {
			public var title: String
			public var url: URL
			public var id: String { title + url.absoluteString }
		}

		public var id: String
		public var title: String
		public var caption: String
		public var tintColor: Color?
		public var imageURL: URL?
		public var url: URL?
		public var appID: App.ID?
		public var date: DateParsed?
		public var notify: Bool
		// Rich news (FlareStore-style expanded fields, all optional)
		public var darkImageURL: URL?
		public var imageURLs: [URL]
		public var buttons: [Button]
		public var pinned: Bool
		public var startDate: DateParsed?
		public var endDate: DateParsed?

		/// Banner first, then gallery images, de-duplicated. GIF URLs included.
		public var allImageURLs: [URL] {
			var seen: Set<URL> = []
			return ([imageURL].compactMap { $0 } + imageURLs).filter { seen.insert($0).inserted }
		}

		public func bannerURL(dark: Bool) -> URL? {
			(dark ? darkImageURL : nil) ?? allImageURLs.first
		}

		public func isVisible(at now: Date = .now) -> Bool {
			if let startDate, now < startDate.date { return false }
			if let endDate, now > endDate.date { return false }
			return true
		}

		/// Memberwise init for Home snapshot restore.
		public init(
			id: String, title: String, caption: String,
			imageURL: URL? = nil, url: URL? = nil,
			appID: App.ID? = nil, date: DateParsed? = nil,
			notify: Bool = false, darkImageURL: URL? = nil,
			imageURLs: [URL] = [], pinned: Bool = false
		) {
			self.id = id
			self.title = title
			self.caption = caption
			self.imageURL = imageURL
			self.url = url
			self.appID = appID
			self.date = date
			self.notify = notify
			self.darkImageURL = darkImageURL
			self.imageURLs = imageURLs
			self.buttons = []
			self.pinned = pinned
		}

		public init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.id = try container.decode(String.self, forKey: .id)
			self.title = try container.decode(String.self, forKey: .title)
			self.caption = try container.decode(String.self, forKey: .caption)
			self.tintColor = try container.decodeIfPresent(
				Color.self,
				forKey: .tintColor
			)
			self.imageURL = try container.decodeIfPresent(URL.self, forKey: .imageURL)
			self.url = try container.decodeIfPresent(URL.self, forKey: .url)
			self.appID = try container.decodeIfPresent(App.ID.self, forKey: .appID)
			self.date = try container.decodeIfPresent(DateParsed.self, forKey: .date)
			self.notify =
				try container.decodeIfPresent(Bool.self, forKey: .notify) ?? false
			self.darkImageURL = try? container.decodeIfPresent(URL.self, forKey: .darkImageURL)
			let gallery = (try? container.decodeIfPresent([URL].self, forKey: .imageURLs)) ?? nil
			let images = (try? container.decodeIfPresent([URL].self, forKey: .images)) ?? nil
			let galleryAlt = (try? container.decodeIfPresent([URL].self, forKey: .gallery)) ?? nil
			self.imageURLs = gallery ?? images ?? galleryAlt ?? []
			self.buttons = ((try? container.decodeIfPresent([Button].self, forKey: .buttons)) ?? nil) ?? []
			self.pinned = ((try? container.decodeIfPresent(Bool.self, forKey: .pinned)) ?? nil) ?? false
			self.startDate = (try? container.decodeIfPresent(DateParsed.self, forKey: .startDate))
				?? (try? container.decodeIfPresent(DateParsed.self, forKey: .showFrom)) ?? nil
			self.endDate = (try? container.decodeIfPresent(DateParsed.self, forKey: .endDate))
				?? (try? container.decodeIfPresent(DateParsed.self, forKey: .showUntil)) ?? nil
		}

		public enum CodingKeys: String, CodingKey {
			case id = "identifier"
			case title, caption, tintColor, imageURL, url, appID, date, notify
			case darkImageURL, imageURLs, images, gallery, buttons, pinned
			case startDate, endDate, showFrom, showUntil
		}
	}
}

extension ASRepository {
	public struct Permission: Decodable, Hashable, Sendable {
		public var type: String
		public var usageDescription: String
	}
}

extension ASRepository {
	public struct AppPermissions: Decodable, Hashable, Sendable {
		public var entitlements: [Entitlement]?
		public var privacy: [Privacy]?

		public struct Entitlement: Decodable, Hashable, Sendable {
			public var name: String

			public init(from decoder: any Decoder) throws {
				let container = try decoder.singleValueContainer()
				self.name = try container.decode(String.self)
			}
		}

		public struct Privacy: Decodable, Hashable, Sendable {
			public var name: String
			public var usageDescription: String
		}

		public struct PrivacyDictionary: Decodable, Hashable, Sendable {
			private var _permissions: [String: String]
			
			public var privacyArray: [Privacy] {
				_permissions.map { Privacy(name: $0.key, usageDescription: $0.value) }
			}
			
			public init(from decoder: any Decoder) throws {
				let container = try decoder.singleValueContainer()
				self._permissions = try container.decode([String: String].self)
			}
		}

		public init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			self.entitlements = try? container.decodeIfPresent(
				[Entitlement].self,
				forKey: .entitlements
			)
			// some people are silly and are using empty dictionaries instead of empty arrays so lets ignore decoding errors
			self.privacy = try? container.decodeIfPresent(
				[Privacy].self,
				forKey: .privacy
			)
			// lets not ignore the silly people
			if self.privacy == nil {
				if let privacyDict = try? container.decodeIfPresent(
					PrivacyDictionary.self,
					forKey: .privacy
				) {
					self.privacy = privacyDict.privacyArray
				}
			}
		}

		public enum CodingKeys: String, CodingKey {
			case entitlements
			case privacy
		}
	}
}

extension ASRepository {
	public struct UserInfo: Decodable, Hashable, Sendable {
		public var patreonAccessToken: String?
	}
}

// MARK: - DateParsed

// everyone keeps using different formats for dates, even altstore

// taken from meret
public struct DateParsed: Codable, Equatable, Hashable, Comparable, Sendable {
	public let date: Date
	public let rawDate: RawDate
	
	public enum RawDate: Decodable, Hashable, Sendable {
		case number(Double)
		case string(String)
	}
	
	// ISO8601 formatters (more accurate for machine-generated dates)
	private static let isoFormatters: [ISO8601DateFormatter] = [
		{
			let formatter = ISO8601DateFormatter()
			formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
			return formatter
		}(),
		{
			let formatter = ISO8601DateFormatter()
			formatter.formatOptions = [.withInternetDateTime]
			return formatter
		}()
	]
	
	// legacy formatters
	private static let formatters: [DateFormatter] = {
		let locale = Locale(identifier: "en_US_POSIX")
		let tz = TimeZone(secondsFromGMT: 0)
		
		return [
			"yyyy-MM-dd'T'HH:mm:ss.SSSZ",
			"yyyy-MM-dd'T'HH:mm:ssZ",
			"yyyy-MM-dd'T'HH:mm:ss",
			"yyyy-MM-dd'T'HH:mm",
			"yyyy-MM-dd",
			"EEE, dd MMM yyyy HH:mm:ss zzz", // RFC1123
			"EEE MMM dd HH:mm:ss Z yyyy",    // Twitter
			"yyyy-MM-dd HH:mm:ss",
		].map {
			let formatter = DateFormatter()
			formatter.dateFormat = $0
			formatter.locale = locale
			formatter.timeZone = tz
			return formatter
		}
	}()
	
	public init(date: Date) {
		self.date = date
		self.rawDate = .number(date.timeIntervalSince1970)
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.singleValueContainer()
		
		// prevent nil
		if container.decodeNil() {
			throw DecodingError.valueNotFound(
				Date.self,
				.init(
					codingPath: decoder.codingPath,
					debugDescription: "Found nil for date. Mark the date optional."
				)
			)
		}
		
		// timestamp (e.g., 1699999999.0)
		if let timestamp = try? container.decode(Double.self) {
			self.date = Date(timeIntervalSince1970: timestamp)
			self.rawDate = .number(timestamp)
			return
		}
		
		// string formats
		let dateString = try container.decode(String.self).trimmingCharacters(in: .whitespacesAndNewlines)
		self.rawDate = .string(dateString)
		
		// Most repos write plain days, the formatters below only get there after six misses
		if dateString.utf8.count == 10, let day = try? Date(dateString, strategy: .iso8601.year().month().day()) {
			self.date = day
			return
		}

		// ISO8601 formatters
		for formatter in Self.isoFormatters {
			if let date = formatter.date(from: dateString) {
				self.date = date
				return
			}
		}
		
		// legacy formatters
		for formatter in Self.formatters {
			if let date = formatter.date(from: dateString) {
				self.date = date
				return
			}
		}
		
		// numeric timestamp string
		if let timestamp = Double(dateString) {
			self.date = Date(timeIntervalSince1970: timestamp)
			return
		}
		
		throw DecodingError.dataCorruptedError(
			in: container,
			debugDescription: "Failed to decode date from: \(dateString)"
		)
	}
	
	public func encode(to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(date)
	}
	
	public static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.date == rhs.date
	}
	
	public static func < (lhs: Self, rhs: Self) -> Bool {
		lhs.date < rhs.date
	}
}


public struct OSVersion: Decodable, Hashable, CustomStringConvertible, Sendable {
	public var description: String {
		return "\(majorVersion).\(minorVersion).\(patchVersion)"
	}

	public var majorVersion: UInt
	public var minorVersion: UInt
	public var patchVersion: UInt

	public init(from decoder: any Decoder) throws {
		let container = try decoder.singleValueContainer()
		let versionString = try container.decode(String.self)

		let components = versionString.split(separator: ".").compactMap { UInt($0) }

		self.majorVersion = components[safe: 0] ?? 0
		self.minorVersion = components[safe: 1] ?? 0
		self.patchVersion = components[safe: 2] ?? 0
	}
}
