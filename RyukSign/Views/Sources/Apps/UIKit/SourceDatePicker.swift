//
//  SourceDatePicker.swift
//  RyukSign
//
//  Created by Ryuk
//

import UIKit

/// SwiftUI's date picker can't leave out the days without apps
final class SourceDatePicker: UIViewController {
	private let _days: Set<Date>
	private let _current: Date
	private let _onPick: (Date) -> Void

	init?(days: [Date], current: Date?, onPick: @escaping (Date) -> Void) {
		guard let newest = days.max() else { return nil }
		_days = Set(days)
		_current = current.flatMap { days.contains($0) ? $0 : nil } ?? newest
		_onPick = onPick
		super.init(nibName: nil, bundle: nil)
		modalPresentationStyle = .popover
		popoverPresentationController?.delegate = self
	}

	required init?(coder: NSCoder) { fatalError() }

	override func viewDidLoad() {
		super.viewDidLoad()
		let current = Calendar.current.dateComponents([.calendar, .era, .year, .month, .day], from: _current)
		let selection = UICalendarSelectionSingleDate(delegate: self)
		selection.selectedDate = current

		let calendar = UICalendarView()
		calendar.calendar = .current
		calendar.availableDateRange = DateInterval(start: _days.min() ?? _current, end: _days.max() ?? _current)
		calendar.visibleDateComponents = current
		calendar.selectionBehavior = selection
		calendar.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(calendar)
		NSLayoutConstraint.activate([
			calendar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
			calendar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
			calendar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
			calendar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8)
		])
		preferredContentSize = CGSize(width: 340, height: 360)
	}
}

extension SourceDatePicker: UICalendarSelectionSingleDateDelegate {
	func dateSelection(_ selection: UICalendarSelectionSingleDate, canSelectDate components: DateComponents?) -> Bool {
		components.flatMap(Calendar.current.date).map(_days.contains) ?? true
	}

	func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate components: DateComponents?) {
		// Tapping the selected day again deselects it
		let day = components.flatMap(Calendar.current.date) ?? _current
		dismiss(animated: true) { [_onPick] in _onPick(day) }
	}
}

extension SourceDatePicker: UIPopoverPresentationControllerDelegate {
	func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}
