//
//  Storage+Certificate.swift
//  RyukSign
//
//  Created by samara on 16.04.2025.
//

import CoreData
import UIKit.UIImpactFeedbackGenerator
import Zsign

// MARK: - Class extension: certificate
extension Storage {
	func addCertificate(
		uuid: String,
		password: String? = nil,
		nickname: String? = nil,
		ppq: Bool = false,
		expiration: Date,
		isDefault: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		context.performAndWait {
			let generator = UIImpactFeedbackGenerator(style: .light)
		
			let new = CertificatePair(context: context)
			new.uuid = uuid
			new.date = Date()
			new.password = password
			new.ppQCheck = ppq
			new.expiration = expiration
			new.nickname = nickname
			new.isDefault = isDefault
			new.sortIndex = _nextCertificateSortIndex()
			Storage.shared.revokagedCertificate(for: new)
			saveContext()
			CertificateReminders.reschedule()
			generator.impactOccurred()
			completion(nil)
		}
	}
	
	func deleteCertificate(for cert: CertificatePair) {
		if let url = getUuidDirectory(for: cert) {
			try? FileManager.default.removeItem(at: url)
		}
		for key in [Self.selectedCertificateKey, Self.selfUpdateCertificateKey]
		where UserDefaults.standard.string(forKey: key) == cert.uuid {
			UserDefaults.standard.removeObject(forKey: key)
		}
		context.delete(cert)
		saveContext()
		CertificateReminders.reschedule()
	}

	// MARK: Selection

	static let selectedCertificateKey = "feather.selectedCertificate"
	static let selfUpdateCertificateKey = "Feather.selfUpdateCertificate"

	var selectedCertificate: CertificatePair? {
		getAllCertificates().selected(UserDefaults.standard.string(forKey: Self.selectedCertificateKey))
	}

	func certificate(for uuid: String?) -> CertificatePair? {
		guard let uuid, !uuid.isEmpty else { return nil }
		return getAllCertificates().first { $0.uuid == uuid }
	}

	func migrateCertificateSelection() {
		let defaults = UserDefaults.standard
		let certs = getAllCertificates()

		for (old, new) in [("feather.selectedCert", Self.selectedCertificateKey), ("Feather.selfUpdateCertIndex", Self.selfUpdateCertificateKey)] {
			guard let index = defaults.object(forKey: old) as? Int else { continue }
			if certs.indices.contains(index) {
				defaults.set(certs[index].uuid, forKey: new)
			}
			defaults.removeObject(forKey: old)
		}
	}
	
	func revokagedCertificate(for cert: CertificatePair) {
		guard !cert.revoked else { return }
		
		Zsign.checkRevokage(
			provisionPath: Storage.shared.getFile(.provision, from: cert)?.path ?? "",
			p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
			p12Password: cert.password ?? ""
		) { (status, _, _) in
			if status == 1 {
				DispatchQueue.main.async {
					cert.revoked = true
					self.saveContext()
				}
			}
		}
	}
	
	enum FileRequest: String {
		case certificate = "p12"
		case provision = "mobileprovision"
	}
	
	func getFile(_ type: FileRequest, from cert: CertificatePair) -> URL? {
		guard let url = getUuidDirectory(for: cert) else {
			return nil
		}
		
		return FileManager.default.getPath(in: url, for: type.rawValue)
	}
	
	func getProvisionFileDecoded(for cert: CertificatePair) -> Certificate? {
		guard let url = getFile(.provision, from: cert) else {
			return nil
		}
		
		let read = CertificateReader(url)
		return read.decoded
	}
	
	func getUuidDirectory(for cert: CertificatePair) -> URL? {
		guard let uuid = cert.uuid else {
			return nil
		}
		
		return FileManager.default.certificates(uuid)
	}
	
	func getAllCertificates() -> [CertificatePair] {
		let fetchRequest: NSFetchRequest<CertificatePair> = CertificatePair.fetchRequest()
		fetchRequest.sortDescriptors = CertificatePair.sortDescriptors
		return (try? context.fetch(fetchRequest)) ?? []
	}

	func moveCertificates(fromOffsets source: IndexSet, toOffset destination: Int) {
		var certs = getAllCertificates()
		certs.move(fromOffsets: source, toOffset: destination)
		for (index, cert) in certs.enumerated() {
			cert.sortIndex = Int32(index)
		}
		saveContext()
	}

	private func _nextCertificateSortIndex() -> Int32 {
		let request: NSFetchRequest<CertificatePair> = CertificatePair.fetchRequest()
		request.sortDescriptors = CertificatePair.sortDescriptors
		request.fetchLimit = 1
		return ((try? context.fetch(request))?.first?.sortIndex ?? 1) - 1
	}
}

extension CertificatePair {
	static let sortDescriptors = [
		NSSortDescriptor(keyPath: \CertificatePair.sortIndex, ascending: true),
		NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)
	]
}

extension Collection where Element == CertificatePair {
	func selected(_ uuid: String?) -> CertificatePair? {
		first { $0.uuid == uuid } ?? first
	}
}
