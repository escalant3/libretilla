import AppKit
import LibretillaDocx

/// Editing footnotes, endnotes and comments (backlog 24): double-click a note's number or a comment's chip.
extension EditorViewController {
    /// The note whose reference is the character at `index`, if any.
    func noteReference(at index: Int) -> (kind: OpaqueInline.NoteKind, id: String)? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length,
            let inline = (storage.attribute(.libretillaOpaque, at: index, effectiveRange: nil) as? OpaqueInlineBox)?
                .inline,
            let reference = inline.commentId.map({ (OpaqueInline.NoteKind.comment, $0) })
                ?? inline.noteReference.flatMap({ kind in inline.noteId.map { (kind, $0) } })
        else { return nil }
        return reference
    }

    /// Opens the sheet editing the note referenced at `index`. False if there's none, or it can't be read.
    @discardableResult
    func openNoteEditor(at index: Int) -> Bool {
        guard textView.isEditable, let document, let window = view.window, let (kind, id) = noteReference(at: index),
            let story = document.notes.story(kind, id: id)
        else { return false }
        let title =
            switch kind {
            case .footnote: String(localized: "Footnote")
            case .endnote: String(localized: "Endnote")
            case .comment: String(localized: "Comment")
            }
        let sheet = NoteSheet(story: story, title: title, bridge: bridge)
        sheet.onDone = { [weak document] note in document?.setNote(note, kind, id: id) }
        noteEditor = sheet
        sheet.present(on: window) { [weak self] in
            guard let self else { return }
            self.noteEditor = nil
            self.view.window?.makeFirstResponder(self.textView)
        }
        return true
    }

    /// Opens the sheet editing the text box at `index`. False if there's none Libretilla can edit.
    @discardableResult
    func openTextBoxEditor(at index: Int) -> Bool {
        guard textView.isEditable, let window = view.window, let storage = textView.textStorage, index >= 0,
            index < storage.length,
            let box = storage.attribute(.libretillaOpaque, at: index, effectiveRange: nil) as? OpaqueInlineBox,
            let story = box.inline.textBoxStory
        else { return false }
        let sheet = NoteSheet(story: story, title: String(localized: "Text box"), bridge: bridge)
        sheet.onDone = { [weak self] edited in
            guard let self, let new = box.inline.replacingTextBox(with: edited) else { return }
            self.replaceObject(at: index, box: box, with: new)
        }
        noteEditor = sheet
        sheet.present(on: window) { [weak self] in
            guard let self else { return }
            self.noteEditor = nil
            self.view.window?.makeFirstResponder(self.textView)
        }
        return true
    }

    /// Gives the object character at `index` (still `box`'s) a new inline, as one undoable change.
    func replaceObject(at index: Int, box: OpaqueInlineBox, with inline: OpaqueInline) {
        guard let storage = textView.textStorage, index < storage.length,
            storage.attribute(.libretillaOpaque, at: index, effectiveRange: nil) as? OpaqueInlineBox === box
        else { return }
        let range = NSRange(location: index, length: 1)
        guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.addAttribute(.libretillaOpaque, value: OpaqueInlineBox(inline), range: range)
        textView.didChangeText()
        textView.undoManager?.setActionName(String(localized: "Typing"))
    }
}
