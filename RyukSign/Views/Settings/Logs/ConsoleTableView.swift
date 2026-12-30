//
//  ConsoleTableView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import IDeviceSwift

// MARK: - Representable
struct ConsoleTableView: UIViewRepresentable {
	let lines: ConsoleLines
	let insets: EdgeInsets
	@Binding var filter: ConsoleFilter
	let onSelect: (DeviceLogEntry) -> Void

	func makeUIView(context: Context) -> ConsoleContainerView {
		let view = ConsoleContainerView()
		view.table.dataSource = context.coordinator
		view.table.delegate = context.coordinator
		context.coordinator.container = view
		view.onLayout = { [weak coordinator = context.coordinator] in coordinator?.stayAtEnd() }
		view.jumpButton.addAction(UIAction { [weak coordinator = context.coordinator] _ in coordinator?.follow() }, for: .touchUpInside)
		return view
	}

	func updateUIView(_ view: ConsoleContainerView, context: Context) {
		context.coordinator.parent = self
		view.setInsets(insets)
		context.coordinator.update()
	}

	func makeCoordinator() -> Coordinator { Coordinator(self) }
}

// MARK: - Coordinator
extension ConsoleTableView {
	final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
		var parent: ConsoleTableView
		weak var container: ConsoleContainerView?

		private var _shown = ConsoleLines()
		private var _isFollowing = true
		private var _isMenuOpen = false
		private var _menuTimeout: DispatchWorkItem?

		init(_ parent: ConsoleTableView) {
			self.parent = parent
		}

		func update() {
			let new = parent.lines
			// Rows must not move under a finger or an open menu
			guard let table = container?.table, !table.isTracking, !_isMenuOpen else { return }
			if new.generation != _shown.generation { _isFollowing = true }
			container?.setJumpButton(isVisible: !_isFollowing)
			guard _isFollowing, new.version != _shown.version else { return }

			_shown = new
			table.reloadData()
			_scrollToEnd()
			// Rows that keep moving can't be read out
			if UIAccessibility.isVoiceOverRunning { _isFollowing = false }
		}

		func follow() {
			_isFollowing = true
			_scrollToEnd()
			update()
		}

		func stayAtEnd() {
			if _isFollowing { _scrollToEnd() }
		}

		private func _scrollToEnd() {
			guard let table = container?.table, !_shown.entries.isEmpty else { return }
			table.layoutIfNeeded()
			table.scrollToRow(at: IndexPath(row: _shown.entries.count - 1, section: 0), at: .bottom, animated: false)
		}

		private func _finishScrolling(_ scrollView: UIScrollView) {
			let end = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
			_isFollowing = scrollView.contentOffset.y >= end - 20
			// The finger still counts as down inside the callback
			DispatchQueue.main.async { self.update() }
		}

		// MARK: Scrolling

		func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
			_isFollowing = false
		}

		func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
			if !decelerate { _finishScrolling(scrollView) }
		}

		func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
			_finishScrolling(scrollView)
		}

		func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
			_isFollowing = false
			return true
		}

		func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
			_finishScrolling(scrollView)
		}

		// MARK: Rows

		func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
			_shown.entries.count
		}

		func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
			let cell = tableView.dequeueReusableCell(withIdentifier: ConsoleCell.identifier, for: indexPath)
			(cell as? ConsoleCell)?.show(_shown.entries[indexPath.row])
			return cell
		}

		func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
			tableView.deselectRow(at: indexPath, animated: true)
			parent.onSelect(_shown.entries[indexPath.row])
		}

		// MARK: Menu

		func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
			let entry = _shown.entries[indexPath.row]
			_isMenuOpen = true
			// iOS doesn't tell when a short press never opens it
			_menuTimeout?.cancel()
			let timeout = DispatchWorkItem { [weak self] in self?._closeMenu() }
			_menuTimeout = timeout
			DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: timeout)
			return UIContextMenuConfiguration(identifier: indexPath as NSIndexPath, actionProvider: { [weak self] _ in
				UIMenu(children: [
					UIAction(title: .localized("Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
						UIPasteboard.general.string = entry.exportText
					},
					UIAction(title: .localized("Show Only %@", arguments: entry.process), image: UIImage(systemName: "line.3.horizontal.decrease")) { _ in
						self?.parent.filter.showOnly(entry.process)
					},
					UIAction(title: .localized("Hide %@", arguments: entry.process), image: UIImage(systemName: "eye.slash")) { _ in
						self?.parent.filter.hide(entry.process)
					}
				])
			})
		}

		func tableView(_ tableView: UITableView, previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
			_preview(for: configuration, in: tableView)
		}

		func tableView(_ tableView: UITableView, previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
			_preview(for: configuration, in: tableView)
		}

		private func _preview(for configuration: UIContextMenuConfiguration, in table: UITableView) -> UITargetedPreview? {
			guard let row = configuration.identifier as? NSIndexPath, let cell = table.cellForRow(at: row as IndexPath) else { return nil }
			let parameters = UIPreviewParameters()
			parameters.backgroundColor = .secondarySystemBackground
			return UITargetedPreview(view: cell, parameters: parameters)
		}

		func tableView(_ tableView: UITableView, willDisplayContextMenu configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
			_menuTimeout?.cancel()
		}

		func tableView(_ tableView: UITableView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
			guard let animator else { return _closeMenu() }
			animator.addCompletion { [weak self] in self?._closeMenu() }
		}

		private func _closeMenu() {
			_isMenuOpen = false
			update()
		}
	}
}

// MARK: - ConsoleContainerView
final class ConsoleContainerView: UIView {
	let table = UITableView()
	let jumpButton = UIButton(configuration: .filled())
	var onLayout: (() -> Void)?

	private var _jumpBottom: NSLayoutConstraint!

	init() {
		super.init(frame: .zero)

		table.backgroundColor = .clear
		table.contentInsetAdjustmentBehavior = .never
		table.separatorInset = UIEdgeInsets(top: 0, left: ConsoleCell.margin, bottom: 0, right: 0)
		table.keyboardDismissMode = .onDrag
		table.rowHeight = ConsoleCell.height
		table.estimatedRowHeight = 0
		table.register(ConsoleCell.self, forCellReuseIdentifier: ConsoleCell.identifier)

		jumpButton.configuration?.image = UIImage(systemName: "arrow.down")
		jumpButton.configuration?.cornerStyle = .capsule
		jumpButton.accessibilityLabel = .localized("Jump to Latest")
		jumpButton.alpha = 0

		_jumpBottom = jumpButton.bottomAnchor.constraint(equalTo: bottomAnchor)
		for view in [table, jumpButton] {
			view.translatesAutoresizingMaskIntoConstraints = false
			addSubview(view)
		}
		NSLayoutConstraint.activate([
			table.topAnchor.constraint(equalTo: topAnchor),
			table.bottomAnchor.constraint(equalTo: bottomAnchor),
			table.leadingAnchor.constraint(equalTo: leadingAnchor),
			table.trailingAnchor.constraint(equalTo: trailingAnchor),
			jumpButton.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16),
			_jumpBottom,
			jumpButton.widthAnchor.constraint(equalToConstant: 44),
			jumpButton.heightAnchor.constraint(equalToConstant: 44)
		])
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	override func layoutSubviews() {
		super.layoutSubviews()
		onLayout?()
	}

	override func didMoveToWindow() {
		super.didMoveToWindow()
		DispatchQueue.main.async { [weak self] in self?.table.connectToPage() }
	}

	func setInsets(_ insets: EdgeInsets) {
		_jumpBottom.constant = -insets.bottom - 16
		table.setInsets(insets)
		onLayout?()
	}

	func setJumpButton(isVisible: Bool) {
		let alpha: CGFloat = isVisible ? 1 : 0
		guard jumpButton.alpha != alpha else { return }
		UIView.animate(withDuration: 0.2) { self.jumpButton.alpha = alpha }
	}
}

// MARK: - ConsoleCell
private final class ConsoleCell: UITableViewCell {
	static let identifier = "line"
	static let margin: CGFloat = 16

	private static let _messageLines = 2
	private static let _padding: CGFloat = 9
	private static let _spacing: CGFloat = 3
	private static let _processFont = UIFontMetrics(forTextStyle: .footnote)
		.scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
	private static let _timeFont = UIFontMetrics(forTextStyle: .caption2)
		.scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
	private static let _messageFont = UIFontMetrics(forTextStyle: .caption1)
		.scaledFont(for: .monospacedSystemFont(ofSize: 12, weight: .regular))

	static let height = ceil(_processFont.lineHeight) + ceil(_messageFont.lineHeight * CGFloat(_messageLines)) + _spacing + _padding * 2

	private let _process = UILabel()
	private let _time = UILabel()
	private let _message = UILabel()

	override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
		super.init(style: style, reuseIdentifier: reuseIdentifier)
		backgroundColor = .clear

		_process.font = Self._processFont
		_time.font = Self._timeFont
		_time.textColor = .secondaryLabel
		_time.setContentHuggingPriority(.required, for: .horizontal)
		_time.setContentCompressionResistancePriority(.required, for: .horizontal)
		_message.font = Self._messageFont
		_message.numberOfLines = Self._messageLines

		for view in [_process, _time, _message] {
			view.translatesAutoresizingMaskIntoConstraints = false
			contentView.addSubview(view)
		}
		NSLayoutConstraint.activate([
			_process.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.margin),
			_process.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self._padding),
			_time.leadingAnchor.constraint(equalTo: _process.trailingAnchor, constant: 8),
			_time.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.margin),
			_time.firstBaselineAnchor.constraint(equalTo: _process.firstBaselineAnchor),
			_message.leadingAnchor.constraint(equalTo: _process.leadingAnchor),
			_message.trailingAnchor.constraint(equalTo: _time.trailingAnchor),
			_message.topAnchor.constraint(equalTo: _process.bottomAnchor, constant: Self._spacing)
		])
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	func show(_ entry: DeviceLogEntry) {
		_process.text = entry.process
		_process.accessibilityLabel = "\(entry.process), \(entry.level.title)"
		_process.textColor = entry.level >= .error ? .systemRed : .label
		_time.text = LogFormat.string(entry.date)
		_message.text = entry.message.trimmingCharacters(in: .whitespacesAndNewlines)
		_message.textColor = entry.level >= .notice ? .label : .secondaryLabel
	}
}
