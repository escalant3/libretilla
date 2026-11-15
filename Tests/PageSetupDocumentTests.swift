import AppKit
import LibretillaDocx
import PDFKit
import XCTest

@testable import Libretilla

/// M3 page setup and PDF export through the real document, editor and save path.
@MainActor
final class PageSetupDocumentTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/generated")

    var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("libretilla-pages-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
    }

    func open(_ fixture: String) throws -> LibretillaDocument {
        let url = scratch.appendingPathComponent(fixture)
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent(fixture), to: url)
        let doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
        makeWindow(for: doc)
        return doc
    }

    func saved(_ doc: LibretillaDocument) throws -> DocxDocument {
        let url = scratch.appendingPathComponent("\(UUID()).docx")
        let done = expectation(description: "saved")
        var failure: Error?
        doc.save(to: url, ofType: LibretillaDocument.docxType, for: .saveToOperation) { error in
            failure = error
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        if let failure { throw failure }
        return try OOXMLCodec().read(try Data(contentsOf: url))
    }

    func pdfPages(_ doc: LibretillaDocument) throws -> PDFDocument {
        let url = scratch.appendingPathComponent("\(UUID()).pdf")
        try doc.writePDF(to: url, showsProgress: false)
        return try XCTUnwrap(PDFDocument(url: url))
    }

    func testEditorFollowsTheDocumentsPageSize() throws {
        let a4 = try open("07-header-footer.docx")
        let editor = try XCTUnwrap(a4.editor)
        XCTAssertEqual(editor.pageSetup.width, 11906)
        XCTAssertEqual(editor.textView.frame.width, a4.pageSetup.textWidth, accuracy: 0.5)
        XCTAssertEqual(editor.textView.textContainerOrigin.y, 72)
        XCTAssertFalse(a4.isDocumentEdited, "opening never marks a document edited")
        XCTAssertEqual(a4.printInfo.paperSize.width, 595.3, accuracy: 1)

        let letter = try open("01-plain.docx")
        XCTAssertEqual(try XCTUnwrap(letter.editor).textView.frame.width, 468)
    }

    func testTopAndBottomMarginsAreAboveTheFirstLineAndBelowTheLast() throws {
        let doc = try open("01-plain.docx")
        var setup = doc.pageSetup
        (setup.top, setup.bottom) = (720, 2880)  // ½″ above, 2″ below
        doc.setPageSetup(setup)
        let tv = try XCTUnwrap(doc.editor?.textView)
        XCTAssertEqual(tv.textContainerOrigin.y, 36)
        XCTAssertEqual(tv.textContainerInset.height * 2, 36 + 144, "TextKit sizes the view by twice the inset")

        // A text view laid out the same way: the first line starts at the top margin, and the view ends the
        // bottom margin below the last line.
        let view = LibretillaTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 100)
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        view.string = String(repeating: "Some text to fill a few lines. ", count: 40)
        view.textContainerInset = tv.textContainerInset
        view.topMargin = 36
        let layout = try XCTUnwrap(view.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        view.sizeToFit()
        var last: CGRect = .zero
        var first: CGRect?
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: .ensuresLayout) { f in
            first = first ?? f.layoutFragmentFrame
            last = f.layoutFragmentFrame
            return true
        }
        XCTAssertEqual(try XCTUnwrap(first).minY + view.textContainerOrigin.y, 36, accuracy: 0.5)
        XCTAssertEqual(view.frame.height - (last.maxY + view.textContainerOrigin.y), 144, accuracy: 1)
        // Clicks map to the text where it's drawn.
        XCTAssertEqual(view.characterIndexForInsertion(at: NSPoint(x: 0.5, y: 38)), 0)
    }

    func testNewDocumentsAreA4InCharter() throws {
        let doc = LibretillaDocument()
        makeWindow(for: doc)
        XCTAssertEqual(doc.pageSetup, .a4)
        let tv = try XCTUnwrap(doc.editor?.textView)
        XCTAssertEqual(tv.frame.width, PageSetup.a4.textWidth, accuracy: 0.5)
        tv.insertText("Hola", replacementRange: NSRange(location: 0, length: 0))
        let font = try XCTUnwrap(tv.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font.familyName, "Charter")
        XCTAssertEqual(font.pointSize, 12)

        let saved = try saved(doc)
        XCTAssertEqual(saved.body.pageSetup, .a4)
        let (_, normal) = saved.styles.resolveParagraphStyle(nil)
        XCTAssertEqual(saved.styles.fontFamily(for: normal), "Charter")
        XCTAssertEqual(normal.size, 12)
    }

    func testPaperFillsTheWindowUnlessPageEdgesAreShown() throws {
        let editor = EditorViewController()
        editor.loadView()
        let scroll = try XCTUnwrap(editor.view as? NSScrollView)
        let canvas = try XCTUnwrap(scroll.documentView as? PageCanvasView)
        XCTAssertFalse(editor.showsPageEdges)
        XCTAssertEqual(scroll.backgroundColor, .textBackgroundColor)

        scroll.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        canvas.layoutSubtreeIfNeeded()
        // The text column stays at the document's text width, centred, and starts at the top.
        XCTAssertEqual(editor.textView.frame.width, PageSetup.a4.textWidth, accuracy: 0.5)
        XCTAssertEqual(editor.textView.frame.midX, canvas.bounds.midX, accuracy: 1)
        XCTAssertEqual(editor.textView.frame.minY, 0)

        editor.showsPageEdges = true
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.backgroundColor, .underPageBackgroundColor)
        XCTAssertEqual(editor.textView.frame.minY, 32)
        XCTAssertEqual(canvas.pageRect.width, PageSetup.a4.pageSize.width, accuracy: 0.5)
    }

    func testPageSetupChangeIsUndoableAndSaved() throws {
        let doc = try open("01-plain.docx")
        var setup = doc.pageSetup
        setup.left = 2880
        doc.setPageSetup(setup)
        XCTAssertEqual(doc.editor?.textView.frame.width ?? 0, 396, accuracy: 0.5)
        XCTAssertEqual(doc.printInfo.leftMargin, 144)
        XCTAssertEqual(try saved(doc).body.pageSetup.left, 2880)

        doc.undoManager?.undo()
        XCTAssertEqual(doc.pageSetup, .letter)
        XCTAssertEqual(doc.editor?.textView.frame.width ?? 0, 468, accuracy: 0.5)
        XCTAssertEqual(try saved(doc).body.pageSetup, .letter)
    }

    func testPageSetupSheetChangesPaperAndOrientationButKeepsMargins() throws {
        let doc = try open("01-plain.docx")
        let info = doc.printInfo.copy() as! NSPrintInfo
        info.paperSize = PageSetup.a4.pageSize
        info.orientation = .landscape
        XCTAssertTrue(doc.shouldChangePrintInfo(info))
        let setup = doc.pageSetup
        XCTAssertTrue(setup.isLandscape)
        XCTAssertEqual(setup.width, 16838)
        XCTAssertEqual(setup.height, 11906)
        XCTAssertEqual(setup.left, 1440)
        XCTAssertEqual(try saved(doc).body.pageSetup, setup)
    }

    // MARK: Margins

    func testMarginsSheetChangesMarginsUndoablyAndKeepsTheRestOfTheSection() throws {
        let doc = try open("01-plain.docx")
        let editor = try XCTUnwrap(doc.editor)
        editor.editMargins(nil)
        let sheet = try XCTUnwrap(editor.marginsEditor)
        XCTAssertEqual(sheet.points(.left), 72)
        sheet.set(.left, points: 108)
        sheet.set(.top, points: 54)
        sheet.ok()
        XCTAssertEqual(doc.undoManager?.undoActionName, String(localized: "Margins"))
        XCTAssertEqual(editor.textView.frame.width, 612 - 108 - 72, accuracy: 0.5)
        XCTAssertEqual(editor.textView.textContainerOrigin.y, 54)
        XCTAssertEqual(doc.printInfo.leftMargin, 108)

        let saved = try saved(doc)
        XCTAssertEqual(saved.body.pageSetup.left, 2160)
        XCTAssertEqual(saved.body.pageSetup.top, 1080)
        XCTAssertEqual(saved.body.pageSetup.width, PageSetup.letter.width, "paper unchanged")
        XCTAssertEqual(saved.body.pageSetup.header, 720, "header distance kept")

        doc.undoManager?.undo()
        XCTAssertEqual(doc.pageSetup, .letter)
    }

    func testMarginsSheetShowsRulerUnitsAndKeepsSomeText() {
        let sheet = MarginsSheet(setup: .letter, unit: .inches)
        XCTAssertEqual(sheet.value(.left).wrappedValue, 1, accuracy: 0.001)
        sheet.value(.left).wrappedValue = 1.5
        XCTAssertEqual(sheet.setup.left, 2160)
        // At least half an inch of text stays: 8.5″ − 1.5″ − 0.5″ = 6.5″ at most on the right.
        XCTAssertEqual(sheet.range(.right).upperBound, 6.5, accuracy: 0.001)
        sheet.value(.right).wrappedValue = 20
        XCTAssertEqual(sheet.setup.right, 9360)

        let cm = MarginsSheet(setup: .a4, unit: .centimeters)
        XCTAssertEqual(cm.value(.top).wrappedValue, 2.5, accuracy: 0.01)
        XCTAssertEqual(cm.value(.left).wrappedValue, 3, accuracy: 0.01)
    }

    func testMarginsSheetDefaultsFollowThePaper() {
        var letter = PageSetup.letter
        (letter.left, letter.top) = (100, 100)
        let a = MarginsSheet(setup: letter)
        a.useDefaults()
        XCTAssertEqual(a.setup, .letter)

        var landscape = PageSetup.a4
        (landscape.width, landscape.height, landscape.isLandscape) = (16838, 11906, true)
        let b = MarginsSheet(setup: landscape)
        b.useDefaults()
        XCTAssertEqual(b.setup.top, PageSetup.a4.left, "turned with the paper")
        XCTAssertEqual(b.setup.left, PageSetup.a4.top)
    }

    func testCancellingTheMarginsSheetChangesNothing() throws {
        let doc = try open("01-plain.docx")
        let sheet = MarginsSheet(setup: doc.pageSetup)
        var called = false
        var result: PageSetup? = .a4
        sheet.onDone = {
            called = true
            result = $0
        }
        sheet.set(.left, points: 200)
        sheet.cancel()
        XCTAssertTrue(called)
        XCTAssertNil(result)
        XCTAssertEqual(doc.pageSetup, .letter)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    /// The lines on a PDF page, top to bottom, as rectangles in PDF points (origin at the bottom left).
    func lineBounds(_ pdf: PDFDocument, _ page: Int) throws -> [CGRect] {
        let page = try XCTUnwrap(pdf.page(at: page))
        return try XCTUnwrap(page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)))
            .selectionsByLine().map { $0.bounds(for: page) }.sorted { $0.maxY > $1.maxY }
    }

    /// Backlog 39: the top margin is above the first line on each page and the bottom margin below the last (AppKit
    /// swapped them).
    func testPDFKeepsTheTopAndBottomMarginsApart() throws {
        for landscape in [false, true] {
            let doc = try open("09-large.docx")
            var setup = doc.pageSetup
            if landscape { (setup.width, setup.height, setup.isLandscape) = (setup.height, setup.width, true) }
            (setup.top, setup.bottom) = (2880, 360)  // 2″ above, ¼″ below
            doc.setPageSetup(setup)
            let pdf = try pdfPages(doc)
            let height = try XCTUnwrap(pdf.page(at: 1)).bounds(for: .mediaBox).height
            let lines = try lineBounds(pdf, 1)
            let top = height - (lines.first?.maxY ?? 0)
            XCTAssertGreaterThanOrEqual(top, 144 - 1, "landscape: \(landscape)")
            XCTAssertLessThan(top, 144 + 12, "landscape: \(landscape)")
            let bottom = lines.last?.minY ?? 0
            XCTAssertGreaterThanOrEqual(bottom, 18 - 1, "landscape: \(landscape)")
            XCTAssertLessThan(bottom, 18 + 40, "a full page: the last line is near the ¼″ margin")
            doc.close()
            try FileManager.default.removeItem(at: scratch.appendingPathComponent("09-large.docx"))
        }
    }

    /// Backlog 27: chips print as Word prints what they stand for, where Libretilla knows it.
    func testChipsPrintWhatTheyStandFor() throws {
        let pdf = try pdfPages(try open("10-word-features.docx"))
        let text = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }.joined(separator: "\n")
            .replacingOccurrences(of: "\n", with: " ")
        XCTAssertTrue(text.contains("A footnote reference follows1 ."), "the footnote's number: \(text)")
        XCTAssertTrue(
            text.contains("Floating text box with square wrapping. Consequat"), "the text box's text, on its own line")
        XCTAssertFalse(text.contains("Comment"), "no comment chip")
        XCTAssertTrue(text.contains("Block-level content control."), "the content control's paragraphs")
        XCTAssertTrue(text.contains("E=mc^2"), "the equation, as linear text: \(text)")
        XCTAssertEqual(PrintTextView.lowerRoman(14), "xiv")
    }

    /// Backlog 24: a footnote prints at the foot of the page its reference is on.
    func testFootnotesPrintAtTheFootOfTheirPage() throws {
        let pdf = try pdfPages(try open("10-word-features.docx"))
        let pages = (0..<pdf.pageCount).filter { pdf.page(at: $0)?.string?.contains("This is a footnote.") == true }
        XCTAssertEqual(pages, [0], "once, on the reference's page")
        let page = try XCTUnwrap(pdf.page(at: 0))
        let note = try XCTUnwrap(pdf.findString("This is a footnote.", withOptions: []).first).bounds(for: page)
        let reference = try XCTUnwrap(pdf.findString("A footnote reference", withOptions: []).first).bounds(for: page)
        XCTAssertLessThan(note.maxY, reference.minY, "below the text")
        XCTAssertLessThan(note.minY, 72 + 40, "just above the bottom margin")
        let lines = try lineBounds(pdf, 0).filter { $0.minY > note.maxY + 1 }
        XCTAssertFalse(lines.isEmpty)
    }

    func testPagesEndEarlyToFitTheirFootnotes() throws {
        let pdf = try pdfPages(try open("19-notes.docx"))
        func pages(of text: String) -> [Int] {
            (0..<pdf.pageCount).filter { pdf.page(at: $0)?.string?.contains(text) == true }
        }
        XCTAssertGreaterThan(pdf.pageCount, 3)
        for n in 1...24 {
            let note = pages(of: "Footnote \(n). ")
            XCTAssertEqual(note.count, 1, "footnote \(n) printed once")
            let paragraph = try XCTUnwrap(pages(of: "Paragraph \(n). ").first)
            XCTAssertTrue([paragraph, paragraph + 1].contains(note.first ?? -1), "footnote \(n) by its reference")
        }
        // On every page the body ends above the notes.
        for i in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: i))
            let notes = pdf.findString("Footnote ", withOptions: []).filter { $0.pages.first == page }
                .map { $0.bounds(for: page) }
            guard let firstNote = notes.map(\.maxY).max() else { continue }
            let body = pdf.findString("Paragraph ", withOptions: []).filter { $0.pages.first == page }
                .map { $0.bounds(for: page) }
            for line in body { XCTAssertGreaterThan(line.minY, firstNote, "page \(i + 1)") }
        }
        let last = pdf.pageCount - 1
        XCTAssertEqual(pages(of: "Endnote 1."), [last])
        XCTAssertEqual(pages(of: "Endnote 2."), [last])
        XCTAssertTrue(pdf.page(at: last)?.string?.contains("The end.i Really.ii") == true)
    }

    /// A footnote too long for its page continues at the foot of the next, above that page's own notes.
    func testALongFootnoteContinuesOnTheNextPage() throws {
        var package = try OPCPackage(data: try Data(contentsOf: Self.fixtures.appendingPathComponent("19-notes.docx")))
        let words = (1...700).map { "lnw\($0)" }
        let footnotes = String(decoding: try XCTUnwrap(package["word/footnotes.xml"]), as: UTF8.self)
            .replacingOccurrences(of: "> Footnote 1. ", with: "> Footnote 1. " + words.joined(separator: " ") + " ")
        package.setPart("word/footnotes.xml", data: Data(footnotes.utf8))
        let url = scratch.appendingPathComponent("long-note.docx")
        try package.serialized().write(to: url)
        let doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
        makeWindow(for: doc)
        let pdf = try pdfPages(doc)
        let text = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }.joined(separator: " ")
        let found = text.matches(of: try Regex("lnw[0-9]+")).map { String(text[$0.range]) }
        XCTAssertEqual(found, words, "the whole note, once, in order")
        let pages = (0..<pdf.pageCount).filter { pdf.page(at: $0)?.string?.contains("lnw") == true }
        XCTAssertGreaterThan(pages.count, 1, "continued")
        XCTAssertEqual(pages, Array(pages[0]...pages[pages.count - 1]), "on consecutive pages")
        // Every page's body still ends above its notes.
        for i in pages {
            let page = try XCTUnwrap(pdf.page(at: i))
            guard
                let top = pdf.findString("lnw", withOptions: []).filter({ $0.pages.first == page })
                    .map({ $0.bounds(for: page).maxY }).max()
            else { continue }
            let bottom =
                pdf.findString("lnw", withOptions: []).filter({ $0.pages.first == page })
                .map({ $0.bounds(for: page).minY }).min() ?? 0
            XCTAssertGreaterThan(bottom, 72 - 4, "page \(i + 1): the note ends at the bottom margin")
            for line in pdf.findString("Paragraph ", withOptions: []).filter({ $0.pages.first == page }) {
                XCTAssertGreaterThan(line.bounds(for: page).minY, top, "page \(i + 1)")
            }
        }
        doc.close()
    }

    /// Backlog 11: floating pictures print beside their paragraphs, with the text wrapped around them.
    func testFloatingPicturesPrint() throws {
        let pdf = try pdfPages(try open("20-floating.docx"))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        let image = page.thumbnail(of: box.size, for: .mediaBox)
        let rep = try XCTUnwrap(
            image.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init))
        try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("floating-print.png"))
        // The picture on the right: blue squares near the right margin, at the first paragraph.
        let scale = CGFloat(rep.pixelsWide) / box.width
        var blue = 0
        for x in stride(from: Int((box.width - 72 - 90) * scale), to: Int((box.width - 72) * scale), by: 2) {
            for y in stride(from: Int(100 * scale), to: Int(260 * scale), by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.blueComponent > 0.6 && c.redComponent < 0.5 { blue += 1 }
            }
        }
        XCTAssertGreaterThan(blue, 50, "the floating picture is printed")
        // Its paragraph's text stops before it.
        let words = pdf.findString("Right.", withOptions: []).first.map { $0.bounds(for: page) }
        XCTAssertNotNil(words)
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined()
        XCTAssertTrue(text.contains("The end."))
    }

    /// Backlog 8: a tall first-page header (a letterhead) pushes down the first page only, as in Word.
    func testATallFirstPageHeaderPushesOnlyTheFirstPage() throws {
        var package = try OPCPackage(
            data: try Data(contentsOf: Self.fixtures.appendingPathComponent("14-headers-footers.docx")))
        let lines = (1...6).map { "<w:p><w:r><w:t>Letterhead line \($0)</w:t></w:r></w:p>" }.joined()
        let header = String(decoding: try XCTUnwrap(package["word/header1.xml"]), as: UTF8.self)
            .replacingOccurrences(of: "</w:hdr>", with: lines + "</w:hdr>")
        package.setPart("word/header1.xml", data: Data(header.utf8))
        let url = scratch.appendingPathComponent("letterhead.docx")
        try package.serialized().write(to: url)
        let doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
        makeWindow(for: doc)
        let pdf = try pdfPages(doc)
        let height = try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox).height
        func bodyTop(_ i: Int) throws -> CGFloat {
            let page = try XCTUnwrap(pdf.page(at: i))
            // The body's first line: the highest line below the header.
            let header = pdf.findString("Letterhead line 6", withOptions: []).first { $0.pages.first == page }
            // Without the letterhead: below the page's own one-line header (½″ down).
            let floor = header.map { height - $0.bounds(for: page).minY } ?? 50
            let tops = try lineBounds(pdf, i).map { height - $0.maxY }.filter { $0 > floor + 1 && $0 < height / 2 }
            return try XCTUnwrap(tops.min())
        }
        let first = try bodyTop(0)
        let second = try bodyTop(1)
        let letterhead = try XCTUnwrap(pdf.findString("Letterhead line 6", withOptions: []).first)
        let page0 = try XCTUnwrap(pdf.page(at: 0))
        XCTAssertGreaterThan(first, height - letterhead.bounds(for: page0).minY, "page 1's body below its letterhead")
        XCTAssertLessThan(second, first - 40, "page 2 keeps its own, shorter header's margin")
        XCTAssertEqual(second, 72, accuracy: 20)
        doc.close()
    }

    /// Backlog 24: double-clicking a footnote's number edits the note; printing and saving show the change.
    func testEditingAFootnote() throws {
        let doc = try open("19-notes.docx")
        let editor = try XCTUnwrap(doc.editor)
        let storage = try XCTUnwrap(editor.textView.textStorage)
        var reference: Int?
        storage.enumerateAttribute(.libretillaOpaque, in: NSRange(location: 0, length: storage.length)) { v, r, stop in
            if (v as? OpaqueInlineBox)?.inline.noteId == "2" {
                reference = r.location
                stop.pointee = true
            }
        }
        let at = try XCTUnwrap(reference)
        XCTAssertTrue(editor.textView(editor.textView, doubleClickedAt: at, on: at), "the note's sheet opens")
        let sheet = try XCTUnwrap(editor.noteEditor)
        defer { if let w = editor.view.window, let s = w.attachedSheet { w.endSheet(s) } }
        let tv = sheet.textView
        let r = (tv.string as NSString).range(of: "Footnote 2.")
        XCTAssertNotEqual(r.location, NSNotFound, tv.string)
        tv.setSelectedRange(r)
        tv.insertText("Second note.", replacementRange: r)
        sheet.done()
        // One undoable step (NSDocument counts it as an edit when the event's undo group closes).
        XCTAssertEqual(doc.undoManager?.undoActionName, String(localized: "Typing"))
        let written = try saved(doc)
        XCTAssertTrue(written.notes.story(.footnote, id: "2")?.body.plainText.contains("Second note.") ?? false)
        let pdf = try pdfPages(doc)
        XCTAssertNotNil(pdf.findString("Second note.", withOptions: []).first, "printed")
        doc.undoManager?.undo()
        XCTAssertTrue(try saved(doc).notes.story(.footnote, id: "2")?.body.plainText.contains("Footnote 2.") ?? false)
        doc.close()
    }

    /// Backlog 24: double-clicking a text box edits its text, in the drawing and its VML copy.
    func testEditingATextBox() throws {
        let doc = try open("10-word-features.docx")
        let editor = try XCTUnwrap(doc.editor)
        let storage = try XCTUnwrap(editor.textView.textStorage)
        var at: Int?
        storage.enumerateAttribute(.libretillaOpaque, in: NSRange(location: 0, length: storage.length)) { v, r, stop in
            if (v as? OpaqueInlineBox)?.inline.textBoxStory != nil {
                at = r.location
                stop.pointee = true
            }
        }
        let index = try XCTUnwrap(at)
        XCTAssertTrue(editor.textView(editor.textView, doubleClickedAt: index, on: index))
        let sheet = try XCTUnwrap(editor.noteEditor)
        defer { if let w = editor.view.window, let s = w.attachedSheet { w.endSheet(s) } }
        let r = (sheet.textView.string as NSString).range(of: "square")
        sheet.textView.insertText("tight", replacementRange: r)
        sheet.done()
        func documentXML() throws -> String {
            let url = scratch.appendingPathComponent("\(UUID()).docx")
            let done = expectation(description: "saved")
            doc.save(to: url, ofType: LibretillaDocument.docxType, for: .saveToOperation) { _ in done.fulfill() }
            wait(for: [done], timeout: 10)
            return String(
                decoding: try XCTUnwrap(try OPCPackage(data: Data(contentsOf: url))["word/document.xml"]), as: UTF8.self
            )
        }
        XCTAssertEqual(try documentXML().components(separatedBy: "Floating text box with tight wrapping.").count, 3)
        doc.undoManager?.undo()
        XCTAssertEqual(try documentXML().components(separatedBy: "Floating text box with square wrapping.").count, 3)
        doc.close()
    }

    func testPDFUsesTheDocumentsPaperSize() throws {
        let a4 = try pdfPages(try open("07-header-footer.docx"))
        let a4Box = try XCTUnwrap(a4.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(a4Box.width, 595.3, accuracy: 0.5)
        XCTAssertEqual(a4Box.height, 841.9, accuracy: 0.5)

        let letter = try pdfPages(try open("01-plain.docx"))
        let letterBox = try XCTUnwrap(letter.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(letterBox.size, CGSize(width: 612, height: 792))
        XCTAssertEqual(letter.pageCount, 1)
        XCTAssertTrue(letter.string?.contains("This is a plain paragraph of text") ?? false)
    }

    func testPDFPaginatesALongDocumentAndKeepsTheLastLine() throws {
        let doc = try open("09-large.docx")
        let pdf = try pdfPages(doc)
        XCTAssertGreaterThan(pdf.pageCount, 50)
        let lastWords = try XCTUnwrap(
            doc.editor?.textView.string.replacingOccurrences(of: "\u{FFFC}", with: "")
                .split(whereSeparator: \.isWhitespace).suffix(3).joined(separator: " "))
        // The document ends with a page break, so (as in Word) the last page is empty and the text ends on
        // the page before.
        XCTAssertTrue(
            pdf.page(at: pdf.pageCount - 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let lastTextPage = try XCTUnwrap(pdf.page(at: pdf.pageCount - 2)?.string)
        XCTAssertTrue(
            lastTextPage.split(whereSeparator: \.isWhitespace).joined(separator: " ").contains(lastWords),
            "last text page ends with \(lastWords)")
    }

    // MARK: Sections

    func testEachSectionPrintsOnItsOwnPaper() throws {
        let doc = try open("15-sections.docx")
        XCTAssertEqual(doc.pageSetup.width, 11906, "the editor shows the final section's")
        let pdf = try pdfPages(doc)
        XCTAssertEqual(pdf.pageCount, 4)
        let sizes = (0..<pdf.pageCount).map { pdf.page(at: $0)!.bounds(for: .mediaBox).size }
        XCTAssertEqual(sizes[0], CGSize(width: 612, height: 792), "Letter")
        XCTAssertEqual(sizes[1], CGSize(width: 792, height: 612), "landscape")
        XCTAssertEqual(sizes[3].width, 595.3, accuracy: 0.5, "A4")

        func text(_ i: Int) -> String { pdf.page(at: i)?.string ?? "" }
        XCTAssertTrue(text(0).contains("Section one"))
        XCTAssertFalse(text(0).contains("Section two"))
        XCTAssertTrue(text(1).contains("Section two"))
        XCTAssertTrue(text(1).contains("Section three"), "a continuous section stays on the page")
        XCTAssertFalse(text(2).contains("Section"), "blank: an even-page section can't start on page 3")
        XCTAssertTrue(text(3).contains("Section four"))
        // Only the final section has a footer (backlog 7: the sections before it have none to inherit). It
        // numbers the pages across sections.
        XCTAssertFalse(text(0).contains("Page 1"))
        XCTAssertFalse(text(1).contains("Page 2"))
        XCTAssertTrue(text(3).contains("Page 4"))

        // The A4 section's 2″ left margin.
        let body = try XCTUnwrap(pdf.page(at: 3)?.selection(for: NSRange(location: 0, length: 1)))
        XCTAssertEqual(body.bounds(for: pdf.page(at: 3)!).minX, 144, accuracy: 2)
    }

    /// Backlog 32: sections laid out like the final one follow its Page Setup and Margins; others keep theirs.
    func testSectionsSharingTheSetupFollowItsChanges() throws {
        let doc = try open("16-section-headers.docx")
        var setup = doc.pageSetup
        setup.left = 2880
        doc.setPageSetup(setup, actionName: "Margins")
        XCTAssertEqual(doc.printParts().map(\.setup.left), [2880, 2880, 2880, 2880])
        let saved = try saved(doc)
        let xml = String(decoding: saved.body.serialized(), as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: #"w:left="2880""#).count - 1, 4, "every section's w:pgMar")
        doc.undoManager?.undo()
        XCTAssertEqual(doc.printParts().map(\.setup.left), [1440, 1440, 1440, 1440], "one undo step")

        let mixed = try open("15-sections.docx")
        let before = mixed.printParts().map(\.setup)
        var a4 = mixed.pageSetup
        a4.left = 1440
        mixed.setPageSetup(a4)
        XCTAssertEqual(Array(mixed.printParts().map(\.setup).dropLast()), Array(before.dropLast()))
    }

    func testPrintingASectionedDocumentPrintsItsPDF() throws {
        let doc = try open("15-sections.docx")
        let op = try doc.printOperation(withSettings: [:])
        XCTAssertNotNil(op.view, "a PDF view of the sections' pages")
        XCTAssertEqual(doc.printParts().count, 3, "the continuous section joins the landscape pages")
        XCTAssertEqual(try open("01-plain.docx").printParts().count, 1)
    }

    func testPDFOfALandscapeDocumentIsWide() throws {
        let doc = try open("01-plain.docx")
        var setup = doc.pageSetup
        (setup.width, setup.height, setup.isLandscape) = (setup.height, setup.width, true)
        doc.setPageSetup(setup)
        let box = try XCTUnwrap(try pdfPages(doc).page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(box.size, CGSize(width: 792, height: 612))
    }

    // MARK: Page breaks

    func testPageBreaksStartNewPagesInThePDFWithoutTheirChips() throws {
        // Three short sections separated by Word page breaks, then "Last page."
        let pdf = try pdfPages(try open("07-header-footer.docx"))
        XCTAssertEqual(pdf.pageCount, 4)
        XCTAssertTrue(pdf.page(at: 3)?.string?.contains("Last page.") ?? false)
        XCTAssertFalse(pdf.string?.contains("Page break") ?? true)
        XCTAssertFalse(pdf.string?.contains("\u{FFFC}") ?? true, "no object characters in the PDF's text")
    }

    /// Insert ▸ Page Break goes to the first responder, the text view: the editor must be the first in the chain
    /// to handle it. (Named `insertPageBreak:`, it was handled by NSTextView, which inserts a bare U+000C.)
    func testPageBreakMenuActionReachesTheEditorFromTheTextView() throws {
        let doc = try open("01-plain.docx")
        let editor = try XCTUnwrap(doc.editor)
        let item = try XCTUnwrap(
            MainMenu.make().items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "Page Break" })
        let action = try XCTUnwrap(item.action)
        var responder: NSResponder? = editor.textView
        while let r = responder, !r.responds(to: action) { responder = r.nextResponder }
        XCTAssertTrue(responder === editor, "handled by \(String(describing: responder))")
    }

    func testInsertPageBreakIsOneUndoStepAndIsSaved() throws {
        let doc = try open("01-plain.docx")
        let editor = try XCTUnwrap(doc.editor)
        let tv = editor.textView!
        XCTAssertEqual(try pdfPages(doc).pageCount, 1)

        let at = (tv.string as NSString).range(of: "A second paragraph").location
        tv.setSelectedRange(NSRange(location: at, length: 0))
        editor.insertDocumentPageBreak(nil)
        XCTAssertEqual(tv.textStorage?.attribute(.libretillaPageBreak, at: at, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(tv.selectedRange().location, at + 2, "the caret starts the next page")
        XCTAssertEqual(try pdfPages(doc).pageCount, 2)

        let saved = try saved(doc)
        XCTAssertTrue(saved.body.plainText.contains("\u{000C}\nA second paragraph"))

        doc.undoManager?.undo()
        XCTAssertNil(tv.textStorage?.attribute(.libretillaPageBreak, at: at, effectiveRange: nil))
        XCTAssertFalse(try self.saved(doc).body.plainText.contains("\u{000C}"))
    }

    // MARK: Page break before

    /// The first line of text on a PDF page (0-based), not counting the page's header.
    func firstLine(of page: Int, in pdf: PDFDocument, header: String? = nil) -> String? {
        pdf.page(at: page)?.string?.split(whereSeparator: \.isNewline).map(String.init).first { $0 != header }
    }

    func testPageBreakBeforeStartsNewPagesInThePDF() throws {
        let pdf = try pdfPages(try open("13-page-break-before.docx"))
        XCTAssertEqual(pdf.pageCount, 4)
        XCTAssertEqual(
            (0..<pdf.pageCount).map { firstLine(of: $0, in: pdf) },
            [
                "Page break before", "Direct: starts page 2.", "Chapter style: starts page 3.",
                "Part style (based on Chapter): starts page 4.",
            ],
            "no blank page before the first paragraph")
        let third = try XCTUnwrap(pdf.page(at: 2)?.string)
        for text in ["Chapter style, turned off directly", "Interlude style", "Direct, turned off with false"] {
            XCTAssertTrue(third.contains(text), "\(text) stays on page 3")
        }
    }

    /// Marks the paragraph holding `text` in the editor as starting a new page.
    func markPageBreakBefore(_ text: String, in doc: LibretillaDocument) throws {
        let storage = try XCTUnwrap(doc.editor?.textView.textStorage)
        let ns = storage.string as NSString
        let found = ns.range(of: text)
        XCTAssertNotEqual(found.location, NSNotFound)
        storage.addAttribute(.libretillaPageBreakBefore, value: true, range: ns.paragraphRange(for: found))
    }

    func testPageBreakBeforeMidPageAddsAPage() throws {
        let doc = try open("01-plain.docx")
        XCTAssertEqual(try pdfPages(doc).pageCount, 1)
        try markPageBreakBefore("Centered paragraph.", in: doc)
        let pdf = try pdfPages(doc)
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertEqual(firstLine(of: 1, in: pdf), "Centered paragraph.")
        XCTAssertFalse(
            pdf.page(at: 0)?.string?.contains("Centered paragraph.") ?? true,
            "the paragraph's text is only on the page it prints on (backlog 25)")
    }

    /// Backlog 26: a style change that turns `w:pageBreakBefore` on or off is printed without reopening.
    func testChangingAParagraphsStyleChangesWhereItsPageStarts() throws {
        let doc = try open("13-page-break-before.docx")
        let editor = try XCTUnwrap(doc.editor)
        let tv = try XCTUnwrap(editor.textView)
        func select(_ text: String) {
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: text).location, length: 0))
        }
        select("Chapter style: starts page 3.")
        editor.applyParagraphStyle(key: "id:Interlude")
        XCTAssertEqual(try pdfPages(doc).pageCount, 3)
        select("Interlude style (based on Chapter")
        editor.applyParagraphStyle(key: "id:Chapter")
        let pdf = try pdfPages(doc)
        XCTAssertEqual(pdf.pageCount, 4)
        XCTAssertTrue(
            firstLine(of: 2, in: pdf)?.hasPrefix("Interlude style") ?? false, "now in Chapter style, it starts page 3")
    }

    /// A paragraph split across two pages: each page's PDF text holds only the lines printed on it.
    func testPDFTextOfEachPageHoldsOnlyItsOwnLines() throws {
        let doc = try open("01-plain.docx")
        let storage = try XCTUnwrap(doc.editor?.textView.textStorage)
        let words = (1...900).map { "w\($0)" }.joined(separator: " ")
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: words + "\n")
        let pdf = try pdfPages(doc)
        XCTAssertGreaterThan(pdf.pageCount, 1)
        var seen: [String: Int] = [:]
        for i in 0..<pdf.pageCount {
            for word in (pdf.page(at: i)?.string ?? "").split(whereSeparator: \.isWhitespace)
            where word.hasPrefix("w") && Int(word.dropFirst()) != nil {
                seen[String(word), default: 0] += 1
            }
        }
        XCTAssertEqual(seen.count, 900)
        XCTAssertEqual(seen.filter { $0.value > 1 }.keys.sorted(), [], "no word is on two pages")
    }

    func testPageBreakBeforeAfterAPageBreakAddsNoBlankPage() throws {
        // "Last page." follows a Word page break, so it already starts page 4.
        let doc = try open("07-header-footer.docx")
        try markPageBreakBefore("Last page.", in: doc)
        let pdf = try pdfPages(doc)
        XCTAssertEqual(pdf.pageCount, 4)
        XCTAssertEqual(firstLine(of: 3, in: pdf, header: "Libretilla fixture — running header"), "Last page.")
    }
}
