//
//  VersionHistoryView.swift
//  RyukSign
//
//  Created by Nagata Asami on 27/7/25.
//

import SwiftUI
import AltSourceKit

// MARK: - VersionHistoryView
struct VersionHistoryView: View {
	@Environment(\.dismiss) var dismiss
	@State private var _pullRefresh = HomePullRefreshModel()
	
    let app: ASRepository.App
    let source: ASRepository
    let versions: [ASRepository.App.Version]
    
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                WasmPullMarker(model: _pullRefresh, space: "wasmVersionHistoryScroll")
                ForEach(versions) { version in
                    AppVersionInfo(
                        version: version.version,
                        date: version.date?.date,
                        description: version.localizedDescription ?? String.localized("No release notes available")
                    )
                    .padding(.horizontal)
                    .background(Color(.systemBackground))
                    .contextMenu {
                        if let downloadURL = version.downloadURL {
                            Button {
                                DownloadManager.shared.startDownload(for: app, from: SourcesViewModel.shared.sourceID(for: source), version: version)
								dismiss()
                            } label: {
                                Label(version.version, systemImage: "arrow.down")
                            }
                            
                            Button {
                                UIPasteboard.general.string = downloadURL.absoluteString
                            } label: {
                                Label(String.localized("Copy Download URL"), systemImage: "doc.on.clipboard")
                            }
                        }
                    }
                    
                    Divider().padding(.horizontal)
                }
            }
            .padding(.top, 8)
        }
        .wasmPullRefresh(model: _pullRefresh, space: "wasmVersionHistoryScroll") {
            await SourcesViewModel.shared.fetchSources(Storage.shared.getSources(), refresh: true)
        }
    }
}

