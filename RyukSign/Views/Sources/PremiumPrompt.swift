//
//  PremiumPrompt.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit
import NimbleExtensions

@MainActor
enum PremiumPrompt {
	static func redeem(prefill: String = "", onSuccess: ((Int) -> Void)? = nil) {
		let premium = PremiumManager.shared
		guard !premium.isWorking, let presenter = _presenter else { return }

		let alert = UIAlertController(
			title: .localized("Premium Access"),
			message: premium.isActive
				? .localized("This adds the key to this device. Your current premium stays until it succeeds.")
				: .localized("Enter your RyukSign API key to unlock premium repositories."),
			preferredStyle: .alert
		)
		alert.addTextField { field in
			field.text = prefill
			field.placeholder = "RYK-XXXX-XXXX-XXXX"
			field.autocapitalizationType = .allCharacters
			field.autocorrectionType = .no
			field.font = .monospacedSystemFont(ofSize: UIFont.systemFontSize, weight: .regular)
		}
		alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: .localized("Redeem Key"), style: .default) { [weak alert] _ in
			guard let key = RyukSignAPI.normalizedKey(alert?.textFields?.first?.text ?? "") else {
				showError(PremiumManager.PremiumError.invalidKey)
				return
			}

			Task {
				do {
					let count = try await premium.redeem(key: key)
					Toast.success(.localized("Added %lld premium repositories", arguments: count))
					onSuccess?(count)
				} catch {
					showError(error)
				}
			}
		})
		alert.preferredAction = alert.actions.last
		presenter.present(alert, animated: true)
	}

	static func showError(_ error: Error) {
		UINotificationFeedbackGenerator().notificationOccurred(.error)

		var actions: [UIAlertAction] = []
		if (error as? PremiumManager.PremiumError)?.isKeyIssue == true {
			actions.append(UIAlertAction(title: .localized("Find My Key"), style: .default) { _ in
				UIApplication.shared.open(RyukSignAPI.findKeyURL)
			})
			actions.append(UIAlertAction(title: .localized("Get a Key"), style: .default) { _ in
				UIApplication.shared.open(RyukSignAPI.shopURL)
			})
		}
		actions.append(UIAlertAction(title: .localized("OK"), style: .cancel))

		guard let presenter = _presenter else { return }
		UIAlertController.showAlert(presenter, title: .localized("Error"), message: error.localizedDescription, actions: actions)
	}

	// Walking into tab children would present on a tab that a deep link is about to hide.
	private static var _presenter: UIViewController? {
		var top = UIApplication.shared.keyWindow?.rootViewController
		while let presented = top?.presentedViewController, !presented.isBeingDismissed {
			top = presented
		}
		return top
	}
}
