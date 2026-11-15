import AppKit
import LibretillaDocx
import XCTest

@testable import Libretilla

/// Links (M3) through the real editor, undo and save path.
@MainActor
final class LinkCommandTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/generated")

    var scratch: URL!
    var doc: LibretillaDocument!
    var editor: EditorViewController { doc.editor! }
    var tv: LibretillaTextView { editor.textView }

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("libretilla-links-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
    }

    func open(_ fixture: String) throws {
        let url = scratch.appendingPathComponent(fixture)
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent(fixture), to: url)
        doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
        makeWindow(for: doc)
    }

    func saved() throws -> (DocxDocument, Data) {
        let url = scratch.appendingPathComponent("\(UUID()).docx")
        let done = expectation(description: "saved")
        var failure: Error?
        doc.save(to: url, ofType: LibretillaDocument.docxType, for: .saveToOperation) { error in
            failure = error
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        if let failure { throw failure }
        let data = try Data(contentsOf: url)
        return (try OOXMLCodec().read(data), data)
    }

    func range(of s: String) throws -> NSRange {
        let r = (tv.string as NSString).range(of: s)
        try XCTSkipIf(r.location == NSNotFound, "\(s) not found")
        return r
    }

    func url(at location: Int) -> String? {
        (tv.textStorage?.attribute(.link, at: location, effectiveRange: nil) as? URL)?.absoluteString
    }

    func testTypedURLsAreNormalized() {
        XCTAssertEqual(EditorViewController.normalizedURL("example.com"), "https://example.com")
        XCTAssertEqual(EditorViewController.normalizedURL(" https://a.b/c?d=1 "), "https://a.b/c?d=1")
        XCTAssertEqual(EditorViewController.normalizedURL("hola@libretilla.app"), "mailto:hola@libretilla.app")
        XCTAssertEqual(EditorViewController.normalizedURL("mailto:x@y.z"), "mailto:x@y.z")
        XCTAssertNil(EditorViewController.normalizedURL("two words"))
        XCTAssertNil(EditorViewController.normalizedURL(""))
    }

    func testLinkingASelectionIsUndoableAndSaved() throws {
        try open("01-plain.docx")
        let r = try range(of: "plain paragraph")
        editor.applyLink("https://libretilla.app", to: r)
        XCTAssertEqual(url(at: r.location), "https://libretilla.app")
        // The Hyperlink character style colours it.
        let color = tv.textStorage?.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(color)

        let (back, data) = try saved()
        let xml = String(decoding: back.body.serialized(), as: UTF8.self)
        XCTAssertTrue(xml.contains("<w:hyperlink r:id="))
        let rels = try OPCPackage(data: data).relationships(of: "word/document.xml").filter { $0.isExternal }
        XCTAssertEqual(rels.map(\.target), ["https://libretilla.app"])

        doc.undoManager?.undo()
        XCTAssertNil(url(at: r.location))
        XCTAssertFalse(String(decoding: try saved().0.body.serialized(), as: UTF8.self).contains("<w:hyperlink"))
    }

    func testTypingInsideALinkExtendsItButNotAtItsEnd() throws {
        try open("06-hyperlinks.docx")
        let r = try range(of: "example.com")
        tv.setSelectedRange(NSRange(location: r.location + 7, length: 0))  // example|.com
        tv.insertText("s", replacementRange: tv.selectedRange())
        XCTAssertEqual(
            (tv.string as NSString).substring(with: NSRange(location: r.location, length: 12)), "examples.com")
        XCTAssertNotNil(url(at: r.location + 7))

        tv.setSelectedRange(NSRange(location: r.location + 12, length: 0))  // after the link
        tv.insertText("!", replacementRange: tv.selectedRange())
        XCTAssertNil(url(at: r.location + 12))

        let (back, _) = try saved()
        let xml = String(decoding: back.body.serialized(), as: UTF8.self)
        XCTAssertTrue(xml.contains("examples.com</w:t></w:r></w:hyperlink>"))
    }

    func testRemovingALinkKeepsItsText() throws {
        try open("06-hyperlinks.docx")
        let found = try XCTUnwrap(
            AttributedStringBridge.link(at: try range(of: "example.com").location, in: tv.textStorage!))
        editor.removeLink(in: found.range)
        XCTAssertNil(url(at: found.range.location))
        let (back, _) = try saved()
        XCTAssertTrue(back.body.plainText.contains("Visit example.com for details."))
    }

    func testInsertingALinkAtTheCaret() throws {
        try open("01-plain.docx")
        let at = try range(of: "plain paragraph").location
        editor.insertLink("Libretilla", url: "https://libretilla.app", at: NSRange(location: at, length: 0))
        XCTAssertEqual(url(at: at), "https://libretilla.app")
        let (back, _) = try saved()
        XCTAssertTrue(back.body.plainText.contains("This is a Libretillaplain paragraph"))
    }

    func testAPlainClickOnALinkPlacesTheCaret() throws {
        try open("06-hyperlinks.docx")
        let at = try range(of: "example.com").location + 3
        XCTAssertTrue(editor.textView(tv, clickedOnLink: URL(string: "https://example.com")!, at: at))
        XCTAssertEqual(tv.selectedRange(), NSRange(location: at, length: 0))
    }

    // MARK: Content controls (backlog 22)

    /// Typing over a form's placeholder (selected, as a click in Word selects it) fills the control.
    func testTypingFillsAContentControlsPlaceholder() throws {
        var package = try OPCPackage(data: try Data(contentsOf: Self.fixtures.appendingPathComponent("01-plain.docx")))
        let control =
            #"<w:p><w:r><w:t xml:space="preserve">Name: </w:t></w:r><w:sdt><w:sdtPr><w:id w:val="42"/>"#
            + #"<w:showingPlcHdr/><w:text/></w:sdtPr><w:sdtContent><w:r><w:t>Enter a name.</w:t></w:r>"#
            + "</w:sdtContent></w:sdt><w:r><w:t>!</w:t></w:r></w:p>"
        let xml = String(decoding: try XCTUnwrap(package["word/document.xml"]), as: UTF8.self)
            .replacingOccurrences(of: "<w:body>", with: "<w:body>" + control)
        package.setPart("word/document.xml", data: Data(xml.utf8))
        let url = scratch.appendingPathComponent("form.docx")
        try package.serialized().write(to: url)
        doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
        makeWindow(for: doc)

        tv.setSelectedRange(try range(of: "Enter a name."))
        tv.insertText("Ada", replacementRange: tv.selectedRange())
        tv.insertText(" Lovelace", replacementRange: tv.selectedRange())
        // Return at the control's end and typing on: the new line isn't the control's.
        tv.insertNewline(nil)
        tv.insertText("Next", replacementRange: tv.selectedRange())
        let saved = String(decoding: try XCTUnwrap(try saved().0.package["word/document.xml"]), as: UTF8.self)
        XCTAssertTrue(
            saved.contains(
                #"<w:sdt><w:sdtPr><w:id w:val="42"/><w:text/></w:sdtPr><w:sdtContent><w:r><w:t>Ada Lovelace</w:t>"#
                    + "</w:r></w:sdtContent></w:sdt></w:p>"), saved)
        XCTAssertTrue(saved.contains("<w:t>Next!</w:t>"), "the rest of the line, after the control")
        XCTAssertEqual(saved.components(separatedBy: "<w:sdt>").count, 2, "one control")
    }

    // MARK: Pasting into another document (backlog 23)

    func testPastingIntoAnotherDocumentKeepsWordFormatting() throws {
        func opened(_ fixture: String) throws -> LibretillaDocument {
            let url = scratch.appendingPathComponent(fixture)
            try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent(fixture), to: url)
            let doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
            makeWindow(for: doc)
            return doc
        }
        let source = try opened("02-headings.docx")
        let links = try opened("06-hyperlinks.docx")
        try open("12-pages.docx")  // Pages' styles: "Heading 2" has another id, no "Quote"
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("libretilla-test-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        func copy(_ text: String, from doc: LibretillaDocument) throws {
            let view = try XCTUnwrap(doc.editor?.textView)
            let r = (view.string as NSString).range(of: text)
            XCTAssertNotEqual(r.location, NSNotFound)
            view.setSelectedRange(r)
            pasteboard.clearContents()
            XCTAssertTrue(view.writeSelection(to: pasteboard, types: view.writablePasteboardTypes))
        }
        func paste(at location: Int = 0) {
            tv.setSelectedRange(NSRange(location: location, length: 0))
            XCTAssertTrue(tv.readSelection(from: pasteboard))
        }
        try copy("Heading 2\n", from: source)
        paste()
        try copy("To be, or not to be, that is the question.\n", from: source)
        paste()
        try copy("example.com", from: links)
        paste(at: (tv.string as NSString).length - 1)
        let (saved, data) = try saved()
        let package = try OPCPackage(data: data)
        let xml = String(decoding: try XCTUnwrap(package["word/document.xml"]), as: UTF8.self)
        XCTAssertTrue(
            xml.contains(#"<w:pStyle w:val="Heading 2"/></w:pPr><w:r><w:t>Heading 2</w:t>"#), "Pages' own heading 2")
        XCTAssertTrue(xml.contains(#"<w:pStyle w:val="Quote"/>"#), "the quote style, copied in")
        XCTAssertNotNil(saved.styles.styleId(named: "Quote"))
        let link = try XCTUnwrap(
            saved.hyperlinkTargets.first { $0.value == "https://example.com/" }, "the link's own relationship")
        XCTAssertTrue(xml.contains("r:id=\"\(link.key)\""))
        _ = links
    }

    /// Text pasted without a paragraph mark takes the paragraph it goes into: a heading stays a heading.
    func testPastedWordsTakeTheParagraphTheyGoInto() throws {
        try open("02-headings.docx")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("libretilla-test-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        tv.setSelectedRange(try range(of: "Elit enim"))
        XCTAssertTrue(tv.writeSelection(to: pasteboard, types: tv.writablePasteboardTypes))
        tv.setSelectedRange(NSRange(location: try range(of: "Heading 2").location, length: 0))
        XCTAssertTrue(tv.readSelection(from: pasteboard))
        let xml = String(decoding: try XCTUnwrap(try saved().0.package["word/document.xml"]), as: UTF8.self)
        XCTAssertTrue(
            xml.contains(#"<w:pPr><w:pStyle w:val="Heading2"/></w:pPr><w:r><w:t>Elit enimHeading 2</w:t>"#),
            "still Heading 2, with no direct formatting: \(xml)")
    }
}
