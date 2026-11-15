import AppKit
import LibretillaDocx

/// Typing into a table cell (backlog 15, ADR 0008). Tables are drawn as row pictures (ADR 0006), so a cell is edited
/// in a text view laid exactly over it, holding the cell's paragraphs with their Word formatting. Each change is
/// written into the table's XML at once (so the page and every save show it); leaving the table makes it one
/// undoable "Typing" step. While typing, Undo works inside the cell.
@MainActor
final class TableCellEditor: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate,
    @preconcurrency NSTextContentStorageDelegate
{
    let textView: CellTextView
    /// The table: where it starts in the editor's text, its XML when editing began and now.
    let tableLocation: Int
    let originalXML: Data
    let originalText: NSAttributedString
    private(set) var xml: Data
    private(set) var position: TableModel.CellPosition
    /// The cell's paragraphs as loaded (the base its edits are written against).
    private var body: DocumentBody
    private let undo = UndoManager()
    private weak var editor: EditorViewController?
    /// Whether the document was marked edited for this table's changes (balanced when they become one step).
    private var markedEdited = false
    /// Moving between cells ends one cell's editing without ending the table's.
    private var switching = false
    /// While a cell loads, its storage changes aren't edits.
    private var loading = false

    init?(editor: EditorViewController, tableLocation: Int, position: TableModel.CellPosition) {
        guard let storage = editor.textView.textStorage, let found = editor.table(at: tableLocation),
            let model = TableModel(xml: found.box.block.xml), let body = model.cellBody(position)
        else { return nil }
        self.editor = editor
        self.tableLocation = found.range.location
        originalXML = found.box.block.xml
        xml = originalXML
        originalText = storage.attributedSubstring(from: Self.wholeRange(found.range, in: storage))
        self.position = position
        self.body = body
        textView = CellTextView(usingTextLayoutManager: true)
        super.init()
        textView.cellEditor = self
        textView.documentFinder = editor.documentFinder
        textView.textLayoutManager?.delegate = ListMarkerLayout.shared
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isContinuousSpellCheckingEnabled = editor.textView.isContinuousSpellCheckingEnabled
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        // The editor keeps the cell's size (the row grows with the text); TextKit would add a line below.
        textView.isVerticallyResizable = false
        textView.drawsBackground = true
        textView.focusRingType = .none
        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.textContentStorage?.delegate = self
        textView.setAccessibilityLabel(String(localized: "Table cell"))
        load(position)
    }

    /// Shows cell `position` (the find bar moving to a match in another cell of the table).
    func show(_ position: TableModel.CellPosition) {
        switching = true
        load(position)
        switching = false
    }

    /// The table's rows and the line break after them (what `replaceTable` replaces).
    static func wholeRange(_ range: NSRange, in storage: NSTextStorage) -> NSRange {
        NSRange(location: range.location, length: min(range.length + 1, storage.length - range.location))
    }

    private var model: TableModel? { TableModel(xml: xml) }

    /// Shows cell `position`'s paragraphs, laid over it.
    private func load(_ position: TableModel.CellPosition) {
        guard let editor, let body = model?.cellBody(position) else { return }
        self.position = position
        self.body = body
        loading = true
        textView.textStorage?.setAttributedString(cellBridge(editor).attributedString(for: body))
        loading = false
        undo.removeAllActions()
        place()
    }

    /// Puts the text view over the cell's text.
    func place() {
        guard let editor, let model, let geometry = cellGeometry(model),
            let row = editor.pictureFrame(at: tableLocation + 2 * position.row)
        else { return }
        let frame = geometry.textFrame.offsetBy(dx: row.minX, dy: row.minY)
        textView.backgroundColor = geometry.fill ?? editor.textView.backgroundColor
        // The row is laid out again on every change, so the cell's room is exactly the height of its text.
        textView.frame = frame
    }

    /// The document's bridge, with the cell's width for the nested tables it draws (backlog 21).
    private func cellBridge(_ editor: EditorViewController) -> AttributedStringBridge {
        let width = model.flatMap(cellGeometry)?.textFrame.width ?? editor.bridge.textWidth
        return editor.bridge.forCell(width: width)
    }

    private func cellGeometry(_ model: TableModel) -> TableCellGeometry? {
        guard let editor else { return nil }
        return editor.bridge.cellGeometry(of: model).flatMap { $0 }.first { $0.position == position }
    }

    /// Each paragraph shown with the spacing the table gives it when drawn (display only: its Word formatting, and
    /// what's saved, are the paragraph's own).
    func textContentStorage(_ textContentStorage: NSTextContentStorage, textParagraphWith range: NSRange)
        -> NSTextParagraph?
    {
        guard let editor, let model, let storage = textContentStorage.textStorage, NSMaxRange(range) <= storage.length
        else { return nil }
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        // A nested table's rows (backlog 21) are drawn as they are.
        guard text.length > 0, text.attribute(.libretillaBlock, at: 0, effectiveRange: nil) == nil,
            let shown = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        else { return nil }
        let properties = AttributedStringBridge.paragraphFormatOf(storage, range)?.properties ?? ParagraphProperties()
        let style = editor.bridge.cellParagraphStyle(shown, for: properties, in: model)
        // The last paragraph has no space after: the cell ends with its text.
        if NSMaxRange(range) >= storage.length, let last = style.mutableCopy() as? NSMutableParagraphStyle {
            last.paragraphSpacing = 0
            text.addAttribute(.paragraphStyle, value: last, range: NSRange(location: 0, length: text.length))
        } else {
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        }
        return NSTextParagraph(attributedString: text)
    }

    // MARK: Editing

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    /// Each change (typing, formatting, undo) goes into the table at once: redrawn on the page, and in what a save
    /// writes. AppKit's own tools (paste, the Font panel) change only how text looks: work out its Word formatting
    /// first, as the editor does.
    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard !loading, editedRange.location != NSNotFound, let editor else { return }
        cellBridge(editor).reconcile(textStorage, range: editedRange)
        sync()
    }

    private func sync() {
        guard let editor, let storage = textView.textStorage, let model else { return }
        let edited = cellBridge(editor).body(from: storage, base: body).body
        guard let newXML = model.replacingCell(position, with: edited) else { return }
        xml = newXML
        body = edited
        editor.showTable(xml, at: tableLocation)
        if !markedEdited {
            editor.document?.updateChangeCount(.changeDone)
            markedEdited = true
        }
        place()
    }

    /// Typed text never joins a link or field, as in the document.
    func textView(
        _ textView: NSTextView, shouldChangeTypingAttributes oldTypingAttributes: [String: Any] = [:],
        toAttributes newTypingAttributes: [NSAttributedString.Key: Any] = [:]
    ) -> [NSAttributedString.Key: Any] {
        var attrs = newTypingAttributes
        for key in NSAttributedString.Key.libretillaNonInheritable { attrs[key] = nil }
        return attrs
    }

    /// Content Libretilla keeps whole (links with fields, pictures, …) is edited whole or not at all.
    func textView(
        _ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?
    ) -> Bool {
        guard text != nil, let storage = textView.textStorage else { return true }
        return EditorViewController.editIsAllowed(range, in: storage)
    }

    func textViewDidChangeSelection(_ notification: Notification) { editor?.scheduleSelectionUpdate() }

    /// Tab and Shift-Tab move between cells, Up and Down arrows on the first or last line to the cell above or
    /// below (or out of the table); Escape leaves the table.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertTab(_:)): move(by: 1)
        case #selector(NSResponder.insertBacktab(_:)): move(by: -1)
        case #selector(NSResponder.moveUp(_:)): return moveVertically(by: -1)
        case #selector(NSResponder.moveDown(_:)): return moveVertically(by: 1)
        case #selector(NSResponder.cancelOperation(_:)): editor?.endCellEditing()
        default: return false
        }
        return true
    }

    /// From the cell's first (`step` -1) or last (1) line, edits the cell above or below, with the caret near the
    /// same place across; past the table's edge, leaves it. False (an ordinary move) on other lines.
    func moveVertically(by step: Int) -> Bool {
        guard let model, let editor, textView.selectedRange().length == 0 else { return false }
        let length = (textView.string as NSString).length
        // The last line is the one before the final paragraph's terminator.
        let edge = step < 0 ? 0 : max(0, length - 1)
        // After the final terminator counts as the last line (that line is never shown).
        let index = min(textView.selectedRange().location, edge == 0 ? max(0, length - 1) : edge)
        guard let caret = textView.caretRect(at: index),
            let edgeRect = textView.caretRect(at: edge), abs(caret.midY - edgeRect.midY) < 1
        else { return false }
        let x = textView.convert(NSPoint(x: caret.midX, y: 0), to: editor.textView).x
        let column = model.rows[position.row].cells[position.cell].gridStart
        var r = position.row + step
        while model.rows.indices.contains(r) {
            if let i = model.rows[r].cells.firstIndex(where: {
                $0.gridStart <= column && column < $0.gridStart + $0.span
            }),
                model.canEditInPlace(.init(row: r, cell: i))
            {
                switching = true
                load(.init(row: r, cell: i))
                textView.window?.makeFirstResponder(textView)
                let local = textView.convert(NSPoint(x: x, y: 0), from: editor.textView)
                let y = step > 0 ? 1 : textView.bounds.maxY - 1
                textView.setSelectedRange(
                    NSRange(location: textView.characterIndexForInsertion(at: NSPoint(x: local.x, y: y)), length: 0))
                switching = false
                return true
            }
            // A merged cell's continuation, or a cell that can't be typed into: look further.
            r += step
        }
        editor.endCellEditing(caretAfterTable: step > 0, caretBeforeTable: step < 0)
        return true
    }

    /// Edits the next (or previous) cell that can be typed into; past the last one, leaves the table.
    func move(by step: Int) {
        guard let model else { return }
        let cells = model.rows.indices.flatMap { r in
            model.rows[r].cells.indices.map { TableModel.CellPosition(row: r, cell: $0) }
        }.filter(model.canEditInPlace)
        guard let i = cells.firstIndex(of: position), cells.indices.contains(i + step) else {
            editor?.endCellEditing(caretAfterTable: step > 0)
            return
        }
        switching = true
        load(cells[i + step])
        textView.window?.makeFirstResponder(textView)
        textView.selectAll(nil)
        switching = false
    }

    /// Clicking elsewhere leaves the table.
    func textDidEndEditing(_ notification: Notification) {
        guard !switching else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let editor = self.editor, editor.cellEditor === self,
                let responder = self.textView.window?.firstResponder, responder !== self.textView,
                // The find bar takes the keyboard for a moment: the cell stays open (backlog 16).
                !editor.documentFinder.isInFindBar(responder)
            else { return }
            editor.endCellEditing()
        }
    }

    /// Done: the table goes back to how it was, then takes all the changes as one undoable edit.
    func finish() {
        guard let editor else { return }
        if markedEdited { editor.document?.updateChangeCount(.changeUndone) }
        guard xml != originalXML else { return }
        editor.showTable(originalXML, at: tableLocation, text: originalText)
        guard let found = editor.table(at: tableLocation) else { return }
        editor.replaceTable(found.range, box: found.box, with: xml, actionName: String(localized: "Typing"))
    }
}

/// The text view a table cell is typed in.
final class CellTextView: NSTextView {
    weak var cellEditor: TableCellEditor?
    /// The page's find bar searches the cells too (backlog 16).
    weak var documentFinder: DocumentFinder?

    override func performFindPanelAction(_ sender: Any?) { documentFinder?.perform(sender) }
    override func performTextFinderAction(_ sender: Any?) { documentFinder?.perform(sender) }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if let finder = documentFinder, Self.isFinderAction(item.action) { return finder.validate(item) }
        return super.validateUserInterfaceItem(item)
    }

    static func isFinderAction(_ action: Selector?) -> Bool {
        action == #selector(performFindPanelAction(_:)) || action == #selector(performTextFinderAction(_:))
    }
}
