//
//  VariedTabbarView.swift
//  RyukSign
//
//  Created by samara on 11.04.2025.
//
import SwiftUI

struct VariedTabbarView: View {
	@ObservedObject private var _prefs = TabBarPreferences.shared

	init() {}

	var body: some View {
		if _prefs.isShrinkedActive {
			ShrinkedTabbarView()
		} else if #available(iOS 18, *) {
			ExtendedTabbarView()
		} else {
			TabbarView()
		}
	}
}
