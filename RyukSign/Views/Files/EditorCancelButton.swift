//
//  EditorCancelButton.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI

struct EditorCancelButton: View {
	@Environment(\.dismiss) private var _dismiss
	@State private var _isConfirming = false

	let isDirty: Bool

	var body: some View {
		Button(String.localized("Cancel")) {
			if isDirty { _isConfirming = true } else { _dismiss() }
		}
		.tint(.primary)
		.confirmationDialog(String.localized("Unsaved Changes"), isPresented: $_isConfirming, titleVisibility: .visible) {
			Button(String.localized("Discard Changes"), role: .destructive) { _dismiss() }
		}
	}
}
