import AppKit
import SwiftUI

private final class WritingTextView: NSTextView {
    weak var review: Proofreading?

    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
        review?.hover(CGPoint(x: location.x - visibleRect.minX, y: location.y - visibleRect.minY))
    }

    override func scrollWheel(with event: NSEvent) {
        review?.hint = nil
        super.scrollWheel(with: event)
    }
}

struct PlainEditor: NSViewRepresentable {
    let journal: Journal
    let review: Proofreading
    let palette: Palette
    let onEdit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 650, height: 300))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false

        let view = WritingTextView(frame: scroll.contentView.bounds)
        view.review = review
        view.isRichText = false
        view.importsGraphics = false
        view.drawsBackground = false
        view.usesFontPanel = false
        view.allowsUndo = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = .zero
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.enabledTextCheckingTypes = 0
        view.setAccessibilityLabel("Writing area")
        view.delegate = context.coordinator
        scroll.documentView = view
        review.editor = view
        return scroll
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let size = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 650, height: 300))
        return CGSize(width: min(650, max(1, size.width)), height: max(1, size.height))
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        let changed = coordinator.entry != journal.current.id || coordinator.revision != journal.externalRevision
        if changed {
            coordinator.entry = journal.current.id
            coordinator.revision = journal.externalRevision
            view.breakUndoCoalescing()
            view.undoManager?.removeAllActions()
            view.textStorage?.delegate = nil
            view.string = journal.text
            view.textStorage?.delegate = coordinator
        }
        if changed || coordinator.dark != palette.dark {
            coordinator.dark = palette.dark
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 7
            style.paragraphSpacing = 4
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Palette.font, .foregroundColor: palette.ink, .paragraphStyle: style
            ]
            view.defaultParagraphStyle = style
            view.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: view.string.utf16.count))
            view.typingAttributes = attributes
            view.insertionPointColor = palette.rust
            view.selectedTextAttributes = [.backgroundColor: palette.rust.withAlphaComponent(0.23)]
        }
        if changed {
            view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            DispatchQueue.main.async {
                view.window?.makeFirstResponder(view)
                view.scrollRangeToVisible(view.selectedRange())
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
        var parent: PlainEditor
        var entry: UUID?
        var revision = 0
        var dark: Bool?

        init(_ parent: PlainEditor) { self.parent = parent }

        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                         range editedRange: NSRange, changeInLength delta: Int) {
            if editedMask.contains(.editedCharacters) {
                parent.journal.trackEdit(newRange: editedRange, change: delta)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.review.edited()
            parent.journal.edit(view.string)
            parent.onEdit()
        }
    }
}
