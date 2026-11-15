import AppKit
import Foundation
import Testing

@testable import LibretillaDocx

/// Editing footnotes and endnotes (backlog 24).
@MainActor
@Suite struct NoteEditingTests {
    let codec = OOXMLCodec()

    @Test func anEditedNoteIsWrittenAndTheRestKeepTheirBytes() throws {
        let original = try codec.read(try Corpus.data("19-notes.docx"))
        let unedited = try codec.write(original)
        #expect(
            try OPCPackage(data: unedited)["word/footnotes.xml"] == original.package["word/footnotes.xml"],
            "nothing edited, nothing rewritten")

        var doc = original
        let story = try #require(doc.notes.story(.footnote, id: "3"))
        let bridge = AttributedStringBridge(doc).forStory(story)
        let text = NSMutableAttributedString(attributedString: bridge.attributedString(for: story.body))
        let r = (text.string as NSString).range(of: "Footnote 3.")
        text.replaceCharacters(in: r, with: "Note three.")
        var edited = story
        edited.body = bridge.body(from: text, base: story.body).body
        doc.notes.setStory(edited, .footnote, id: "3")

        let data = try codec.write(doc)
        #expect(try PackageChecker.problems(data).isEmpty)
        let back = try codec.read(data)
        #expect(back.notes.story(.footnote, id: "3")?.body.plainText.contains("Note three.") == true)
        #expect(back.notes.story(.footnote, id: "4")?.body.plainText.contains("Footnote 4.") == true)
        let before = String(decoding: try #require(original.package["word/footnotes.xml"]), as: UTF8.self)
        let after = String(decoding: try #require(try OPCPackage(data: data)["word/footnotes.xml"]), as: UTF8.self)
        #expect(after.replacingOccurrences(of: "Note three.", with: "Footnote 3.") == before, "only that text changed")
    }
}
