//
//  ExpandableText.swift
//  RyukSign
//
//  Created by samsam on 7/26/25.
//


import SwiftUI
import NaturalLanguage
import Translation

struct ExpandableText: View {
	let text: String
	let lineLimit: Int

	@State private var expanded: Bool = false
	@State private var truncated: Bool = false
	@State private var languages: TextTranslator.Pair?
	@State private var isTranslating: Bool = false
	@State private var translated: String?

	private var shown: String { translated ?? text }

	var body: some View {
		let attributed = Self._linkified(shown)
		let hasLinks = attributed.runs.contains { $0.link != nil }

		VStack(alignment: .leading, spacing: 4) {
			_text(attributed, hasLinks: hasLinks)

			HStack {
				if truncated {
					Button(action: {
						withAnimation {
							expanded.toggle()
						}
					}) {
						Text(verbatim: expanded ? String.localized("Less") : String.localized("More"))
					}
				}

				Spacer()

				if languages != nil {
					_translateButton()
				}
			}
			.font(.wasm(.caption))
			.foregroundColor(.accentColor)
			.buttonStyle(.borderless)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.modifier(TextTranslator(
			text: text,
			languages: languages,
			isTranslating: $isTranslating,
			translated: $translated
		))
		.task(id: text) {
			translated = nil
			languages = await TextTranslator.languages(for: text)
		}
	}

	// Links inside the text (description, What's New, release notes) must be
	// tappable. A tap-to-expand gesture on the whole text would swallow link
	// taps, so it only applies when the text contains no links; the
	// More/Less button below always expands either way.
	@ViewBuilder
	private func _text(_ attributed: AttributedString, hasLinks: Bool) -> some View {
		let text = Text(attributed)
			.lineLimit(expanded ? nil : lineLimit)
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(
				Text(shown)
					.lineLimit(lineLimit)
					.background(GeometryReader { proxy in
						Color.clear
							.onAppear {
								let totalHeight = proxy.size.height
								let lineHeight = UIFont.preferredFont(forTextStyle: .body).lineHeight
								truncated = totalHeight > lineHeight * CGFloat(lineLimit)
							}
					})
					.hidden()
			)

		if hasLinks {
			text
		} else {
			text.onTapGesture {
				withAnimation {
					expanded.toggle()
				}
			}
		}
	}

	// Cached like MarkdownView: descriptions can be long and this view
	// re-renders while scrolling.
	private static var _linkCache: [String: AttributedString] = [:]

	// Turns markdown links [title](url), autolinks <url>, bare scheme URLs,
	// and anything NSDataDetector recognises (www./domain links, emails)
	// into tappable links, preserving the rest of the text exactly.
	private static func _linkified(_ string: String) -> AttributedString {
		if let cached = _linkCache[string] { return cached }

		var result = AttributedString()
		let ns = string as NSString
		let pattern = #"\[([^\]\n]+)\]\((https?://[^)\s]+)\)|<(https?://[^>\s]+)>|\b[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s<>\[\]()"]+"#
		if let regex = try? NSRegularExpression(pattern: pattern) {
			var cursor = 0
			for match in regex.matches(in: string, range: NSRange(location: 0, length: ns.length)) {
				if match.range.location > cursor {
					result += AttributedString(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
				}

				let label: String
				let urlString: String
				var trailing = ""
				if match.range(at: 1).location != NSNotFound {
					label = ns.substring(with: match.range(at: 1))
					urlString = ns.substring(with: match.range(at: 2))
				} else if match.range(at: 3).location != NSNotFound {
					urlString = ns.substring(with: match.range(at: 3))
					label = urlString
				} else {
					// Bare URL: sentence punctuation stuck to the end is not
					// part of the link.
					var bare = ns.substring(with: match.range)
					while let last = bare.last, ".,;:!?".contains(last) {
						trailing = String(last) + trailing
						bare.removeLast()
					}
					urlString = bare
					label = bare
				}

				if let url = URL(string: urlString) {
					var piece = AttributedString(label)
					piece.link = url
					piece.foregroundColor = .accentColor
					piece.underlineStyle = .single
					result += piece
				} else {
					result += AttributedString(ns.substring(with: match.range))
					trailing = ""
				}
				if !trailing.isEmpty {
					result += AttributedString(trailing)
				}
				cursor = match.range.location + match.range.length
			}
			if cursor < ns.length {
				result += AttributedString(ns.substring(from: cursor))
			}
		} else {
			result = AttributedString(string)
		}

		if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
			let plain = String(result.characters)
			let plainNS = plain as NSString
			for match in detector.matches(in: plain, range: NSRange(location: 0, length: plainNS.length)) {
				guard
					let url = match.url,
					let range = Range<AttributedString.Index>(match.range, in: result),
					result[range].link == nil
				else {
					continue
				}
				result[range].link = url
				result[range].foregroundColor = .accentColor
				result[range].underlineStyle = .single
			}
		}

		_linkCache[string] = result
		return result
	}

	@ViewBuilder
	private func _translateButton() -> some View {
		if isTranslating {
			ProgressView().controlSize(.mini)
		} else {
			Button {
				if translated == nil {
					isTranslating = true
				} else {
					withAnimation { translated = nil }
				}
			} label: {
				Label(
					translated == nil ? String.localized("Translate") : String.localized("Show Original"),
					systemImage: "translate"
				)
			}
		}
	}
}

struct TextTranslator: ViewModifier {
	struct Pair: Equatable {
		let source: Locale.Language
		let target: Locale.Language
		let lines: [Int]
	}

	let text: String
	let languages: Pair?
	@Binding var isTranslating: Bool
	@Binding var translated: String?

	static func languages(for text: String) async -> Pair? {
		guard #available(iOS 18.0, macCatalyst 26.0, *) else { return nil }

		let app = Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en")
		var foreign: [String: (lines: [Int], letters: Int)] = [:]

		for (index, line) in text.components(separatedBy: .newlines).enumerated() {
			let letters = line.unicodeScalars.filter(CharacterSet.letters.contains).count
			guard letters >= 4 else { continue }

			let recognizer = NLLanguageRecognizer()
			recognizer.processString(line)
			guard
				let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
				confidence >= 0.6
			else {
				continue
			}

			let identifier = language.rawValue
			guard Locale.Language(identifier: identifier).languageCode != app.languageCode else { continue }
			foreign[identifier, default: ([], 0)].lines.append(index)
			foreign[identifier, default: ([], 0)].letters += letters
		}

		guard let (detected, match) = foreign.max(by: { $0.value.letters < $1.value.letters }), match.letters >= 8 else {
			return nil
		}

		let availability = LanguageAvailability()
		let supported = await availability.supportedLanguages
		func resolve(_ language: Locale.Language) -> Locale.Language? {
			supported.first { $0.languageCode == language.languageCode && $0.script == language.script }
				?? supported.first { $0.languageCode == language.languageCode }
		}

		guard
			let source = resolve(Locale.Language(identifier: detected)),
			let target = resolve(app),
			source.languageCode != target.languageCode,
			await availability.status(from: source, to: target) != .unsupported
		else {
			return nil
		}
		return Pair(source: source, target: target, lines: match.lines)
	}

	func body(content: Content) -> some View {
		if #available(iOS 18.0, macCatalyst 26.0, *) {
			content.modifier(_Session(text: text, languages: languages, isTranslating: $isTranslating, translated: $translated))
		} else {
			content
		}
	}

	@available(iOS 18.0, macCatalyst 26.0, *)
	private struct _Session: ViewModifier {
		let text: String
		let languages: Pair?
		@Binding var isTranslating: Bool
		@Binding var translated: String?
		@State private var configuration: TranslationSession.Configuration?

		func body(content: Content) -> some View {
			content
				.onChange(of: isTranslating) { _, start in
					guard start, let languages else { return }
					if configuration?.source == languages.source, configuration?.target == languages.target {
						configuration?.invalidate()
					} else {
						configuration = .init(source: languages.source, target: languages.target)
					}
				}
				.translationTask(configuration) { session in
					defer { isTranslating = false }
					do {
						guard let languages else { return }
						var lines = text.components(separatedBy: .newlines)
						let requests = languages.lines.map {
							TranslationSession.Request(sourceText: lines[$0], clientIdentifier: String($0))
						}
						for response in try await session.translations(from: requests) {
							if let index = response.clientIdentifier.flatMap(Int.init) {
								lines[index] = response.targetText
							}
						}
						withAnimation { translated = lines.joined(separator: "\n") }
					} catch {
						Toast.error(error.localizedDescription)
					}
				}
		}
	}
}
