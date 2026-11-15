import AppKit
import LibretillaDocx
import SwiftUI

/// Editing a footnote or endnote (backlog 24): double-click its number in the text. The note's paragraphs show in a
/// text view laid out by the same bridge as the body, as the Header and Footer sheet does; `onDone` gets the note
/// only if it changed.
@MainActor
final class NoteSheet {
    let textView: NSTextView
    let title: String
    var onDone: ((HeadersFooters.Story) -> Void)?
    private(set) var window: NSWindow?
    private let story: HeadersFooters.Story
    private let bridge: AttributedStringBridge
    private let delegate: StoryDelegate

    init(story: HeadersFooters.Story, kind: OpaqueInline.NoteKind, bridge: AttributedStringBridge) {
        self.story = story
        self.bridge = bridge.forStory(story)
        title = kind == .footnote ? String(localized: "Footnote") : String(localized: "Endnote")
        delegate = StoryDelegate(bridge: self.bridge)
        textView = HeaderFooterSheet.storyTextView(label: title, bridge: self.bridge, delegate: delegate)
        delegate.isLoading = true
        textView.textStorage?.setAttributedString(self.bridge.attributedString(for: story.body))
        delegate.isLoading = false
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    func present(on parent: NSWindow, onEnd: @escaping @MainActor () -> Void) {
        window = Sheet.present(
            title, on: parent, content: NoteView(sheet: self, width: bridge.textWidth), onEnd: onEnd)
        window?.makeFirstResponder(textView)
    }

    func cancel() { Sheet.end(window) }

    /// The note as typed, or nil if it didn't change.
    func edited() -> HeadersFooters.Story? {
        guard let storage = textView.textStorage else { return nil }
        var out = story
        out.body = bridge.body(from: storage, base: story.body).body
        return out.body.serialized() == story.body.serialized() ? nil : out
    }

    func done() {
        window?.makeFirstResponder(nil)
        let note = edited()
        Sheet.end(window)
        if let note { onDone?(note) }
    }
}

private struct NoteView: View {
    let sheet: NoteSheet
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StoryEditor(textView: sheet.textView).frame(height: 140)
            SheetButtons(
                cancel: sheet.cancel, confirmTitle: String(localized: "Done"),
                confirmShortcut: KeyboardShortcut(.return, modifiers: .command), confirm: sheet.done
            ) {}
        }
        .padding(16)
        .frame(width: width + 32)
    }
}
