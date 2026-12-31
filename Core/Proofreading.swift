import AppKit
import Observation

struct Issue: Sendable {
    let range: NSRange
    let explanation: String?
    let corrections: [String]

    static func parse(_ results: [NSTextCheckingResult], length: Int) -> [Issue] {
        var issues: [Issue] = []
        for result in results {
            let span = result.range
            guard span.location <= length, span.length <= length - span.location else { continue }
            if result.resultType == .spelling {
                issues.append(Issue(range: span, explanation: nil, corrections: []))
            } else if result.resultType == .grammar {
                for detail in result.grammarDetails ?? [] {
                    let relative = (detail[NSGrammarRange] as? NSValue)?.rangeValue
                        ?? NSRange(location: 0, length: span.length)
                    guard relative.location <= span.length,
                          relative.length <= span.length - relative.location else { continue }
                    let range = NSRange(location: span.location + relative.location, length: relative.length)
                    issues.append(Issue(range: range,
                                        explanation: detail[NSGrammarUserDescription] as? String ?? "Grammar",
                                        corrections: detail[NSGrammarCorrections] as? [String] ?? []))
                }
            }
        }
        return issues.sorted { $0.range.location < $1.range.location }
    }
}

/// TextKit reports UTF-16 ranges. Keep a dismissal attached to its occurrence
/// when nearby text moves, and retire it when the occurrence itself changes.
struct Resolution: Codable, Equatable {
    var range: NSRange
    let phrase: String
    let grammar: Bool

    init(_ issue: Issue, in text: String) {
        range = issue.range
        phrase = (text as NSString).substring(with: issue.range)
        grammar = issue.explanation != nil
    }

    func updating(for oldRange: NSRange, delta: Int) -> Self? {
        var copy = self
        if NSMaxRange(oldRange) <= range.location {
            copy.range.location += delta
        } else if oldRange.location < NSMaxRange(range) {
            return nil
        }
        return copy
    }
}


struct ReviewHint {
    let issue: Issue
    let original: String
    let suggestions: [String]
    let word: CGRect
    let frame: CGRect
}

@MainActor @Observable
final class Proofreading {
    @ObservationIgnored weak var editor: NSTextView?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    private let journal: Journal
    private(set) var active = false
    private(set) var checking = false
    private(set) var issues = [Issue]()
    var hint: ReviewHint?

    init(journal: Journal) {
        self.journal = journal
    }

    func start() {
        guard let editor else { return }
        stop()
        active = true
        guard !editor.string.isEmpty else { return }
        checking = true
        let request = generation
        let text = editor.string
        let range = NSRange(location: 0, length: text.utf16.count)
        NSSpellChecker.shared.requestChecking(
            of: text, range: range,
            types: NSTextCheckingResult.CheckingType.spelling.rawValue |
                NSTextCheckingResult.CheckingType.grammar.rawValue,
            options: nil, inSpellDocumentWithTag: editor.spellCheckerDocumentTag
        ) { @Sendable [weak self] _, results, _, _ in
            let parsed = Issue.parse(results, length: range.length)
            Task { @MainActor in
                guard let self, self.generation == request, self.editor?.string == text else { return }
                self.checking = false
                self.issues = parsed.filter { !self.journal.resolved.contains(Resolution($0, in: text)) }
                self.drawMarks()
            }
        }
    }

    func edited() {
        guard active else { return }
        stop()
        active = true
        checking = true
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.start()
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        if active { clearMarks() }
        generation += 1
        active = false
        checking = false
        issues = []
        hint = nil
    }

    func resolve(_ item: ReviewHint) {
        guard let editor, hint?.issue.range == item.issue.range else { return }
        let resolution = Resolution(item.issue, in: editor.string)
        journal.resolve(resolution)
        issues.removeAll { Resolution($0, in: editor.string) == resolution }
        hint = nil
        clearMarks()
        drawMarks()
    }

    /// The checker never writes text. Only a clicked suggestion enters this path.
    func replace(_ item: ReviewHint, with word: String) {
        let range = item.issue.range
        guard let editor, hint?.issue.range == range, item.suggestions.contains(word),
              NSMaxRange(range) <= editor.string.utf16.count,
              (editor.string as NSString).substring(with: range) == item.original else { return }
        hint = nil
        editor.breakUndoCoalescing()
        guard editor.shouldChangeText(in: range, replacementString: word) else { return }
        editor.textStorage?.replaceCharacters(in: range, with: word)
        editor.didChangeText()
        editor.breakUndoCoalescing()
    }

    /// The editor viewport and the SwiftUI overlay both use top-left coordinates.
    func hover(_ point: CGPoint) {
        guard active, !issues.isEmpty, let editor, let manager = editor.layoutManager,
              let container = editor.textContainer else { return }
        if let hint, hint.word.contains(point) || hint.frame.insetBy(dx: -4, dy: -7).contains(point) {
            return
        }
        hint = nil
        let viewport = editor.visibleRect
        let origin = editor.textContainerOrigin
        let dx = origin.x - viewport.minX
        let dy = origin.y - viewport.minY
        let local = CGPoint(x: point.x - dx, y: point.y - dy)
        let character = manager.characterIndex(for: local, in: container,
                                                fractionOfDistanceBetweenInsertionPoints: nil)
        guard let issue = issues.first(where: {
            NSLocationInRange(character, $0.range) || character == NSMaxRange($0.range)
        }) else { return }
        let glyphs = manager.glyphRange(forCharacterRange: issue.range, actualCharacterRange: nil)
        let word = manager.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: dx, dy: dy).insetBy(dx: -2, dy: -1)
        guard word.contains(point) else { return }

        let words = issue.explanation == nil
            ? NSSpellChecker.shared.guesses(forWordRange: issue.range, in: editor.string,
                                            language: nil, inSpellDocumentWithTag: editor.spellCheckerDocumentTag)
            : issue.corrections
        let suggestions = Array((words ?? []).prefix(3))
        let height = CGFloat(73 + suggestions.count * 30 + (issue.explanation == nil ? 0 : 38))
        let width: CGFloat = 222
        let x = max(0, min(word.midX - width / 2, viewport.width - width))
        let y = word.maxY + height + 4 <= viewport.height ? word.maxY + 4 : max(0, word.minY - height - 4)
        hint = ReviewHint(issue: issue, original: (editor.string as NSString).substring(with: issue.range),
                          suggestions: suggestions, word: word,
                          frame: CGRect(x: x, y: y, width: width, height: height))
    }

    private func clearMarks() {
        guard let editor, let manager = editor.layoutManager else { return }
        let whole = NSRange(location: 0, length: editor.string.utf16.count)
        for key: NSAttributedString.Key in [.underlineColor, .underlineStyle] {
            manager.removeTemporaryAttribute(key, forCharacterRange: whole)
        }
    }

    private func drawMarks() {
        guard let manager = editor?.layoutManager else { return }
        for mark in issues {
            manager.addTemporaryAttributes([
                .underlineColor: mark.explanation == nil ? NSColor.systemRed : NSColor.systemBlue,
                .underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue
            ], forCharacterRange: mark.range)
        }
    }
}
