//
//  DownloadItemViews.swift
//  RyukSign
//

import SwiftUI
import Foundation
import NimbleExtensions

struct DetailedMiniDownloadItemView: View {
    let download: Download
    @StateObject private var model = DownloadProgressModel()
    
    var body: some View {
        HStack(spacing: 8) {
            DownloadPhaseRing(phase: model.phase, progress: model.phaseProgress, size: 20, lineWidth: 2)

            if !download.isManual {
                Button(action: {
                    DownloadNavigationHelper.handleAppNameTap(for: download)
                }) {
                    Text(download.fileName)
                        .font(.wasm(.caption2))
                        .lineLimit(1)
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
            } else {
                Text(download.fileName)
                    .font(.wasm(.caption2))
                    .lineLimit(1)
                    .foregroundColor(.secondary)
            }
            
            Spacer()

            Text(verbatim: "\(model.phase.title) \(Int(model.phaseProgress * 100))%")
                .font(.wasm(.caption2).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)

            if download.canCancel {
                Button {
                    DownloadManager.shared.cancelDownload(download)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .accessibilityLabel(String.localized("Cancel"))
                        .font(.wasm(.caption))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Color(uiColor: .quaternarySystemFill).opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .onAppear {
            model.bind(to: download)
        }
    }
}

struct DownloadItemView: View {
    let download: Download
    @StateObject private var model = DownloadProgressModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if !download.isManual {
                        Button(action: {
                            DownloadNavigationHelper.handleAppNameTap(for: download)
                        }) {
                            Text(download.fileName)
                                .font(.wasm(.callout).weight(.semibold))
                                .lineLimit(1)
                                .foregroundColor(.accentColor)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(download.fileName)
                            .font(.wasm(.callout).weight(.semibold))
                            .lineLimit(1)
                            .foregroundColor(.primary)
                    }
                    
                    HStack(spacing: 4) {
                        Image(systemName: model.phase.icon)
                            .font(.wasm(.caption2))
                        Text(model.phase.title)
                            .font(.wasm(.caption))
                    }
                    .foregroundColor(model.phase.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }

                Spacer()

                if download.canCancel {
                    Button {
                        DownloadManager.shared.cancelDownload(download)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .accessibilityLabel(String.localized("Cancel"))
                            .font(.wasm(.title3))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            
            DownloadPhaseBar(phase: model.phase, progress: model.phaseProgress)

            HStack {
                Text("\(Int(model.phaseProgress * 100))%")
                    .font(.wasm(.caption).weight(.medium))
                    .monospacedDigit()

                Spacer()

                if let detail = model.phase.processingDetail {
                    Text(detail)
                        .font(.wasm(.caption))
                        .foregroundColor(.secondary)
                } else if model.showsByteCount {
                    HStack(spacing: 4) {
                        Text(model.bytesDownloaded.formattedByteCount)
                            .animation(.easeOut(duration: 0.2), value: model.bytesDownloaded)
                        Text("of")
                        Text(model.totalBytes.formattedByteCount)
                    }
                    .font(.wasm(.caption))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
                } else if model.phase == .downloading {
                    Text(verbatim: .localized("Starting..."))
                        .font(.wasm(.caption))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            model.bind(to: download)
        }
    }
}
