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

    /// `doc` with the chips `matching` deleted from its text, as the editor would.
    func deleting(_ doc: DocxDocument, matching: (OpaqueInline) -> Bool) -> DocxDocument {
        let bridge = AttributedStringBridge(doc)
        let text = NSMutableAttributedString(attributedString: bridge.attributedString(for: doc.body))
        var ranges: [NSRange] = []
        text.enumerateAttribute(.libretillaOpaque, in: NSRange(location: 0, length: text.length)) { v, r, _ in
            if let inline = (v as? OpaqueInlineBox)?.inline, matching(inline) { ranges.append(r) }
        }
        for r in ranges.reversed() { text.deleteCharacters(in: r) }
        var out = doc
        out.body = bridge.body(from: text, base: doc.body).body
        return out
    }

    @Test func deletingAReferenceDeletesItsNote() throws {
        let original = try codec.read(try Corpus.data("10-word-features.docx"))
        let data = try codec.write(deleting(original) { $0.noteId == "1" || $0.commentId == "0" })
        #expect(try PackageChecker.problems(data).isEmpty)
        let package = try OPCPackage(data: data)
        let footnotes = String(decoding: try #require(package["word/footnotes.xml"]), as: UTF8.self)
        #expect(!footnotes.contains("This is a footnote."))
        #expect(footnotes.contains("w:type=\"separator\""), "Word's separators stay")
        let comments = String(decoding: try #require(package["word/comments.xml"]), as: UTF8.self)
        #expect(!comments.contains("<w:comment "))
        let main = String(decoding: try #require(package["word/document.xml"]), as: UTF8.self)
        #expect(!main.contains("commentRangeStart") && !main.contains("commentRangeEnd"))
        #expect(main.contains("This sentence has a comment."))

        // Saves start from the document as read: with the reference back, so is the note.
        let kept = try OPCPackage(data: try codec.write(original))
        #expect(kept["word/footnotes.xml"] == original.package["word/footnotes.xml"])
        #expect(kept["word/comments.xml"] == original.package["word/comments.xml"])
    }

    /// A comment and its reply, with Word's parts about comments.
    func threadedComments() throws -> DocxDocument {
        var package = try OPCPackage(data: try Corpus.data("10-word-features.docx"))
        func edit(_ name: String, _ change: (String) -> String) throws {
            package.setPart(name, data: Data(change(String(decoding: try #require(package[name]), as: UTF8.self)).utf8))
        }
        try edit("word/document.xml") {
            $0.replacingOccurrences(
                of: "<w:commentReference w:id=\"0\"/></w:r>",
                with: "<w:commentReference w:id=\"0\"/></w:r><w:r><w:commentReference w:id=\"1\"/></w:r>")
        }
        let w14 = "xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\""
        try edit("word/comments.xml") {
            $0.replacingOccurrences(of: "<w:p>", with: "<w:p \(w14) w14:paraId=\"0000000A\">")
                .replacingOccurrences(
                    of: "</w:comments>",
                    with: "<w:comment w:id=\"1\" w:author=\"R\"><w:p \(w14) w14:paraId=\"0000000B\">"
                        + "<w:r><w:t>Reply.</w:t></w:r></w:p></w:comment></w:comments>")
        }
        let types = "application/vnd.openxmlformats-officedocument.wordprocessingml"
        try package.setRelatedPart(
            of: "word/document.xml", type: "http://schemas.microsoft.com/office/2011/relationships/commentsExtended",
            contentType: "\(types).commentsExtended+xml", defaultName: "commentsExtended.xml",
            data: Data(
                ("<w15:commentsEx xmlns:w15=\"urn:w15\"><w15:commentEx w15:paraId=\"0000000A\"/>"
                    + "<w15:commentEx w15:paraId=\"0000000B\" w15:paraIdParent=\"0000000A\"/></w15:commentsEx>").utf8))
        try package.setRelatedPart(
            of: "word/document.xml", type: "http://schemas.microsoft.com/office/2016/09/relationships/commentsIds",
            contentType: "\(types).commentsIds+xml", defaultName: "commentsIds.xml",
            data: Data(
                ("<w16cid:commentsIds xmlns:w16cid=\"urn:cid\"><w16cid:commentId w16cid:paraId=\"0000000A\" "
                    + "w16cid:durableId=\"1A\"/><w16cid:commentId w16cid:paraId=\"0000000B\" w16cid:durableId=\"1B\"/>"
                    + "</w16cid:commentsIds>").utf8))
        try package.setRelatedPart(
            of: "word/document.xml",
            type: "http://schemas.microsoft.com/office/2018/08/relationships/commentsExtensible",
            contentType: "\(types).commentsExtensible+xml", defaultName: "commentsExtensible.xml",
            data: Data(
                ("<w16cex:commentsExtensible xmlns:w16cex=\"urn:cex\"><w16cex:commentExtensible w16cex:durableId=\"1A\"/>"
                    + "<w16cex:commentExtensible w16cex:durableId=\"1B\"/></w16cex:commentsExtensible>").utf8))
        return try codec.read(try package.serialized())
    }

    @Test func deletingAReplyLeavesItsThread() throws {
        let data = try codec.write(deleting(try threadedComments()) { $0.commentId == "1" })
        #expect(try PackageChecker.problems(data).isEmpty)
        let package = try OPCPackage(data: data)
        func part(_ name: String) throws -> String {
            String(decoding: try #require(package["word/\(name).xml"]), as: UTF8.self)
        }
        #expect(try !part("comments").contains("Reply."))
        #expect(try part("comments").contains("Please double-check"))
        #expect(try !part("commentsExtended").contains("0000000B"))
        #expect(try part("commentsExtended").contains("0000000A"))
        #expect(try !part("commentsIds").contains("0000000B"))
        #expect(try !part("commentsExtensible").contains("1B"))
        #expect(try part("commentsExtensible").contains("1A"))
        #expect(try part("document").contains("commentRangeStart"), "the first comment keeps its range")
    }

    @Test func aCommentWithARemainingReplyStays() throws {
        let doc = try threadedComments()
        let package = try OPCPackage(data: try codec.write(deleting(doc) { $0.commentId == "0" }))
        #expect(package["word/comments.xml"] == doc.package["word/comments.xml"])
        #expect(package["word/commentsExtended.xml"] == doc.package["word/commentsExtended.xml"])
        let main = String(decoding: try #require(package["word/document.xml"]), as: UTF8.self)
        #expect(main.contains("commentRangeStart"), "still the comment's range")
    }

    /// `doc` with a new note of `kind` referenced at the start of its text, holding `words`.
    func adding(_ kind: OpaqueInline.NoteKind, _ words: String, to doc: DocxDocument) throws -> DocxDocument {
        var out = doc
        let added = out.addNote(kind)
        let reference = try #require(added)
        let id = try #require(reference.noteId)
        let story = try #require(out.notes.story(kind, id: id))
        let storyBridge = AttributedStringBridge(out).forStory(story)
        let note = NSMutableAttributedString(attributedString: storyBridge.attributedString(for: story.body))
        note.replaceCharacters(in: NSRange(location: note.length - 1, length: 0), with: words)
        var edited = story
        edited.body = storyBridge.body(from: note, base: story.body).body
        out.notes.setStory(edited, kind, id: id)
        let bridge = AttributedStringBridge(out)
        let text = NSMutableAttributedString(attributedString: bridge.attributedString(for: out.body))
        let attrs = text.attributes(at: 0, effectiveRange: nil)
        text.insert(AttributedStringBridge.noteReference(reference, typingAttributes: attrs), at: 0)
        out.body = bridge.body(from: text, base: out.body).body
        return out
    }

    @Test func aNewNoteTakesTheNextId() throws {
        let original = try codec.read(try Corpus.data("19-notes.docx"))
        let highest = original.notes.footnotes.keys.compactMap(Int.init).max() ?? 0
        let data = try codec.write(try adding(.footnote, "A new note.", to: original))
        #expect(try PackageChecker.problems(data).isEmpty)
        let back = try codec.read(data)
        let id = String(highest + 1)
        #expect(back.notes.story(.footnote, id: id)?.body.plainText.contains("A new note.") == true)
        let main = String(decoding: try #require(try OPCPackage(data: data)["word/document.xml"]), as: UTF8.self)
        #expect(main.contains("<w:footnoteReference w:id=\"\(id)\"/>"))
        let before = String(decoding: try #require(original.package["word/footnotes.xml"]), as: UTF8.self)
        let after = String(decoding: try #require(try OPCPackage(data: data)["word/footnotes.xml"]), as: UTF8.self)
        let end = try #require(before.range(of: "</w:footnotes>")).lowerBound
        #expect(after.hasPrefix(before[..<end]), "the notes already there keep their bytes")
    }

    @Test func aDocumentWithoutNotesGetsTheirPart() throws {
        let blank = Corpus.root.appendingPathComponent("Resources/Blank.docx")
        let original = try codec.read(try Data(contentsOf: blank))
        #expect(original.package["word/endnotes.xml"] == nil)
        let data = try codec.write(try adding(.endnote, "The end.", to: original))
        #expect(try PackageChecker.problems(data).isEmpty)
        let package = try OPCPackage(data: data)
        let part = String(decoding: try #require(package["word/endnotes.xml"]), as: UTF8.self)
        #expect(part.contains("w:type=\"separator\"") && part.contains("w:type=\"continuationSeparator\""))
        let types = String(decoding: try #require(package["[Content_Types].xml"]), as: UTF8.self)
        #expect(types.contains("wordprocessingml.endnotes+xml"))
        let back = try codec.read(data)
        #expect(back.notes.story(.endnote, id: "1")?.body.plainText.contains("The end.") == true)
    }

    @Test func aNewNoteWithoutItsReferenceIsNotSaved() throws {
        let blank = Corpus.root.appendingPathComponent("Resources/Blank.docx")
        var doc = try codec.read(try Data(contentsOf: blank))
        #expect(doc.addNote(.footnote) != nil)  // the reference was undone: it never reached the text
        #expect(try OPCPackage(data: try codec.write(doc))["word/footnotes.xml"] == nil)
    }
}
