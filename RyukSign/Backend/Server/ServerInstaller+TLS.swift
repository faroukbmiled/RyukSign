//
//  Server+TLS.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import NIOSSL
import NIOTLS
import Vapor
import SystemConfiguration.CaptiveNetwork

// MARK: - Class extension: TLS/Setup
extension ServerInstaller {
	// MARK: Setup
	static let env: Environment = {
		var env = try! Environment.detect()
		try! LoggingSystem.bootstrap(from: &env)
		return env
	}()
	
	func setupApp(port: Int) throws -> Application {
		let app = Application(Self.env)
		app.threadPool = .init(numberOfThreads: 1)
		
		if getServerMethod() != 1 {
			if let tls = try tls() {
				app.http.server.configuration.tlsConfiguration = tls
			} else {
				FileLogger.error("no certificate found, serving plain HTTP on an https:// url — iOS will refuse this", category: "install")
			}
		}
		
		app.http.server.configuration.hostname = sni()
		app.http.server.configuration.tcpNoDelay = true
		// .localhost names resolve to ::1 before 127.0.0.1, so listen dual stack for them.
		let anyAddress = getServerMethod() == 0 && LocalCertificate.isEnabled ? "::" : "0.0.0.0"
		app.http.server.configuration.address = .hostname(anyAddress, port: port)
		app.http.server.configuration.port = port
		app.routes.defaultMaxBodySize = "128mb"
		app.routes.caseInsensitive = false
		
		return app
	}
	
	// MARK: Files/IP
	func sni() -> String {
		let localhost = "127.0.0.1"
		
		if getServerMethod() == 1 {
			return !self.getIPFix()
			? (Self.getLocalAddress() ?? localhost)
			: localhost
		} else if LocalCertificate.isEnabled {
			return LocalCertificate.host
		} else {
			return pack?.host ?? localhost
		}
	}
	
	func tls() throws -> TLSConfiguration? {
		let chain: [NIOSSLCertificate]
		let key: NIOSSLPrivateKey

		if LocalCertificate.isEnabled {
			try LocalCertificate.prepare()
			chain = try NIOSSLCertificate.fromPEMFile(LocalCertificate.chainURL.path)
			key = try NIOSSLPrivateKey(file: LocalCertificate.keyURL.path, format: .pem)
			FileLogger.log("cert=on device", category: "install")
		} else {
			guard let pack else { return nil }
			chain = try NIOSSLCertificate.fromPEMBytes(Array(pack.chain.utf8))
			key = try NIOSSLPrivateKey(bytes: Array(pack.key.utf8), format: .pem)
			FileLogger.log("cert=\(pack.host) expires=\(pack.expires)", category: "install")
		}

		return TLSConfiguration.makeServerConfiguration(
			certificateChain: chain.map { .certificate($0) },
			privateKey: .privateKey(key)
		)
	}
}

extension ServerInstaller {
	static func resolve(_ host: String) -> [String] {
		var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM,
							 ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
		var result: UnsafeMutablePointer<addrinfo>?
		guard getaddrinfo(host, nil, &hints, &result) == 0, let head = result else { return [] }
		defer { freeaddrinfo(head) }

		var addresses: [String] = []
		var node: UnsafeMutablePointer<addrinfo>? = head
		while let current = node {
			var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			if getnameinfo(current.pointee.ai_addr, current.pointee.ai_addrlen,
						   &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
				addresses.append(String(cString: buffer))
			}
			node = current.pointee.ai_next
		}
		return addresses
	}
	
	static func getLocalAddress() -> String? {
		NetworkInterfaces.localAddress ?? NetworkInterfaces.active().first { $0.value == "pdp_ip0" }?.key
	}
}
