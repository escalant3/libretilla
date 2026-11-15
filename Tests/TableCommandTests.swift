import AppKit
import LibretillaDocx
import XCTest

@testable import Libretilla

/// Tables (ADR 0006) through the real editor, undo and save path.
@MainActor
final class TableCommandTests: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/generated")

    var scratch: URL!
    var doc: LibretillaDocument!
    var editor: EditorViewController { doc.editor! }
    var tv: LibretillaTextView { editor.textView }

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("libretilla-tables-\(UUID())")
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

    func saved() throws -> DocxDocument {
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

    func tables(_ doc: DocxDocument) -> [TableModel] {
        doc.body.blocks.compactMap {
            if case .opaque(let o) = $0, o.kind == "w:tbl" { TableModel(xml: o.xml) } else { nil }
        }
    }

    var firstRow: Int { (tv.string as NSString).range(of: "\u{FFFC}").location }

    func testEditingCellsIsSavedAndUndoable() throws {
        try open("04-tables.docx")
        let found = try XCTUnwrap(editor.table(at: firstRow))
        XCTAssertEqual(found.row, 0)
        let model = try XCTUnwrap(TableModel(xml: found.box.block.xml))
        editor.replaceTable(found.range, box: found.box, with: model.replacingTexts([.init(row: 2, cell: 2): "Juicy"]))
        XCTAssertEqual(try tables(saved()).first?.rows[2].cells[2].text, "Juicy")
        XCTAssertTrue(try saved().body.plainText.contains("After the tables."))

        doc.undoManager?.undo()
        XCTAssertEqual(try tables(saved()).first?.rows[2].cells[2].text, "Ripe")
        XCTAssertEqual(try tables(saved()).count, 2)
    }

    /// The width the first table is drawn at (its first row's attachment).
    var firstTableWidth: CGFloat? {
        (tv.textStorage?.attribute(.attachment, at: firstRow, effectiveRange: nil) as? NSTextAttachment)?.bounds.width
    }

    /// Backlog 20: a page setup change refits tables at once, without editing the document.
    func testTablesFollowAPageSetupChange() throws {
        try open("04-tables.docx")
        let wide = try XCTUnwrap(firstTableWidth)
        func tableXML() throws -> [Data] {
            try saved().body.blocks.compactMap { if case .opaque(let o) = $0, o.kind == "w:tbl" { o.xml } else { nil } }
        }
        let before = try tableXML()
        var setup = doc.pageSetup
        setup.left += 4 * 1440  // 4″ more margin: the column is narrower than the table
        doc.setPageSetup(setup)
        let narrow = try XCTUnwrap(firstTableWidth)
        XCTAssertLessThan(narrow, wide)
        XCTAssertEqual(narrow, setup.textWidth, accuracy: 0.5, "scaled to the new text column")
        XCTAssertNotNil(editor.table(at: firstRow), "still a table")
        XCTAssertEqual(try tableXML(), before, "display only")

        doc.undoManager?.undo()
        XCTAssertEqual(try XCTUnwrap(firstTableWidth), wide, accuracy: 0.5)
        XCTAssertEqual(try tableXML(), before)
    }

    /// Backlog 20: undo and redo across a page setup change keep tables drawn for the current text width.
    func testUndoAcrossAPageSetupChangeKeepsTablesFitted() throws {
        try open("04-tables.docx")
        let wide = try XCTUnwrap(firstTableWidth)
        // An edit at the old width: the table, then text before it.
        let found = try XCTUnwrap(editor.table(at: firstRow))
        let model = try XCTUnwrap(TableModel(xml: found.box.block.xml))
        editor.replaceTable(found.range, box: found.box, with: model.replacingTexts([.init(row: 2, cell: 2): "Juicy"]))
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.insertText("Typed. ", replacementRange: tv.selectedRange())
        tv.breakUndoCoalescing()
        var setup = doc.pageSetup
        setup.left += 4 * 1440
        doc.setPageSetup(setup)
        let narrow = try XCTUnwrap(firstTableWidth)
        XCTAssertLessThan(narrow, wide)
        doc.undoManager?.undo()
        XCTAssertEqual(try XCTUnwrap(firstTableWidth), wide, accuracy: 0.5, "page setup undone")
        doc.undoManager?.redo()
        XCTAssertEqual(try XCTUnwrap(firstTableWidth), narrow, accuracy: 0.5, "page setup redone")

        // Text bringing back the table drawn for another width (as an undo could) is refitted.
        let stale = try XCTUnwrap(editor.table(at: firstRow))
        let old = try XCTUnwrap(editor.bridge.forCell(width: wide).tableText(stale.box.block, leadingBlocks: []))
        let storage = try XCTUnwrap(tv.textStorage)
        storage.beginEditing()
        storage.replaceCharacters(
            in: NSRange(location: stale.range.location, length: stale.range.length + 1), with: old)
        storage.endEditing()
        XCTAssertEqual(try XCTUnwrap(firstTableWidth), wide, accuracy: 0.5)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(try XCTUnwrap(firstTableWidth), narrow, accuracy: 0.5, "refitted")
    }

    func testTypingInsideATableIsRefused() throws {
        try open("04-tables.docx")
        let before = tv.string
        let between = firstRow + 1  // after the first row's character, before the line break inside the table
        XCTAssertFalse(tv.shouldChangeText(in: NSRange(location: between, length: 0), replacementString: "x"))
        XCTAssertEqual(tv.string, before)
    }

    func testInsertTableMakesATableGridTable() throws {
        doc = LibretillaDocument()
        makeWindow(for: doc)
        tv.insertText("Before", replacementRange: NSRange(location: 0, length: 0))
        editor.insertTable(rows: 2, columns: 3)
        let saved = try saved()
        let table = try XCTUnwrap(tables(saved).first)
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.columns.count, 3)
        XCTAssertEqual(table.columns.reduce(0, +), Double(PageSetup.a4.textWidth), accuracy: 0.5)
        XCTAssertEqual(table.properties.styleId, saved.styles.styleId(named: "Table Grid", type: "table"))
        XCTAssertNotNil(table.properties.styleId)
        // "Before" stays its own paragraph, and a paragraph follows the table (Word needs one).
        XCTAssertTrue(saved.body.plainText.hasPrefix("Before\n"))
        guard
            case .paragraph = saved.body.blocks.last(where: {
                if case .opaque(let o) = $0 { !o.isSectionProperties } else { true }
            })
        else {
            return XCTFail("the body must end with a paragraph")
        }
    }

    func testTheEditorSheetCommitsItsFields() throws {
        try open("04-tables.docx")
        let found = try XCTUnwrap(editor.table(at: firstRow))
        let sheet = try XCTUnwrap(TableEditorSheet(xml: found.box.block.xml, row: 1))
        var result: Data?
        sheet.onDone = { result = $0 }
        sheet.texts[.init(row: 1, cell: 0)] = "Green apples"
        sheet.addRow()
        sheet.done()
        let model = try XCTUnwrap(result.flatMap(TableModel.init(xml:)))
        XCTAssertEqual(model.rows[1].cells[0].text, "Green apples")
        XCTAssertEqual(model.rows.count, 8)
    }

    // MARK: Typing into cells (backlog 15)

    /// Starts typing in cell (row, cell) of the first table, with its text selected.
    func editCell(_ row: Int, _ cell: Int) throws -> NSTextView {
        XCTAssertTrue(editor.beginCellEditing(tableLocation: firstRow, position: .init(row: row, cell: cell)))
        let cellView = try XCTUnwrap(editor.cellEditor?.textView)
        XCTAssertTrue(cellView.superview === tv, "laid over the page")
        return cellView
    }

    func cellText(_ row: Int, _ cell: Int) throws -> String? { try tables(saved()).first?.rows[row].cells[cell].text }

    func testTypingIntoACellIsSavedAtOnceAndUndoneAsOneStep() throws {
        try open("04-tables.docx")
        let cell = try editCell(1, 2)
        XCTAssertEqual(cell.string, "Green\n")
        cell.setSelectedRange(NSRange(location: 5, length: 0))
        cell.insertText(" and crisp", replacementRange: cell.selectedRange())
        XCTAssertEqual(try cellText(1, 2), "Green and crisp", "a save while typing has it")
        XCTAssertTrue(doc.isDocumentEdited)
        XCTAssertEqual(try cellText(1, 1), "3", "other cells untouched")

        cell.undoManager?.undo()
        XCTAssertEqual(cell.string, "Green\n", "undo inside the cell while typing")
        XCTAssertEqual(try cellText(1, 2), "Green")
        cell.undoManager?.redo()
        XCTAssertEqual(cell.string, "Green and crisp\n")

        editor.endCellEditing()
        XCTAssertNil(editor.cellEditor)
        XCTAssertNil(cell.superview)
        XCTAssertEqual(try cellText(1, 2), "Green and crisp")
        XCTAssertEqual(doc.undoManager?.undoActionName, "Typing")
        doc.undoManager?.undo()
        XCTAssertEqual(try cellText(1, 2), "Green", "one step for the whole table")
        doc.undoManager?.redo()
        XCTAssertEqual(try cellText(1, 2), "Green and crisp")
    }

    func testFormattingCommandsActOnTheCell() throws {
        try open("04-tables.docx")
        let cell = try editCell(2, 0)  // "Pears"
        cell.setSelectedRange(NSRange(location: 0, length: 5))
        XCTAssertFalse(editor.currentFormat.bold)
        editor.toggleBold(nil)
        XCTAssertTrue(editor.currentFormat.bold, "the format bar shows the cell's")
        editor.endCellEditing()
        let xml = String(decoding: try XCTUnwrap(try tables(saved()).first?.xml), as: UTF8.self)
        XCTAssertTrue(xml.contains("<w:b/></w:rPr><w:t>Pears</w:t>"), xml)
        XCTAssertFalse(tv.textStorage?.string.contains("Pears") ?? true, "the body text is untouched")
    }

    func testTabMovesBetweenCellsAndLeavesAfterTheLast() throws {
        try open("04-tables.docx")
        let first = try editCell(0, 2)  // "Notes"
        XCTAssertTrue(first.delegate?.textView?(first, doCommandBy: #selector(NSResponder.insertTab(_:))) ?? false)
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 1, cell: 0))
        XCTAssertEqual(editor.cellEditor?.textView.string, "Apples\n")
        _ = first.delegate?.textView?(first, doCommandBy: #selector(NSResponder.insertBacktab(_:)))
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 0, cell: 2))
        // The last cell that can be typed into ("d"), then out of the table.
        editor.endCellEditing()
        let last = try editCell(6, 2)
        _ = last.delegate?.textView?(last, doCommandBy: #selector(NSResponder.insertTab(_:)))
        XCTAssertNil(editor.cellEditor)
        XCTAssertGreaterThan(tv.selectedRange().location, firstRow + 12, "the caret after the table")
    }

    func command(_ view: NSTextView, _ selector: Selector) -> Bool {
        view.delegate?.textView?(view, doCommandBy: selector) ?? false
    }

    func testArrowsMoveBetweenRowsAndOutOfTheTable() throws {
        try open("04-tables.docx")
        let cell = try editCell(1, 2)  // "Green"
        cell.setSelectedRange(NSRange(location: 2, length: 0))
        XCTAssertTrue(command(cell, #selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 0, cell: 2), "the cell above")
        XCTAssertEqual(editor.cellEditor?.textView.selectedRange().length, 0)
        XCTAssertTrue(command(cell, #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(command(cell, #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 2, cell: 2), "two cells down")

        editor.endCellEditing()
        let top = try editCell(0, 0)
        XCTAssertTrue(command(top, #selector(NSResponder.moveUp(_:))))
        XCTAssertNil(editor.cellEditor, "above the first row: out of the table")
        XCTAssertEqual(tv.selectedRange().location, firstRow - 1, "at the end of the paragraph before it")

        let bottom = try editCell(6, 2)
        XCTAssertTrue(command(bottom, #selector(NSResponder.moveDown(_:))))
        XCTAssertNil(editor.cellEditor)
        XCTAssertGreaterThan(tv.selectedRange().location, firstRow + 12, "below the last row: after the table")
    }

    func testDownArrowFromTheParagraphAboveEntersTheTable() throws {
        try open("04-tables.docx")
        tv.setSelectedRange(NSRange(location: firstRow - 1, length: 0))
        XCTAssertTrue(command(tv, #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(editor.cellEditor?.position.row, 0, "the first row's cell under the caret")
        editor.endCellEditing()
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(command(tv, #selector(NSResponder.moveUp(_:))))
        XCTAssertNil(editor.cellEditor, "an ordinary move elsewhere")
    }

    func testAClickInACellStartsTyping() throws {
        try open("04-tables.docx")
        let row = try XCTUnwrap(editor.pictureFrame(at: firstRow + 2))  // "Apples" row
        let model = try XCTUnwrap(editor.table(at: firstRow).flatMap { TableModel(xml: $0.box.block.xml) })
        let cell = try XCTUnwrap(editor.bridge.cellGeometry(of: model)[1].first { $0.position.cell == 2 })
        let point = NSPoint(x: row.minX + cell.textFrame.midX, y: row.minY + cell.textFrame.midY)
        XCTAssertTrue(editor.textView(tv, clickedAt: point))
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 1, cell: 2))
        // Links, pictures and page breaks can't go in a cell.
        let link = NSMenuItem(title: "Link", action: #selector(EditorViewController.editLink(_:)), keyEquivalent: "")
        XCTAssertFalse(editor.validateMenuItem(link))
        editor.endCellEditing()
        XCTAssertFalse(editor.textView(tv, clickedAt: NSPoint(x: 5, y: 5)), "not in a table")
    }

    /// Backlog 21: a cell holding a nested table is typed into around it; the nested table is kept whole.
    func testTypingNextToANestedTable() throws {
        try open("04-tables.docx")
        let ns = tv.string as NSString
        let after = ns.range(of: "A nested table:")
        let outer = ns.range(
            of: "\u{FFFC}", range: NSRange(location: NSMaxRange(after), length: ns.length - NSMaxRange(after)))
        XCTAssertTrue(editor.beginCellEditing(tableLocation: outer.location, position: .init(row: 0, cell: 1)))
        let cell = try XCTUnwrap(editor.cellEditor?.textView)
        XCTAssertNotNil(cell.textStorage?.attribute(.libretillaBlock, at: 0, effectiveRange: nil), "the inner table")
        let snapshotRect = cell.frame.insetBy(dx: -150, dy: -10)
        cell.setSelectedRange(NSRange(location: (cell.string as NSString).length - 1, length: 0))
        cell.insertText("Below", replacementRange: cell.selectedRange())
        let rep = try XCTUnwrap(tv.bitmapImageRepForCachingDisplay(in: snapshotRect.union(cell.frame)))
        tv.cacheDisplay(in: snapshotRect.union(cell.frame), to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nested-cell.png"))
        editor.endCellEditing()
        let saved = try XCTUnwrap(tables(saved()).last)
        guard case .table(let inner) = saved.rows[0].cells[1].contents.first else {
            return XCTFail("the nested table stays")
        }
        XCTAssertEqual(inner.rows[0].cells.map(\.text), ["in-1", "in-2"])
        XCTAssertEqual(saved.rows[0].cells[1].paragraphs.last?.text, "Below")
    }

    // MARK: Find in cells (backlog 16)

    /// The find bar's string, and the range of `s` in it.
    func searched(_ s: String) throws -> NSRange {
        let all = editor.documentFinder.segments.map(\.string).joined()
        let r = (all as NSString).range(of: s)
        XCTAssertNotEqual(r.location, NSNotFound, "\(s) in \(all)")
        return r
    }

    func testFindSeesCellTextOneCellAtATime() throws {
        try open("04-tables.docx")
        let finder = editor.documentFinder
        let green = try searched("Green")
        XCTAssertEqual(
            finder.place(of: green),
            .cell(tableLocation: firstRow, position: .init(row: 1, cell: 2), range: NSRange(location: 0, length: 5)))
        XCTAssertEqual(
            finder.range(
                of: .cell(
                    tableLocation: firstRow, position: .init(row: 1, cell: 2), range: NSRange(location: 0, length: 5))),
            green)
        let all = finder.segments.map(\.string).joined() as NSString
        XCTAssertNotEqual(all.range(of: "Apples").location, NSNotFound, "the cells' text in place of row pictures")
        // Each segment ends a search: no match runs from one cell into the next.
        var range = NSRange()
        var boundary: ObjCBool = false
        _ = finder.string(at: green.location, effectiveRange: &range, endsWithSearchBoundary: &boundary)
        XCTAssertEqual(range.location, green.location)
        XCTAssertTrue(boundary.boolValue)
        // Body text still maps to itself.
        let bodyText = (tv.string as NSString).range(of: "A nested table:")
        let inSearch = try searched("A nested table:")
        XCTAssertEqual(finder.place(of: inSearch), .body(bodyText))
        XCTAssertEqual(finder.stringLength, all.length)
        // The Find menu goes to this find bar, from the page and from a cell.
        let findItem = NSMenuItem(
            title: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
        findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        XCTAssertTrue(tv.validateUserInterfaceItem(findItem))
        let cell = try editCell(1, 2)
        XCTAssertTrue(cell.validateUserInterfaceItem(findItem))
        editor.endCellEditing()
    }

    func testSelectingAMatchInACellOpensItAndKeepsTheFindBarsKeyboard() throws {
        try open("04-tables.docx")
        let finder = editor.documentFinder
        let pears = try searched("Pears")
        finder.selectedRanges = [NSValue(range: pears)]
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 2, cell: 0))
        XCTAssertEqual(editor.cellEditor?.textView.selectedRange(), NSRange(location: 0, length: 5))
        XCTAssertNotEqual(tv.window?.firstResponder, editor.cellEditor?.textView, "the cell doesn't take the keyboard")
        XCTAssertEqual(finder.firstSelectedRange, pears)
        // The next match in the same table moves the cell editor.
        let green = try searched("Green")
        finder.selectedRanges = [NSValue(range: green)]
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 1, cell: 2))
        XCTAssertFalse(finder.rects(forCharacterRange: green)?.isEmpty ?? true, "the match's rectangle")
        let rect = try XCTUnwrap(finder.rects(forCharacterRange: green)?.first?.rectValue)
        let row = try XCTUnwrap(editor.pictureFrame(at: firstRow + 2))
        XCTAssertTrue(row.contains(CGPoint(x: rect.midX, y: rect.midY)), "in its row: \(rect) \(row)")
        // A match in the body closes the cell.
        let body = try searched("A nested table:")
        finder.selectedRanges = [NSValue(range: body)]
        XCTAssertNil(editor.cellEditor)
        XCTAssertEqual(tv.selectedRange(), (tv.string as NSString).range(of: "A nested table:"))
        // Moving the caret in the page closes a cell the find bar opened.
        finder.selectedRanges = [NSValue(range: green)]
        XCTAssertNotNil(editor.cellEditor)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(editor.cellEditor)
        XCTAssertEqual(tv.selectedRange().location, 0)
    }

    func testReplacingInCellsAndBody() throws {
        try open("04-tables.docx")
        let finder = editor.documentFinder
        // As Replace All does: the later match first.
        let green = try searched("Green")
        let pears = try searched("Pears")
        finder.replaceCharacters(in: pears, with: "Plums")
        finder.replaceCharacters(in: green, with: "Red")
        finder.didReplaceCharacters()
        XCTAssertNil(editor.cellEditor)
        XCTAssertEqual(try cellText(1, 2), "Red")
        XCTAssertEqual(try cellText(2, 0), "Plums")
        doc.undoManager?.undo()
        XCTAssertEqual(try cellText(1, 2), "Green", "one step for the table")
        XCTAssertEqual(try cellText(2, 0), "Pears")

        let body = try searched("A nested table:")
        finder.replaceCharacters(in: body, with: "An inner table:")
        finder.didReplaceCharacters()
        XCTAssertTrue(tv.string.contains("An inner table:"))
        XCTAssertTrue(try searched("An inner table:").length > 0, "the searched string follows the change")
    }

    /// The real find bar, through `NSTextFinder`: Replace All reaches body and cells.
    func testFindBarFindsAndReplacesInCells() throws {
        let findPasteboard = NSPasteboard(name: .find)
        let previous = findPasteboard.string(forType: .string)
        defer {
            findPasteboard.clearContents()
            if let previous { findPasteboard.setString(previous, forType: .string) }
        }
        func spin() { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        try open("04-tables.docx")
        let finder = editor.documentFinder.finder
        // The find bar works in a window on screen; it takes its search string from the find pasteboard.
        tv.window?.orderFront(nil)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        findPasteboard.clearContents()
        findPasteboard.setString("Pears", forType: .string)
        finder.performAction(.showFindInterface)
        spin()
        // With incremental search, Find Next shows the match (the search ends selecting it, below).
        finder.performAction(.nextMatch)
        spin()
        let pears = try searched("Pears")
        editor.documentFinder.selectedRanges = [NSValue(range: pears)]
        XCTAssertEqual(editor.cellEditor?.position, .init(row: 2, cell: 0), "the match opens its cell")

        findPasteboard.clearContents()
        findPasteboard.setString("e", forType: .string)
        finder.performAction(.showReplaceInterface)
        spin()
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let bar = try XCTUnwrap(finder.findBarContainer?.findBarView, "the find bar is shown")
        let fields = views(bar).compactMap { $0 as? NSTextField }
        XCTAssertEqual(fields.first { $0 is NSSearchField }?.stringValue, "e")
        let replace = try XCTUnwrap(fields.first { !($0 is NSSearchField) && $0.isEditable }, "the replace field")
        replace.stringValue = "E"
        replace.sendAction(replace.action, to: replace.target)
        finder.performAction(.replaceAll)
        spin()
        editor.endCellEditing()
        XCTAssertEqual(try cellText(1, 2), "GrEEn")
        XCTAssertEqual(try cellText(2, 0), "PEars")
        XCTAssertFalse(tv.string.contains("table"), "the body too")
        finder.performAction(.hideFindInterface)
    }

    /// Find (⌘F) while typing in a cell: the find bar takes the keyboard and the cell stays open.
    func testOpeningTheFindBarFromACellKeepsItOpen() throws {
        try open("04-tables.docx")
        tv.window?.orderFront(nil)
        let cell = try editCell(1, 2)
        XCTAssertTrue(tv.window?.makeFirstResponder(cell) ?? false)
        let find = NSMenuItem(
            title: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
        find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        cell.performFindPanelAction(find)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let responder = try XCTUnwrap(tv.window?.firstResponder)
        XCTAssertTrue(editor.documentFinder.isInFindBar(responder), "the find bar has the keyboard: \(responder)")
        XCTAssertNotNil(editor.cellEditor, "the cell stays open")
        editor.documentFinder.finder.performAction(.hideFindInterface)
    }
}
