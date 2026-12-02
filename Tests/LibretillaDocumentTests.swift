import AppKit
import LibretillaDocx
import XCTest

@testable import Libretilla

@MainActor
final class LibretillaDocumentTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/generated")

    func openDocument(_ fixture: String) throws -> (LibretillaDocument, URL, Data) {
        let data = try Data(contentsOf: Self.fixtures.appendingPathComponent(fixture))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())-\(fixture)")
        try data.write(to: url)
        let doc = try LibretillaDocument(contentsOf: url, ofType: LibretillaDocument.docxType)
        makeWindow(for: doc)
        return (doc, url, data)
    }

    func save(_ doc: LibretillaDocument, to url: URL, _ op: NSDocument.SaveOperationType = .saveToOperation) throws {
        let done = expectation(description: "saved")
        var failure: Error?
        doc.save(to: url, ofType: LibretillaDocument.docxType, for: op) { error in
            failure = error
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        if let failure { throw failure }
    }

    /// NSDocument's scheduled autosave didn't always run (GitHub runners, after Find and Replace ▸ All); the
    /// backstop must get edits to the file anyway.
    func testEditsReachTheFileEvenIfTheScheduledAutosaveNeverRuns() throws {
        LibretillaDocument.suppressesScheduledAutosaveForTesting = true
        defer { LibretillaDocument.suppressesScheduledAutosaveForTesting = false }
        let (doc, url, _) = try openDocument("01-plain.docx")
        let tv = try XCTUnwrap(doc.editor?.textView)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.insertText("Backstop. ", replacementRange: tv.selectedRange())
        // With real typing, AppKit closes the undo group at the end of the event and NSDocument counts the change;
        // a unit test has no events, so count it here.
        doc.updateChangeCount(.changeDone)

        func saved() -> Bool {
            guard let data = try? Data(contentsOf: url), let back = try? OOXMLCodec().read(data) else { return false }
            return back.body.plainText.hasPrefix("Backstop. ")
        }
        let deadline = Date().addingTimeInterval(LibretillaDocument.autosaveBackstopDelay + 6)
        while Date() < deadline, !saved() { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertTrue(saved(), "the edit reached the file")
        XCTAssertFalse(doc.hasUnautosavedChanges)
    }

    /// Types at the start of the text as one counted change (see above: a unit test has no events).
    private func type(_ text: String, in doc: LibretillaDocument) throws {
        let tv = try XCTUnwrap(doc.editor?.textView)
        tv.breakUndoCoalescing()
        tv.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        doc.updateChangeCount(.changeDone)
    }

    private func savedText(_ url: URL) throws -> String {
        try OOXMLCodec().read(Data(contentsOf: url)).body.plainText
    }

    /// `save` returns before AppKit notes which changes the save covers. A change made in between counts as saved, so
    /// it must be in the file (backlog 45).
    func testAnEditMadeJustAfterASaveStartsIsntLost() throws {
        LibretillaDocument.suppressesScheduledAutosaveForTesting = true
        defer { LibretillaDocument.suppressesScheduledAutosaveForTesting = false }
        let (doc, url, _) = try openDocument("08-spanish.docx")
        try type("Uno. ", in: doc)
        let done = expectation(description: "saved")
        doc.save(to: url, ofType: LibretillaDocument.docxType, for: .saveOperation) { error in
            XCTAssertNil(error)
            done.fulfill()
        }
        try type("Dos. ", in: doc)
        wait(for: [done], timeout: 10)
        let saved = try savedText(url)
        XCTAssertTrue(
            doc.hasUnautosavedChanges || saved.hasPrefix("Dos. Uno. "),
            "the document says it's saved, but the file starts with \(saved.prefix(12))")
        doc.close()
    }

    /// File ▸ Duplicate writes the document without going through `save` (backlog 46).
    func testDuplicatingCopiesTheTextAsItIsNow() throws {
        let (doc, url, _) = try openDocument("08-spanish.docx")
        let unsaved = try XCTUnwrap(try doc.duplicate() as? LibretillaDocument)
        XCTAssertTrue(try XCTUnwrap(unsaved.editor?.textView.string).hasPrefix("Libretilla de español"))
        unsaved.close()

        try type("Uno. ", in: doc)
        try save(doc, to: url, .saveOperation)
        try type("Dos. ", in: doc)
        let copy = try XCTUnwrap(try doc.duplicate() as? LibretillaDocument)
        XCTAssertTrue(try XCTUnwrap(copy.editor?.textView.string).hasPrefix("Dos. Uno. "))
        copy.close()
        doc.close()
    }

    func testAutosavesInPlace() {
        XCTAssertTrue(LibretillaDocument.autosavesInPlace)
    }

    func testOpeningShowsTextWithoutMarkingTheDocumentEdited() throws {
        let (doc, _, _) = try openDocument("08-spanish.docx")
        let text = try XCTUnwrap(doc.editor?.textView.string)
        XCTAssertTrue(text.contains("¿Qué tal? ¡Muy bien!"))
        XCTAssertFalse(doc.isDocumentEdited)
        XCTAssertEqual(doc.saveState, .saved)
        XCTAssertTrue(doc.editor?.textView.isEditable ?? false)
    }

    func testSaveWritesEditsAndKeepsEveryOtherPart() throws {
        let (doc, _, original) = try openDocument("10-word-features.docx")
        let tv = try XCTUnwrap(doc.editor?.textView)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.insertText("Edited in Libretilla. ", replacementRange: tv.selectedRange())
        // The edit registers with the document's undo manager; NSDocument counts it as a change when the
        // event loop closes the undo group (covered end to end by PersistenceUITests).
        XCTAssertTrue(tv.undoManager === doc.undoManager)
        XCTAssertTrue(doc.undoManager?.canUndo ?? false)

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).docx")
        try save(doc, to: out)
        let written = try Data(contentsOf: out)
        let back = try OOXMLCodec().read(written)
        XCTAssertTrue(back.body.plainText.hasPrefix("Edited in Libretilla. Word-only features"))

        let before = try OPCPackage(data: original)
        let after = try OPCPackage(data: written)
        XCTAssertEqual(after.partNames, before.partNames)
        for part in before.parts where part.name != "word/document.xml" {
            XCTAssertEqual(after[part.name], part.data, "\(part.name) changed")
        }
        // Only the edited paragraph differs inside document.xml.
        let originalBody = try OOXMLCodec().read(original).body
        let changed = zip(originalBody.blocks, back.body.blocks).filter { $0.serialized() != $1.serialized() }
        XCTAssertEqual(changed.count, 1)
    }

    func testNewDocumentStartsFromTheBlankTemplateAndSaves() throws {
        let doc = LibretillaDocument()
        makeWindow(for: doc)
        let tv = try XCTUnwrap(doc.editor?.textView)
        tv.insertText("Hola, Libretilla", replacementRange: NSRange(location: 0, length: 0))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).docx")
        try save(doc, to: out)
        let back = try OOXMLCodec().read(try Data(contentsOf: out))
        XCTAssertEqual(back.body.plainText, "Hola, Libretilla")
    }

    func testDocumentWindowHasAUsableSize() throws {
        let doc = LibretillaDocument()
        makeWindow(for: doc)
        let window = try XCTUnwrap(doc.windowControllers.first?.window)
        XCTAssertGreaterThanOrEqual(window.contentLayoutRect.width, 480)
        XCTAssertGreaterThanOrEqual(window.contentLayoutRect.height, 320)
    }

    func testEditorUsesPageWidthColumn() {
        let editor = EditorViewController()
        editor.loadView()
        // The text view is the page's text column; the canvas draws the page and its margins.
        XCTAssertEqual(editor.textView.frame.width, PageSetup.fallback.textWidth)
        XCTAssertEqual(editor.textView.textContainerInset.width, 0)
        XCTAssertEqual(editor.textView.textContainer?.lineFragmentPadding, 0)
        XCTAssertTrue(editor.textView.allowsUndo)
    }

    func testOpaqueContentIsEditedWholeOrNotAtAll() throws {
        let text = NSMutableAttributedString(string: "Go to ")
        let link = NSAttributedString(string: "example", attributes: [.libretillaOpaque: NSObject()])
        text.append(link)
        text.append(NSAttributedString(string: " now"))
        let allowed = EditorViewController.editIsAllowed
        XCTAssertTrue(allowed(NSRange(location: 6, length: 0), text), "typing right before the link")
        XCTAssertTrue(allowed(NSRange(location: 13, length: 0), text), "typing right after the link")
        XCTAssertFalse(allowed(NSRange(location: 9, length: 0), text), "typing inside the link")
        XCTAssertFalse(allowed(NSRange(location: 12, length: 2), text), "deleting part of the link")
        XCTAssertTrue(allowed(NSRange(location: 6, length: 7), text), "deleting the whole link")
        XCTAssertTrue(allowed(NSRange(location: 0, length: 3), text), "editing plain text")
    }

    /// The window is titled with the document's name as soon as it's made (AppKit's document setter reads the
    /// window controller's `document`).
    func testWindowIsTitledWithTheDocumentsName() throws {
        let (doc, _, _) = try openDocument("01-plain.docx")
        let window = try XCTUnwrap(doc.windowControllers.first?.window)
        XCTAssertEqual(window.title, doc.displayName)
        XCTAssertFalse(window.title.isEmpty)
    }
}

final class OriginalsStoreTests: XCTestCase {
    func testKeepsOneCopyPerContentAndPrunesOldOnes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("originals-\(UUID())")
        let store = OriginalsStore(directory: dir)
        let file = URL(fileURLWithPath: "/tmp/Report.docx")
        let old = Date(timeIntervalSinceNow: -40 * 24 * 3600)
        try store.keepOriginal(Data("v1".utf8), of: file, now: old)
        try store.keepOriginal(Data("v1".utf8), of: file)  // identical: not kept twice
        try store.keepOriginal(Data("v2".utf8), of: file)
        XCTAssertEqual(store.entries().count, 2)
        let (latest, url) = try XCTUnwrap(store.latestOriginal(of: file))
        XCTAssertEqual(try Data(contentsOf: url), Data("v2".utf8))
        XCTAssertEqual(latest.originalPath, file.path)

        store.prune()
        XCTAssertEqual(store.entries().count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)  // file + index
    }

}

extension XCTestCase {
    /// Makes `doc`'s window, and closes the document when the test ends: a document left open goes when the test
    /// does, but its window stays, and redrawing or validating it touched freed objects (backlog 36).
    @MainActor func makeWindow(for doc: LibretillaDocument) {
        doc.makeWindowControllers()
        addTeardownBlock { @MainActor in doc.close() }
    }
}
