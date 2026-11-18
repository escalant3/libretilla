import AppKit
import LibretillaDocx

/// The Insert menu (M3).
extension EditorViewController {
    /// Insert ▸ Page Break (⌘↩), as in Word: the text before the caret ends with a page break and the
    /// rest starts a new paragraph on the next page. One undo step.
    ///
    /// Not named `insertPageBreak(_:)`: NSTextView answers that action itself (inserting a bare U+000C that
    /// neither prints a new page nor starts a paragraph), so the menu's action would never reach the editor.
    @objc func insertDocumentPageBreak(_ sender: Any?) {
        guard textView.isEditable else { return NSSound.beep() }
        let pageBreak = AttributedStringBridge.pageBreak(typingAttributes: textView.typingAttributes)
        let undo = textView.undoManager
        textView.breakUndoCoalescing()
        undo?.beginUndoGrouping()
        textView.insertText(pageBreak, replacementRange: textView.selectedRange())
        // A real Return, so lists and headings continue as they do when typing.
        textView.insertNewline(sender)
        undo?.setActionName(String(localized: "Page Break"))
        undo?.endUndoGrouping()
        textView.breakUndoCoalescing()
    }

    /// Insert ▸ Footnote: a new note referenced after the selection, opened to be written.
    @objc func insertFootnote(_ sender: Any?) { insertNote(.footnote) }

    /// Insert ▸ Endnote.
    @objc func insertEndnote(_ sender: Any?) { insertNote(.endnote) }

    private func insertNote(_ kind: OpaqueInline.NoteKind) {
        guard textView.isEditable, view.window?.firstResponder === textView, let document,
            let inline = document.addNote(kind)
        else { return NSSound.beep() }
        let at = NSMaxRange(textView.selectedRange())
        textView.breakUndoCoalescing()
        textView.insertText(
            AttributedStringBridge.noteReference(inline, typingAttributes: textView.typingAttributes),
            replacementRange: NSRange(location: at, length: 0))
        textView.undoManager?.setActionName(
            kind == .footnote ? String(localized: "Footnote") : String(localized: "Endnote"))
        textView.breakUndoCoalescing()
        openNoteEditor(at: at)
    }
}
