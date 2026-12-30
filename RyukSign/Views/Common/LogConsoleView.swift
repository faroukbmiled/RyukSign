//
//  LogConsoleView.swift
//  RyukSign
//
//  Created by Ryuk
//

import SwiftUI
import UIKit

// MARK: - Representable
// Plain text console, not a row-based list - no cell reuse or insert animations to race.
struct LogConsoleView: UIViewRepresentable {
	let entries: [LogEntry]
	var showCategory = false
	var insets: EdgeInsets?
	var onRefresh: (() -> Void)?

	func makeUIView(context: Context) -> UITextView {
		let textView = UITextView()
		textView.isEditable = false
		textView.backgroundColor = .clear
		textView.alwaysBounceVertical = true
		textView.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
		textView.textContainer.lineFragmentPadding = 0
		textView.dataDetectorTypes = []
		if insets != nil { textView.contentInsetAdjustmentBehavior = .never }

		if onRefresh != nil {
			let control = UIRefreshControl()
			control.addTarget(context.coordinator, action: #selector(Coordinator.refresh), for: .valueChanged)
			textView.refreshControl = control
		}

		return textView
	}

	func updateUIView(_ textView: UITextView, context: Context) {
		context.coordinator.onRefresh = onRefresh
		if let insets { textView.setInsets(insets) }
		context.coordinator.apply(entries, showCategory: showCategory, to: textView)
	}

	func makeCoordinator() -> Coordinator { Coordinator() }
}

// MARK: - Coordinator
extension LogConsoleView {
	final class Coordinator: NSObject {
		var onRefresh: (() -> Void)?

		private var _shown: [LogEntry] = []
		private var _showCategory = false

		func apply(_ entries: [LogEntry], showCategory: Bool, to textView: UITextView) {
			textView.refreshControl?.endRefreshing()

			guard
				!entries.elementsEqual(_shown, by: { $0.id == $1.id })
					|| showCategory != _showCategory
			else { return }

			let prepended = showCategory == _showCategory ? _prependedCount(previous: _shown, newEntries: entries) : nil
			_showCategory = showCategory

			guard let prepended, prepended > 0 else {
				_shown = entries
				textView.textStorage.setAttributedString(Self._text(for: entries, showCategory: showCategory))
				textView.setContentOffset(CGPoint(x: 0, y: -textView.adjustedContentInset.top), animated: false)
				return
			}

			let pinnedToTop = textView.contentOffset.y <= -textView.adjustedContentInset.top + 1
			let heightBefore = textView.contentSize.height
			_shown = entries

			textView.textStorage.insert(Self._text(for: entries.prefix(prepended), showCategory: showCategory), at: 0)
			textView.layoutIfNeeded()

			if pinnedToTop {
				textView.setContentOffset(CGPoint(x: 0, y: -textView.adjustedContentInset.top), animated: false)
			} else {
				textView.contentOffset.y += textView.contentSize.height - heightBefore
			}
		}

		@objc func refresh() { onRefresh?() }

		// Only true when `newEntries` is `previous` with rows added at the front.
		private func _prependedCount(previous: [LogEntry], newEntries: [LogEntry]) -> Int? {
			guard !previous.isEmpty else { return nil }
			let insertedCount = newEntries.count - previous.count
			guard insertedCount > 0 else { return nil }
			for i in 0..<previous.count where newEntries[i + insertedCount].id != previous[i].id {
				return nil
			}
			return insertedCount
		}

		private static func _text(for entries: some Sequence<LogEntry>, showCategory: Bool) -> NSAttributedString {
			let result = NSMutableAttributedString()
			for entry in entries { result.append(_line(for: entry, showCategory: showCategory)) }
			return result
		}

		private static let _font = UIFontMetrics(forTextStyle: .footnote)
			.scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
		private static let _metaFont = UIFontMetrics(forTextStyle: .caption2)
			.scaledFont(for: .monospacedSystemFont(ofSize: 11, weight: .bold))
		private static let _detailIndent: CGFloat = 18

		private static func _textColor(for kind: LogKind) -> UIColor {
			switch kind {
			case .info: .label
			case .success: .systemGreen
			case .error: .systemRed
			case .detail: .secondaryLabel
			}
		}

		private static let _tagWidth = "[ANALYZE]".count
		private static let _tagIndent = (String(repeating: " ", count: _tagWidth + 1) as NSString)
			.size(withAttributes: [.font: _metaFont]).width

		private static func _tag(_ category: String) -> String {
			let bracketed = "[\(category.uppercased())]"
			guard bracketed.count < _tagWidth else { return bracketed }
			return bracketed.padding(toLength: _tagWidth, withPad: " ", startingAt: 0)
		}

		private static func _line(for entry: LogEntry, showCategory: Bool) -> NSAttributedString {
			let block = NSMutableAttributedString()
			let hasMeta = entry.kind != .detail

			// The date line carries the spacing, so detail runs stay tight
			if hasMeta, let date = entry.date {
				let dateParagraph = NSMutableParagraphStyle()
				dateParagraph.paragraphSpacingBefore = 10
				dateParagraph.paragraphSpacing = 3
				block.append(NSAttributedString(
					string: LogFormat.string(date) + "\n",
					attributes: [.font: _metaFont, .foregroundColor: UIColor.secondaryLabel, .paragraphStyle: dateParagraph]
				))
			}

			let line = NSMutableAttributedString()
			if hasMeta, showCategory, let category = entry.category {
				line.append(NSAttributedString(
					string: "\(_tag(category)) ",
					attributes: [.font: _metaFont, .foregroundColor: LogFormat.color(forCategory: category)]
				))
			}

			line.append(NSAttributedString(
				string: entry.message + "\n",
				attributes: [.font: _font, .foregroundColor: _textColor(for: entry.kind)]
			))

			let indent = entry.kind == .detail ? _detailIndent : (showCategory ? _tagIndent : 0)
			let paragraph = NSMutableParagraphStyle()
			paragraph.headIndent = indent
			paragraph.firstLineHeadIndent = entry.kind == .detail ? _detailIndent : 0
			paragraph.paragraphSpacing = 4
			paragraph.lineSpacing = 1
			if hasMeta, entry.date == nil { paragraph.paragraphSpacingBefore = 10 }
			line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))

			block.append(line)
			return block
		}
	}
}
