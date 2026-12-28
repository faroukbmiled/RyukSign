//
//  VariedTabbarView.swift
//  RyukSign
//
//  Created by samara on 11.04.2025.
//
import SwiftUI

struct VariedTabbarView: View {
	init() {}

	// Always the original native tab bar. The separate-tab design
	// only uses the system's own detached round button beside the
	// bar plus its minimize behaviour (see ExtendedTabbarView).
	var body: some View {
		if #available(iOS 18, *) {
			ExtendedTabbarView()
		} else {
			TabbarView()
		}
	}
}
