//
//  SourceAppsDetailView.swift
//  RyukSign
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@ObservedObject var downloadManager = DownloadManager.shared
	@ObservedObject private var appNavigationManager = AppNavigationManager.shared
	@ObservedObject private var _collections = SourceCollections.shared
    @Environment(\.dismiss) private var dismiss
	@State private var _downloadProgress: Double = 0
	@State var cancellable: AnyCancellable? // Combine
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0
	@State private var _appStoreScreenshots: [URL] = []

	/// Source screenshots, falling back to the App Store listing's.
	private var _displayScreenshotURLs: [URL] {
		let own = app.currentScreenshotURLs
		return own.isEmpty ? _appStoreScreenshots : own
	}
	
	var currentDownload: Download? {
		downloadManager.getDownload(by: app.currentUniqueId)
	}
	
	var source: ASRepository
	var app: ASRepository.App
	/// Picks this app instead of downloading it
	var choice: SourceChoice? = nil
	
    var body: some View {
		ScrollView {
			if #available(iOS 18, *) {
				_header().flexibleHeaderContent()
			}
			Color.clear.frame(height: 0)
				.task {
					guard app.currentScreenshotURLs.isEmpty, let bundleId = app.id else { return }
					_appStoreScreenshots = await AppStoreHelper.screenshots(for: bundleId)
				}
			
			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 10) {
					if let iconURL = app.iconURL {
						LazyImage(url: iconURL) { state in
							if let image = state.image {
								image.appIconStyle(size: 111, isCircle: false)
							} else {
								standardIcon
							}
						}
					} else {
						standardIcon
					}

					VStack(alignment: .leading, spacing: 2) {
						Text(app.currentName)
							.font(.title2)
							.fontWeight(.semibold)
							.foregroundColor(.primary)
						Text(app.currentDescription ?? .localized("An awesome application"))
							.font(.subheadline)
							.foregroundColor(.secondary)

						Spacer()

						HStack(spacing: 8) {
							Group {
								if let choice {
									SelectSourceButton(choice: choice)
								} else {
									DownloadButtonView(app: app, source: source)
								}
							}
							.layoutPriority(1)

							if let bundleId = app.id {
								Button {
									AppStoreHelper.openAppStore(for: bundleId) { result in
										if case .failure(let error) = result {
											DispatchQueue.main.async {
												let alert = UIAlertController(
													title: .localized("App Store Error"),
													message: error.localizedDescription,
													preferredStyle: .alert
												)
												alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))

												if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
												   let viewController = windowScene.windows.first?.rootViewController {
													viewController.present(alert, animated: true)
												}
											}
										}
									}
								} label: {
									ViewThatFits(in: .horizontal) {
										HStack(spacing: 4) {
											Image(systemName: "bag")
											Text(.localized("App Store"))
												.lineLimit(1)
										}
										Image(systemName: "bag")
									}
									.font(.headline.bold())
									.foregroundStyle(Color.accentColor)
									.padding(.horizontal, 16)
									.padding(.vertical, 6)
									.background(Color(uiColor: .quaternarySystemFill))
									.clipShape(Capsule())
								}
								.buttonStyle(.borderless)
							}
						}
					}
					.lineLimit(2)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				
				Divider()
				_infoPills(app: app)
				Divider()
                
                let screenshotURLs = _displayScreenshotURLs
                if !screenshotURLs.isEmpty {
                    NBSection(.localized("Screenshots")) {
                        _screenshots(screenshotURLs: screenshotURLs)
                    }
                    
                    Divider()
                }
				
				if
					let currentVer = app.currentVersion,
					let whatsNewDesc = app.currentAppVersion?.localizedDescription
				{
					NBSection(.localized("What's New")) {
						AppVersionInfo(
							version: currentVer,
							date: app.currentDate?.date,
							description: whatsNewDesc
						)
                        if let versions = app.versions {
                            NavigationLink(
                                destination: VersionHistoryView(app: app, source: source, versions: versions)
                                    .navigationTitle(.localized("Version History"))
                                    .navigationBarTitleDisplayMode(.large)
                            ) {
                                Text(.localized("Version History"))
                            }
                        }
					}
					
					Divider()
				}
				
				if let appDesc = app.cleanedLocalizedDescription {
					NBSection(.localized("Description")) {
						VStack(alignment: .leading, spacing: 2) {
							ExpandableText(text: appDesc, lineLimit: 3)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}

					ForEach(app.descriptionLinks) { link in
						Button {
							link.tag.open(link.url)
						} label: {
							HStack {
								Image(systemName: link.tag.symbol)
									.foregroundColor(.accentColor)
								Text(link.tag.title)
									.foregroundColor(.primary)
								Spacer()
								Image(systemName: "arrow.up.right")
									.foregroundColor(.secondary)
									.font(.caption)
							}
						}
						.buttonStyle(.plain)
					}

					Divider()
				}
                
                NBSection(.localized("Information")) {
                    VStack(spacing: 12) {
                        if let sourceName = source.name {
                            _infoRow(title: .localized("Source"), value: sourceName)
                        }

						if let developer = app.developer {
							_infoRow(title: .localized("Developer"), value: developer)
						}

						if let size = app.size {
							_infoRow(title: .localized("Size"), value: size.formattedByteCount)
						}

						if let category = app.category {
                            _infoRow(title: .localized("Category"), value: category.capitalized)
						}

						if let version = app.currentVersion {
							_infoRow(title: .localized("Version"), value: version)
						}

						if let date = app.currentDate?.date {
							_infoRow(title: .localized("Updated"), value: DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none))
						}

						if let bundleId = app.id {
							_infoRow(title: .localized("Identifier"), value: bundleId)
						}

						if let bundleId = app.id {
							Button {
								AppStoreHelper.openAppStore(for: bundleId) { result in
									if case .failure(let error) = result {
										DispatchQueue.main.async {
											let alert = UIAlertController(
												title: .localized("App Store Error"),
												message: error.localizedDescription,
												preferredStyle: .alert
											)
											alert.addAction(UIAlertAction(title: .localized("OK"), style: .default))

											if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
											   let viewController = windowScene.windows.first?.rootViewController {
												viewController.present(alert, animated: true)
											}
										}
									}
								}
							} label: {
								HStack {
									Image(systemName: "bag")
										.foregroundColor(.accentColor)
									Text(.localized("View on App Store"))
										.foregroundColor(.primary)
									Spacer()
									Image(systemName: "arrow.up.right")
										.foregroundColor(.secondary)
										.font(.caption)
								}
							}
							.buttonStyle(.plain)
						}
					}
                }
				
				if let appPermissions = app.appPermissions {
					NBSection(.localized("Permissions")) {
						Group {
							if let entitlements = appPermissions.entitlements {
								NBTitleWithSubtitleView(
									title: .localized("Entitlements"),
									subtitle: entitlements.map(\.name).joined(separator: "\n")
								)
							} else {
								Text(.localized("No Entitlements listed."))
									.font(.subheadline)
									.foregroundStyle(.secondary)
							}
							if let privacyItems = appPermissions.privacy {
								ForEach(privacyItems, id: \.self) { item in
									NBTitleWithSubtitleView(
										title: item.name,
										subtitle: item.usageDescription
									)
								}
							} else {
								Text(.localized("No Privacy Permissions listed."))
									.font(.subheadline)
									.foregroundStyle(.secondary)
							}
						}
						.padding()
						.background(
							RoundedRectangle(cornerRadius: 18, style: .continuous)
								.fill(Color(.quaternarySystemFill))
						)
					}
				}
			}
			.padding([.horizontal, .bottom])
			.padding(.top, {
				if #available(iOS 18, *) {
					8
				} else {
					0
				}
			}())
		}
		.flexibleHeaderScrollView()
		.shouldSetInset()
		.toolbar {
			NBToolbarButton(
				_collections.isFavorite(app, in: source) ? .localized("Unfavorite") : .localized("Favorite"),
				systemImage: _collections.isFavorite(app, in: source) ? "star.fill" : "star",
				placement: .topBarTrailing
			) {
				_collections.toggleFavorite(app, in: source)
			}
			NBToolbarButton(
				.localized("Share"),
				systemImage: "square.and.arrow.up",
				placement: .topBarTrailing
			) {
				let sharedString = """
				\(app.currentName) - \(app.currentVersion ?? "0")
				\(app.currentDescription ?? .localized("An awesome application"))
				---
				\(source.website?.absoluteString ?? source.name ?? "")
				"""
				UIActivityViewController.show(activityItems: [sharedString])
			}
		}
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			let screenshotURLs = _displayScreenshotURLs
			if !screenshotURLs.isEmpty {
				ScreenshotPreviewView(
					screenshotURLs: screenshotURLs,
					initialIndex: _selectedScreenshotIndex
				)
			}
		}
		.onChange(of: appNavigationManager.pendingAppNavigation) { pending in
            // if a new navigation is waiting, pop back so SourceAppsView can handle it
            if pending != nil {
                dismiss()
            }
        }
    }
	
	var standardIcon: some View {
		Image("App_Unknown").appIconStyle(size: 111, isCircle: false)
	}
	
	var standardHeader: some View {
		Image("App_Unknown")
			.resizable()
			.aspectRatio(contentMode: .fill)
			.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
			.clipped()
	}
}

// MARK: - SourceAppsDetailView (Extension): Builders
extension SourceAppsDetailView {
	@available(iOS 18.0, *)
	@ViewBuilder
	private func _header() -> some View {
		ZStack {
			if let iconURL = source.currentIconURL {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
							.clipped()
					} else {
						standardHeader
					}
				}
			} else {
				standardHeader
			}
			
			NBVariableBlurView()
				.rotationEffect(.degrees(-180))
				.overlay(
					LinearGradient(
						gradient: Gradient(colors: [
							Color.black.opacity(0.8),
							Color.black.opacity(0)
						]),
						startPoint: .top,
						endPoint: .bottom
					)
				)
		}
	}
	
	@ViewBuilder
	private func _infoPills(app: ASRepository.App) -> some View {
		let pillItems = _buildPills(from: app)
		HStack(spacing: 6) {
			ForEach(pillItems.indices, id: \.hashValue) { index in
				let pill = pillItems[index]
				NBPillView(
					title: pill.title,
					icon: pill.icon,
					color: pill.color,
					index: index,
					count: pillItems.count
				)
			}
		}
	}
	
	private func _buildPills(from app: ASRepository.App) -> [NBPillItem] {
		var pills: [NBPillItem] = []
		
		if let version = app.currentVersion {
			pills.append(NBPillItem(title: version, icon: "tag", color: Color.accentColor))
		}
		
		if let size = app.size {
			pills.append(NBPillItem(title: size.formattedByteCount, icon: "archivebox", color: .secondary))
		}
		
		return pills
	}
	
	@ViewBuilder
	private func _infoRow(title: String, value: String) -> some View {
		LabeledContent(title, value: value)
			.contextMenu {
				Button {
					UIPasteboard.general.string = value
				} label: {
					Label(.localized("Copy"), systemImage: "doc.on.doc")
				}
			}
		Divider()
	}
	
	@ViewBuilder
	private func _screenshots(screenshotURLs: [URL]) -> some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 12) {
				ForEach(screenshotURLs.indices, id: \.self) { index in
					let url = screenshotURLs[index]
					LazyImage(url: url) { state in
						if let image = state.image {
							image
								.resizable()
								.aspectRatio(contentMode: .fit)
								.frame(
									maxWidth: UIScreen.main.bounds.width - 32,
									maxHeight: 400
								)
								.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								.overlay {
									RoundedRectangle(cornerRadius: 16, style: .continuous)
										.strokeBorder(.gray.opacity(0.3), lineWidth: 1)
								}
								.onTapGesture {
									_selectedScreenshotIndex = index
									_isScreenshotPreviewPresented = true
								}
						}
					}
				}
			}
			.padding(.horizontal)
			.compatScrollTargetLayout()
		}
		.compatScrollTargetBehavior()
		.padding(.horizontal, -16)
	}
}

// MARK: - ASRepository.App Link Tag Helpers
extension ASRepository.App {
	var descriptionLinks: [TaggedLink] {
		LinkTagParser.links(in: localizedDescription)
	}

	var cleanedLocalizedDescription: String? {
		LinkTagParser.strip(from: localizedDescription)
	}
}
