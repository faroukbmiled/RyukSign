//
//  FileInfoView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import NimbleViews

struct FileInfoView: View {
	let url: URL

	var body: some View {
		NavigationStack {
			TweakInfoView(
				title: url.lastPathComponent,
				fileURL: url,
				type: TweakFileType(fileExtension: url.pathExtension)
			)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
	}
}
