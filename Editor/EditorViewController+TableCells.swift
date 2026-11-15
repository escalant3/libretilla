import AppKit
import LibretillaDocx

/// Typing into table cells (backlog 15, ADR 0008): a click in a cell opens `TableCellEditor` over it.
extension EditorViewController {
    /// The cell under `point` (text view coordinates), if a table is there and the cell can be typed into: the
    /// table's start and the cell.
    func tableCell(at point: NSPoint) -> (tableLocation: Int, position: TableModel.CellPosition)? {
        guard let storage = textView.textStorage else { return nil }
        let index = textView.characterIndexForInsertion(at: point)
        for at in [index, index - 1] where at >= 0 && at < storage.length {
            guard let row = storage.attribute(.libretillaTableRow, at: at, effectiveRange: nil) as? Int,
                let found = table(at: at), let frame = pictureFrame(at: at), frame.contains(point),
                let model = TableModel(xml: found.box.block.xml)
            else { continue }
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            guard
                let cell = bridge.cellGeometry(of: model)[row].first(where: { $0.frame.contains(local) }),
                model.canEditInPlace(cell.position)
            else { return nil }
            return (found.range.location, cell.position)
        }
        return nil
    }

    /// Opens the cell under `point` for typing, with the caret where it was clicked. False if there's no such cell.
    @discardableResult
    func beginCellEditing(at point: NSPoint) -> Bool {
        guard textView.isEditable, let (location, position) = tableCell(at: point) else { return false }
        return beginCellEditing(tableLocation: location, position: position, caretAt: point)
    }

    /// Opens cell `position` without taking the keyboard (the find bar keeps it), or shows it in the cell editor
    /// already open on its table.
    func showCell(tableLocation: Int, position: TableModel.CellPosition) -> TableCellEditor? {
        if let current = cellEditor, current.tableLocation == tableLocation {
            if current.position != position { current.show(position) }
            return current
        }
        guard beginCellEditing(tableLocation: tableLocation, position: position, focus: false) else { return nil }
        return cellEditor
    }

    @discardableResult
    func beginCellEditing(
        tableLocation: Int, position: TableModel.CellPosition, caretAt point: NSPoint? = nil, focus: Bool = true
    ) -> Bool {
        if let current = cellEditor {
            guard current.tableLocation != tableLocation else {
                return false
            }
            endCellEditing()
        }
        guard textView.isEditable,
            let editor = TableCellEditor(editor: self, tableLocation: tableLocation, position: position)
        else { return false }
        cellEditor = editor
        textView.addSubview(editor.textView)
        editor.place()
        if focus { view.window?.makeFirstResponder(editor.textView) }
        if let point {
            let local = editor.textView.convert(point, from: textView)
            editor.textView.setSelectedRange(
                NSRange(location: editor.textView.characterIndexForInsertion(at: local), length: 0))
        }
        scheduleSelectionUpdate()
        return true
    }

    /// Up and Down arrows onto a table row open the cell under the caret (backlog 15). False if not handled.
    func moveIntoTable(up: Bool) -> Bool {
        guard textView.isEditable, cellEditor == nil, let storage = textView.textStorage else { return false }
        let x = textView.caretRect(at: textView.selectedRange().location)?.midX
        if up { textView.moveUp(nil) } else { textView.moveDown(nil) }
        let location = textView.selectedRange().location
        let row = [location, location - 1].first { at in
            at >= 0 && at < storage.length
                && (storage.string as NSString).character(at: at) == 0xFFFC
                && storage.attribute(.libretillaTableRow, at: at, effectiveRange: nil) != nil
        }
        if let row, let frame = pictureFrame(at: row) {
            // The first line of a row entered from above, the last of one entered from below.
            let point = NSPoint(
                x: min(max(x ?? frame.minX, frame.minX + 1), frame.maxX - 1), y: up ? frame.maxY - 1 : frame.minY + 1)
            beginCellEditing(at: point)
        }
        return true
    }

    /// Leaves the cell being typed in: its table's changes become one undoable step. The caret goes to the table's
    /// start, after it (`caretAfterTable`), or to the end of the paragraph before it (`caretBeforeTable`).
    /// `keepingCaret`: the caret stays where it is.
    func endCellEditing(caretAfterTable: Bool = false, caretBeforeTable: Bool = false, keepingCaret: Bool = false) {
        guard let editor = cellEditor else { return }
        cellEditor = nil
        // The keyboard comes back to the page only from the cell (not from the find bar).
        let hadKeyboard = view.window?.firstResponder === editor.textView
        editor.textView.removeFromSuperview()
        editor.finish()
        if !keepingCaret, let found = table(at: editor.tableLocation) {
            let caret =
                if caretAfterTable {
                    min(NSMaxRange(found.range) + 1, textView.string.utf16.count)
                } else if caretBeforeTable {
                    max(0, found.range.location - 1)
                } else {
                    found.range.location
                }
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
        if hadKeyboard || !keepingCaret { view.window?.makeFirstResponder(textView) }
        scheduleSelectionUpdate()
    }

    /// Shows the table at `location` as `xml` (or as `text`), without an undo step: the cell editor's live changes.
    func showTable(_ xml: Data, at location: Int, text: NSAttributedString? = nil) {
        guard let storage = textView.textStorage, let found = table(at: location) else { return }
        let replacement: NSAttributedString
        if let text {
            replacement = text
        } else {
            guard let block = OpaqueBlock(xml: xml, leadingTrivia: found.box.block.leadingTrivia),
                let table = bridge.tableText(block, leadingBlocks: found.box.leadingBlocks)
            else { return }
            replacement = table
        }
        let whole = TableCellEditor.wholeRange(found.range, in: storage)
        retireAttachments(in: whole)
        isShowingTable = true
        defer { isShowingTable = false }
        withoutReconciling {
            storage.beginEditing()
            storage.replaceCharacters(in: whole, with: replacement)
            storage.endEditing()
        }
    }
}

extension NSTextView {
    /// The caret's rectangle at `index`, in view coordinates (TextKit 2; no window needed).
    func caretRect(at index: Int) -> CGRect? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
            let location = content.location(content.documentRange.location, offsetBy: index)
        else { return nil }
        var rect: CGRect?
        layout.ensureLayout(for: NSTextRange(location: location))
        layout.enumerateTextSegments(
            in: NSTextRange(location: location), type: .standard, options: [.rangeNotRequired]
        ) { _, frame, _, _ in
            rect = frame
            return false
        }
        let origin = textContainerOrigin
        return rect?.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The rectangles of the text in `range`, in view coordinates (TextKit 2).
    func textRects(for range: NSRange) -> [CGRect] {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
            let start = content.location(content.documentRange.location, offsetBy: range.location),
            let end = content.location(start, offsetBy: range.length),
            let textRange = NSTextRange(location: start, end: end)
        else { return [] }
        var rects: [CGRect] = []
        layout.ensureLayout(for: textRange)
        layout.enumerateTextSegments(in: textRange, type: .standard, options: [.rangeNotRequired]) { _, frame, _, _ in
            rects.append(frame)
            return true
        }
        let origin = textContainerOrigin
        return rects.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }
}
