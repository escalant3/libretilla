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

    @Test func anEditedCommentKeepsItsAuthorAndDate() throws {
        let original = try codec.read(try Corpus.data("10-word-features.docx"))
        let reference = try #require(
            original.body.blocks.lazy.compactMap { block -> OpaqueInline? in
                guard case .paragraph(let p) = block else { return nil }
                return p.inlines.lazy.compactMap {
                    if case .opaque(let o) = $0, o.commentId != nil { o } else { nil }
                }
                .first
            }.first)
        #expect(reference.commentId == "0")
        #expect(reference.noteReference == nil, "printing doesn't number comments")

        var doc = original
        let story = try #require(doc.notes.story(.comment, id: "0"))
        #expect(story.body.plainText.contains("Please double-check this sentence."))
        let bridge = AttributedStringBridge(doc).forStory(story)
        let text = NSMutableAttributedString(attributedString: bridge.attributedString(for: story.body))
        text.replaceCharacters(in: (text.string as NSString).range(of: "double-check"), with: "rewrite")
        var edited = story
        edited.body = bridge.body(from: text, base: story.body).body
        doc.notes.setStory(edited, .comment, id: "0")

        let data = try codec.write(doc)
        #expect(try PackageChecker.problems(data).isEmpty)
        #expect(try codec.read(data).notes.story(.comment, id: "0")?.body.plainText.contains("Please rewrite") == true)
        let before = String(decoding: try #require(original.package["word/comments.xml"]), as: UTF8.self)
        let after = String(decoding: try #require(try OPCPackage(data: data)["word/comments.xml"]), as: UTF8.self)
        #expect(after.replacingOccurrences(of: "Please rewrite", with: "Please double-check") == before)
    }

    @Test func aTextBoxsTextIsEditedInEachCopy() throws {
        let doc = try codec.read(try Corpus.data("10-word-features.docx"))
        let box = try #require(
            doc.body.blocks.lazy.compactMap { block -> OpaqueInline? in
                guard case .paragraph(let p) = block else { return nil }
                return p.inlines.lazy.compactMap {
                    if case .opaque(let o) = $0, o.textBoxStory != nil { o } else { nil }
                }
                .first
            }.first)
        let story = try #require(box.textBoxStory)
        #expect(story.body.plainText.contains("Floating text box with square wrapping."))
        let bridge = AttributedStringBridge(doc).forStory(story)
        let text = NSMutableAttributedString(attributedString: bridge.attributedString(for: story.body))
        text.replaceCharacters(in: (text.string as NSString).range(of: "square"), with: "tight")
        var edited = story
        edited.body = bridge.body(from: text, base: story.body).body
        let new = try #require(box.replacingTextBox(with: edited))
        let xml = String(decoding: new.xml, as: UTF8.self)
        #expect(xml.components(separatedBy: "Floating text box with tight wrapping.").count == 3, "both copies")
        #expect(!xml.contains("square wrapping."))
        #expect(new.printedText?.hasPrefix("Floating text box with tight wrapping.") == true)
        #expect(
            xml.replacingOccurrences(of: "tight wrapping.", with: "square wrapping.")
                == String(decoding: box.xml, as: UTF8.self))
    }
}
