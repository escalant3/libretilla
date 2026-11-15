import AppKit
import LibretillaDocx

/// Find and Replace through the find bar, over the body and the text of table cells (backlog 15, 16).
///
/// Tables are drawn as row pictures (ADR 0006), so the text view's own find only sees one object character per
/// row. This client gives `NSTextFinder` the body with each table's cells in its place, one search segment per cell
/// (a match never runs from one cell into the next). A match in a cell opens the cell editor on it (ADR 0008), and
/// replacing it types into the cell, as the cell editor does.
@MainActor
final class DocumentFinder: NSObject, @preconcurrency NSTextFinderClient {
    let finder = NSTextFinder()
    private weak var editor: EditorViewController?
    private var cache: [Segment]?
    private var joined: String?

    /// A stretch of the searched string: body text, or one cell's text.
    struct Segment {
        enum Source {
            /// Body text from this storage location.
            case body(location: Int)
            /// A cell's text as the cell editor shows it, laid out in a cell of `width`.
            case cell(tableLocation: Int, position: TableModel.CellPosition, text: NSAttributedString, width: CGFloat)
        }
        /// Where the segment starts in the searched string, and its text.
        var start: Int
        var string: String
        var source: Source
        var range: NSRange { NSRange(location: start, length: (string as NSString).length) }
    }

    /// Where a range of the searched string is in the document.
    enum Place: Equatable {
        case body(NSRange)
        case cell(tableLocation: Int, position: TableModel.CellPosition, range: NSRange)
    }

    init(editor: EditorViewController) {
        self.editor = editor
        super.init()
        finder.client = self
        finder.isIncrementalSearchingEnabled = true
    }

    /// The document changed: the searched string is built again when next needed.
    func invalidate() {
        guard cache != nil || joined != nil else { return }
        finder.noteClientStringWillChange()
        cache = nil
        joined = nil
    }

    /// Whether `responder` is the find bar's (its search or replace field).
    func isInFindBar(_ responder: NSResponder) -> Bool {
        guard let bar = finder.findBarContainer?.findBarView else { return false }
        // A field being typed in has the window's field editor as first responder; its delegate is the field.
        let view = (responder as? NSText)?.delegate as? NSView ?? responder as? NSView
        return view?.isDescendant(of: bar) ?? false
    }

    /// The find bar's menu commands (Find…, Find Next, Use Selection for Find, Find and Replace…).
    func perform(_ sender: Any?) {
        guard let action = Self.action(sender) else { return }
        finder.performAction(action)
    }

    func validate(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard let action = Self.action(item) else { return false }
        return finder.validateAction(action)
    }

    /// `NSFindPanelAction` tags are `NSTextFinder.Action` values.
    private static func action(_ sender: Any?) -> NSTextFinder.Action? {
        guard let tag = (sender as? NSValidatedUserInterfaceItem)?.tag else { return .showFindInterface }
        return NSTextFinder.Action(rawValue: tag)
    }

    // MARK: The searched string

    var segments: [Segment] {
        if let cache { return cache }
        let built = build()
        cache = built
        return built
    }

    private func build() -> [Segment] {
        guard let editor, let storage = editor.textView.textStorage else { return [] }
        let ns = storage.string as NSString
        var out: [Segment] = []
        var start = 0
        func append(_ string: String, _ source: Segment.Source) {
            out.append(Segment(start: start, string: string, source: source))
            start += (string as NSString).length
        }
        var body = 0
        var at = 0
        while at < storage.length {
            var run = NSRange()
            let row = storage.attribute(
                .libretillaTableRow, at: at, longestEffectiveRange: &run,
                in: NSRange(location: at, length: storage.length - at))
            guard row != nil, let found = editor.table(at: at), found.range.location >= body else {
                at = NSMaxRange(run)
                continue
            }
            append(
                ns.substring(with: NSRange(location: body, length: found.range.location - body)), .body(location: body))
            if let model = TableModel(xml: found.box.block.xml) {
                for geometry in editor.bridge.cellGeometry(of: model).joined()
                where model.canEditInPlace(geometry.position) {
                    guard let cellBody = model.cellBody(geometry.position) else { continue }
                    let width = geometry.textFrame.width
                    let text = editor.bridge.forCell(width: width).attributedString(for: cellBody)
                    append(
                        text.string,
                        .cell(
                            tableLocation: found.range.location, position: geometry.position, text: text, width: width))
                }
            }
            body = NSMaxRange(found.range)
            at = max(body, NSMaxRange(run))
        }
        append(ns.substring(from: min(body, ns.length)), .body(location: body))
        return out
    }

    private func segment(at index: Int) -> Segment? {
        let all = segments
        // The last segment holding `index`, or the end of the last one.
        return all.last { $0.start <= index && index < NSMaxRange($0.range) } ?? all.last
    }

    /// Where `range` of the searched string is (within one segment).
    func place(of range: NSRange) -> Place? {
        guard let segment = segment(at: range.location) else { return nil }
        let local = NSRange(location: range.location - segment.start, length: range.length)
        switch segment.source {
        case .body(let location):
            return .body(NSRange(location: location + local.location, length: local.length))
        case .cell(let table, let position, _, _):
            return .cell(tableLocation: table, position: position, range: local)
        }
    }

    /// The searched string's range for a place in the document.
    func range(of place: Place) -> NSRange? {
        for segment in segments {
            switch (segment.source, place) {
            case (.body(let location), .body(let r))
            where location <= r.location
                && r.location <= location + segment.range.length:
                return NSRange(location: segment.start + r.location - location, length: r.length)
            case (.cell(let table, let position, _, _), .cell(let t, let p, let r)) where table == t && position == p:
                return NSRange(location: segment.start + r.location, length: r.length)
            default: continue
            }
        }
        // A caret on a table row: the first segment after it.
        if case .body(let r) = place,
            let next = segments.first(where: {
                if case .body(let location) = $0.source { location >= r.location } else { false }
            })
        {
            return NSRange(location: next.start, length: 0)
        }
        return nil
    }

    // MARK: NSTextFinderClient

    var isSelectable: Bool { true }
    var allowsMultipleSelection: Bool { false }
    var isEditable: Bool { editor?.textView.isEditable ?? false }

    /// The whole searched string. `NSTextFinder` doesn't search without it, even with `string(at:…)`.
    var string: String {
        if let joined { return joined }
        let built = segments.map(\.string).joined()
        joined = built
        return built
    }

    var stringLength: Int { segments.last.map { NSMaxRange($0.range) } ?? 0 }

    func string(
        at characterIndex: Int, effectiveRange outRange: NSRangePointer,
        endsWithSearchBoundary outFlag: UnsafeMutablePointer<ObjCBool>
    ) -> String {
        guard let segment = segment(at: characterIndex) else {
            outRange.pointee = NSRange(location: 0, length: 0)
            outFlag.pointee = true
            return ""
        }
        outRange.pointee = segment.range
        outFlag.pointee = true
        return segment.string
    }

    var firstSelectedRange: NSRange { selectedRanges.first?.rangeValue ?? NSRange(location: 0, length: 0) }

    var selectedRanges: [NSValue] {
        get {
            guard let editor else { return [] }
            let place: Place
            if let cell = editor.cellEditor {
                place = .cell(
                    tableLocation: cell.tableLocation, position: cell.position, range: cell.textView.selectedRange())
            } else {
                place = .body(editor.textView.selectedRange())
            }
            return [NSValue(range: range(of: place) ?? NSRange(location: 0, length: 0))]
        }
        set {
            guard let range = newValue.first?.rangeValue, let place = place(of: range) else { return }
            select(place)
        }
    }

    /// Selects `place`: in the body, or in its cell, opened for typing (the find bar keeps the keyboard).
    private func select(_ place: Place) {
        guard let editor else { return }
        switch place {
        case .body(let r):
            editor.endCellEditing(keepingCaret: true)
            editor.textView.setSelectedRange(r)
        case .cell(let table, let position, let r):
            guard let cell = editor.showCell(tableLocation: table, position: position) else { return }
            cell.textView.setSelectedRange(r)
        }
    }

    func scrollRangeToVisible(_ range: NSRange) {
        guard let editor, let place = place(of: range) else { return }
        switch place {
        case .body(let r): editor.textView.scrollRangeToVisible(r)
        case .cell:
            if let rect = rects(for: place).first { editor.textView.scrollToVisible(rect.insetBy(dx: 0, dy: -20)) }
        }
    }

    func contentView(at index: Int, effectiveCharacterRange outRange: NSRangePointer) -> NSView {
        outRange.pointee = NSRange(location: 0, length: stringLength)
        return editor?.textView ?? NSView()
    }

    func rects(forCharacterRange range: NSRange) -> [NSValue]? {
        guard let place = place(of: range) else { return nil }
        return rects(for: place).map { NSValue(rect: $0) }
    }

    /// Where `place`'s text is drawn, in the text view.
    private func rects(for place: Place) -> [CGRect] {
        guard let editor else { return [] }
        switch place {
        case .body(let r):
            return editor.textView.textRects(for: r)
        case .cell(let table, let position, let r):
            guard
                case .cell(_, _, let text, let width)? = segments.first(where: {
                    if case .cell(let t, let p, _, _) = $0.source { t == table && p == position } else { false }
                })?.source,
                let found = editor.table(at: table), let model = TableModel(xml: found.box.block.xml),
                let geometry = editor.bridge.cellGeometry(of: model).joined().first(where: { $0.position == position }),
                let row = editor.pictureFrame(at: found.range.location + 2 * position.row)
            else { return [] }
            let origin = CGPoint(x: row.minX + geometry.textFrame.minX, y: row.minY + geometry.textFrame.minY)
            return Self.lineRects(of: r, in: text, width: width).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
        }
    }

    /// The rectangles of `range` in `text` laid out `width` wide (top-down, from the text's top left).
    static func lineRects(of range: NSRange, in text: NSAttributedString, width: CGFloat) -> [CGRect] {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        let glyphs = layout.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
        var rects: [CGRect] = []
        layout.enumerateEnclosingRects(
            forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
        ) { rect, _ in rects.append(rect) }
        return rects
    }

    var visibleCharacterRanges: [NSValue] { [NSValue(range: NSRange(location: 0, length: stringLength))] }

    // MARK: Replacing

    func shouldReplaceCharacters(inRanges ranges: [NSValue], with strings: [String]) -> Bool { isEditable }

    func replaceCharacters(in range: NSRange, with string: String) {
        guard let editor, let place = place(of: range) else { return }
        let view: NSTextView
        let local: NSRange
        switch place {
        case .body(let r):
            editor.endCellEditing(keepingCaret: true)
            (view, local) = (editor.textView, r)
        case .cell(let table, let position, let r):
            guard let cell = editor.showCell(tableLocation: table, position: position) else { return }
            (view, local) = (cell.textView, r)
        }
        guard NSMaxRange(local) <= (view.string as NSString).length,
            view.shouldChangeText(in: local, replacementString: string)
        else { return }
        view.textStorage?.replaceCharacters(in: local, with: string)
        view.didChangeText()
        invalidate()
    }

    func didReplaceCharacters() {
        // Replace All in cells leaves their table being typed in: its changes become one undoable step.
        editor?.endCellEditing(keepingCaret: true)
    }
}
