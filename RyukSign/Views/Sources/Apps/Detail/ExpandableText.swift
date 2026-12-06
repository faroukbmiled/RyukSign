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
		VStack(alignment: .leading, spacing: 4) {
			Text(shown)
				.lineLimit(expanded ? nil : lineLimit)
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
                .onTapGesture {pGesture in
                    withAnimation {
                        expanded.toggle()
                    }
                }

			HStack {
				if truncated {
					Button(action: {
						withAnimation {
							expanded.toggle()
						}
					}) {
						Text(expanded ? .localized("Less") : .localized("More"))
					}
				}

				Spacer()

				if languages != nil {
					_translateButton()
				}
			}
			.font(.caption)
			.foregroundColor(.accentColor)
			.buttonStyle(.borderless)
		}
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
					translated == nil ? String.localized("Translate") : .localized("Show Original"),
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
