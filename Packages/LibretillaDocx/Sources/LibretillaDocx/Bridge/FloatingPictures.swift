import AppKit

/// Lays out a text view's floating pictures (backlog 11): each goes where its `FloatingPlacement` says, from the top
/// of its anchor's paragraph (or line), and the text container's exclusion paths keep text off it. The text view
/// draws the pictures itself (`placed`), since their anchors take no room on the line.
///
/// Placing a picture moves the text after it, which can move a later anchor: layout repeats until nothing moves.
@MainActor
public final class FloatingPictureLayout {
    public struct Placed: Equatable {
        /// The anchor character, and the picture's rectangle in the text container.
        public let location: Int
        public let frame: CGRect
        public let box: FloatingPictureBox

        /// Drawn over the text (no wrapping, not behind it).
        public var isInFront: Bool { box.placement.wrap == .none(behind: false) }
        /// Text wraps around it.
        public var wraps: Bool {
            if case .none = box.placement.wrap { false } else { true }
        }
    }

    public private(set) var placed: [Placed] = []
    /// The page's width and left margin, for pictures placed from the page.
    public var page: (width: CGFloat, leftMargin: CGFloat)?

    public init() {}

    /// Places the floating pictures of `textView` and sets its container's exclusion paths. True if a picture or
    /// the room around it changed (the view should lay out its viewport and redraw).
    @discardableResult
    public func update(_ textView: NSTextView) -> Bool {
        guard let storage = textView.textStorage, let layout = textView.textLayoutManager,
            let content = layout.textContentManager, let container = textView.textContainer
        else { return false }
        var anchors: [(location: Int, box: FloatingPictureBox)] = []
        storage.enumerateAttribute(.libretillaFloating, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            if let box = v as? FloatingPictureBox { anchors.append((r.location, box)) }
        }
        guard !anchors.isEmpty else {
            let had = !placed.isEmpty || !container.exclusionPaths.isEmpty
            if !container.exclusionPaths.isEmpty { container.exclusionPaths = [] }
            placed = []
            return had
        }
        let width = container.size.width - 2 * container.lineFragmentPadding
        let ns = storage.string as NSString
        // Layout is needed down to the last anchor's paragraph only.
        let lastParagraph = ns.paragraphRange(for: NSRange(location: anchors.last!.location, length: 0))
        let end = content.location(content.documentRange.location, offsetBy: NSMaxRange(lastParagraph))
        var result: [Placed] = []
        var excluded = false
        for _ in 0..<5 {
            if let end, let range = NSTextRange(location: content.documentRange.location, end: end) {
                layout.ensureLayout(for: range)
            }
            var exclusions: [CGRect] = []
            result = []
            for (location, box) in anchors {
                let start =
                    box.placement.fromLine
                    ? location : ns.paragraphRange(for: NSRange(location: location, length: 0)).location
                guard
                    let top = box.placement.fromLine
                        ? Self.lineTop(at: start, layout: layout, content: content)
                        : Self.paragraphTop(at: start, layout: layout, content: content)
                else { continue }
                let frames = box.placement.frames(size: box.size, top: top, columnWidth: width, page: page)
                result.append(Placed(location: location, frame: frames.picture, box: box))
                if !frames.exclusion.isNull { exclusions.append(frames.exclusion) }
            }
            let current = container.exclusionPaths.map(\.bounds)
            if current.count == exclusions.count, zip(current, exclusions).allSatisfy({ Self.same($0, $1) }) { break }
            container.exclusionPaths = exclusions.map { NSBezierPath(rect: $0) }
            excluded = true
        }
        let moved = result != placed || excluded
        placed = result
        return moved
    }

    /// The top of the paragraph starting at `offset`, in the text container: where its layout fragment starts, which
    /// exclusions don't move (they push its lines down inside it).
    static func paragraphTop(at offset: Int, layout: NSTextLayoutManager, content: NSTextContentManager) -> CGFloat? {
        guard let location = content.location(content.documentRange.location, offsetBy: offset),
            let fragment = layout.textLayoutFragment(for: location)
        else { return nil }
        return fragment.layoutFragmentFrame.minY
    }

    /// The top of the line holding the character at `offset`, in the text container.
    static func lineTop(at offset: Int, layout: NSTextLayoutManager, content: NSTextContentManager) -> CGFloat? {
        guard let location = content.location(content.documentRange.location, offsetBy: offset),
            let fragment = layout.textLayoutFragment(for: location)
        else { return nil }
        let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        let inFragment = offset - start
        let line =
            fragment.textLineFragments.first { NSLocationInRange(inFragment, $0.characterRange) }
            ?? fragment.textLineFragments.first
        return fragment.layoutFragmentFrame.minY + (line?.typographicBounds.minY ?? 0)
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5
            && abs(a.height - b.height) < 0.5
    }

    /// Draws the pictures that meet `rect` (view coordinates) in a view whose text container starts at `origin`:
    /// those behind the text, those in front of it, or all of them (`front` nil).
    public func draw(in rect: CGRect, origin: CGPoint, front: Bool? = nil) {
        for p in placed where front == nil || p.isInFront == front {
            let frame = p.frame.offsetBy(dx: origin.x, dy: origin.y)
            guard frame.intersects(rect) else { continue }
            p.box.image.draw(
                in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// The picture under `point` (view coordinates), if any.
    public func picture(at point: CGPoint, origin: CGPoint) -> Placed? {
        placed.last { $0.frame.offsetBy(dx: origin.x, dy: origin.y).contains(point) }
    }
}
