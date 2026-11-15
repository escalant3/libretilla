import AppKit
import LibretillaDocx

/// Editing footnotes and endnotes (backlog 24): double-click a note's number.
extension EditorViewController {
    /// The note whose reference is the character at `index`, if any.
    func noteReference(at index: Int) -> (kind: OpaqueInline.NoteKind, id: String)? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length,
            let inline = (storage.attribute(.libretillaOpaque, at: index, effectiveRange: nil) as? OpaqueInlineBox)?
                .inline,
            let kind = inline.noteReference, let id = inline.noteId
        else { return nil }
        return (kind, id)
    }

    /// Opens the sheet editing the note referenced at `index`. False if there's none, or it can't be read.
    @discardableResult
    func openNoteEditor(at index: Int) -> Bool {
        guard textView.isEditable, let document, let window = view.window, let (kind, id) = noteReference(at: index),
            let story = document.notes.story(kind, id: id)
        else { return false }
        let sheet = NoteSheet(story: story, kind: kind, bridge: bridge)
        sheet.onDone = { [weak document] note in document?.setNote(note, kind, id: id) }
        noteEditor = sheet
        sheet.present(on: window) { [weak self] in
            guard let self else { return }
            self.noteEditor = nil
            self.view.window?.makeFirstResponder(self.textView)
        }
        return true
    }
}
