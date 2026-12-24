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
		Button(.localized("Cancel")) {
			if isDirty { _isConfirming = true } else { _dismiss() }
		}
		.confirmationDialog(.localized("Unsaved Changes"), isPresented: $_isConfirming, titleVisibility: .visible) {
			Button(.localized("Discard Changes"), role: .destructive) { _dismiss() }
		}
	}
}
