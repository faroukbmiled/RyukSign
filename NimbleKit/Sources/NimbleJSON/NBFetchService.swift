//
//  FetchService.swift
//  Loader
//
//  Created by samara on 14.03.2025.
//

import Foundation
import OSLog

// MARK: - Class
public class NBFetchService {

	private static let log = Logger(subsystem: "com.ryuksign.network", category: "NBFetchService")

	public enum NBFetchServiceError: Error, LocalizedError {
		case invalidURL
		case networkError(Error)
		case noData
		case httpError(Int)
		case parsingError(Error)
		/// 304 to a conditional request: the caller's cached copy is current.
		case notModified

		public var errorDescription: String? {
			switch self {
			case .invalidURL: "The URL is invalid."
			case .networkError(let error): "Network error: \(error.localizedDescription)"
			case .noData: "No data received."
			case .httpError(let code): "Server returned HTTP \(code)."
			case .parsingError(let error): "Failed to parse data: \(error.localizedDescription)"
			case .notModified: "Not modified."
			}
		}
	}

	public init() {}

	/// Dedicated catalog session: many sources share a host
	/// (raw.githubusercontent.com), and the shared session's
	/// per-host cap serialized them behind each other.
	/// No URLCache — callers keep their own catalog cache
	/// with validators, a second copy only wastes disk.
	private static let session: URLSession = {
		let config = URLSessionConfiguration.default
		config.httpMaximumConnectionsPerHost = 12
		config.timeoutIntervalForRequest = 30
		config.timeoutIntervalForResource = 90
		config.waitsForConnectivity = false
		config.requestCachePolicy = .reloadIgnoringLocalCacheData
		config.urlCache = nil
		return URLSession(configuration: config)
	}()
}

// MARK: - Class extension: fetch
extension NBFetchService {
	public func fetch<T: Decodable>(
		from urlString: String,
		headers: [String: String] = [:],
		completion: @escaping (Result<T, Error>) -> Void
	) {
		guard let url = URL(string: urlString) else {
			completion(.failure(NBFetchServiceError.invalidURL))
			return
		}

		fetch(from: url, headers: headers, completion: completion)
	}

	public func fetch<T: Decodable>(
		from url: URL,
		headers: [String: String] = [:],
		/// Validators from the previous response; sent as
		/// If-None-Match / If-Modified-Since so an unchanged
		/// catalog costs a 304 instead of a full download.
		etag: String? = nil,
		lastModified: String? = nil,
		onData: ((Data) -> Void)? = nil,
		/// Raw body plus the response's validators, for callers
		/// that cache the catalog and revalidate it later.
		onResponseData: ((Data, String?, String?) -> Void)? = nil,
		/// Called (with the response's validators) on a 304,
		/// before completion fails with `.notModified`.
		onNotModified: ((String?, String?) -> Void)? = nil,
		completion: @escaping (Result<T, Error>) -> Void
	) {
		DispatchQueue.global(qos: .userInitiated).async {
			// Create URLRequest with gzip support
			var request = URLRequest(url: url)
			request.setValue("gzip, deflate, br", forHTTPHeaderField: "Accept-Encoding")
			request.setValue("application/json", forHTTPHeaderField: "Accept")
			request.cachePolicy = .reloadIgnoringLocalCacheData
			request.timeoutInterval = 30

			// Apply custom headers
			for (key, value) in headers {
				request.setValue(value, forHTTPHeaderField: key)
			}

			// Conditional revalidation (explicit headers win).
			if let etag, request.value(forHTTPHeaderField: "If-None-Match") == nil {
				request.setValue(etag, forHTTPHeaderField: "If-None-Match")
			}
			if let lastModified, request.value(forHTTPHeaderField: "If-Modified-Since") == nil {
				request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
			}

			let task = Self.session.dataTask(with: request) { data, response, error in
			  // Decode off the session's serial delegate queue:
			  // multi-megabyte catalog JSON decoded one-by-one
			  // there, so each finished download waited for
			  // every catalog ahead of it to parse first.
			  DispatchQueue.global(qos: .userInitiated).async {
				if let error = error {
					Self.log.error("Request FAILED \(url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
					completion(.failure(NBFetchServiceError.networkError(error)))
					return
				}

				let httpResponse = response as? HTTPURLResponse
				let statusCode = httpResponse?.statusCode ?? -1
				let responseETag = httpResponse?.value(forHTTPHeaderField: "ETag")
				let responseLastModified = httpResponse?.value(forHTTPHeaderField: "Last-Modified")

				if statusCode == 304 {
					Self.log.debug("Request NOT MODIFIED \(url.absoluteString, privacy: .public)")
					onNotModified?(responseETag, responseLastModified)
					completion(.failure(NBFetchServiceError.notModified))
					return
				}

				guard let data = data else {
					Self.log.error("Request NO DATA \(url.absoluteString, privacy: .public) (HTTP \(statusCode, privacy: .public))")
					completion(.failure(NBFetchServiceError.noData))
					return
				}

				// Non-2xx responses are logged with a body snippet so auth/server
				// rejections (e.g. premium 401/403/422) are visible instead of
				// silently failing to decode and looking like an infinite load.
				if !(200..<300).contains(statusCode) {
					let snippet = String(data: data.prefix(512), encoding: .utf8) ?? "<non-utf8 \(data.count) bytes>"
					Self.log.error("Request HTTP \(statusCode, privacy: .public) \(url.absoluteString, privacy: .public)\nBody: \(snippet, privacy: .public)")
					completion(.failure(NBFetchServiceError.httpError(statusCode)))
					return
				}

				// URLSession automatically decompresses gzip responses,
				// so we can use the data directly
				do {
					let decoder = JSONDecoder()
					let decodedData = try decoder.decode(T.self, from: data)
					Self.log.debug("Request OK (HTTP \(statusCode, privacy: .public)) \(url.absoluteString, privacy: .public)")
					onData?(data)
					onResponseData?(data, responseETag, responseLastModified)
					completion(.success(decodedData))
				} catch {
					let snippet = String(data: data.prefix(512), encoding: .utf8) ?? "<non-utf8 \(data.count) bytes>"
					Self.log.error("Request PARSE FAIL (HTTP \(statusCode, privacy: .public)) \(url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)\nBody: \(snippet, privacy: .public)")
					completion(.failure(NBFetchServiceError.parsingError(error)))
				}
			  }
			}

			task.resume()
		}
	}
}
