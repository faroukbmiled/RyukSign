//
//  KeyboardDismiss.swift
//  RyukSign
//

import SwiftUI
import UIKit

extension UIApplication {
	func endEditing() {
		sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
	}
}

extension View {
	func dismissableKeyboard() -> some View {
		self
			.scrollDismissesKeyboard(.interactively)
			// A live responder at teardown leaves the keyboard window and its inset behind on whatever was underneath.
			.onDisappear { UIApplication.shared.endEditing() }
			.toolbar {
				ToolbarItemGroup(placement: .keyboard) {
					Spacer()
					Button {
						UIApplication.shared.endEditing()
					} label: {
						Text(verbatim: String.localized("Done")).fontWeight(.semibold)
					}
				}
			}
	}
}
