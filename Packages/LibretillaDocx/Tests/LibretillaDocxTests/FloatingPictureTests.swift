import AppKit
import Foundation
import Testing

@testable import LibretillaDocx

/// Floating pictures beside their paragraphs (backlog 11).
@MainActor
@Suite struct FloatingPictureTests {
    func laidOut() throws -> (NSTextView, FloatingPictureLayout) {
        let doc = try OOXMLCodec().read(try Corpus.data("20-floating.docx"))
        let view = NSTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 468, height: 2000)
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textStorage?.setAttributedString(AttributedStringBridge(doc).attributedString(for: doc.body))
        let layout = FloatingPictureLayout()
        #expect(layout.update(view))
        return (view, layout)
    }

    /// Each laid-out line: its rectangle in the container.
    func lines(_ view: NSTextView) -> [CGRect] {
        var out: [CGRect] = []
        view.textLayoutManager?.enumerateTextLayoutFragments(
            from: view.textLayoutManager!.documentRange.location, options: [.ensuresLayout]
        ) { fragment in
            for line in fragment.textLineFragments {
                out.append(
                    line.typographicBounds.offsetBy(
                        dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY))
            }
            return true
        }
        return out
    }

    @Test func placementsAreRead() throws {
        let doc = try OOXMLCodec().read(try Corpus.data("20-floating.docx"))
        let placements = doc.body.blocks.compactMap { block -> FloatingPlacement?? in
            guard case .paragraph(let p) = block else { return nil }
            for case .opaque(let o) in p.inlines where o.image != nil { return .some(o.image?.placement) }
            return nil
        }
        #expect(placements.count == 4)
        #expect(placements[0]?.horizontal == .right)
        #expect(placements[0]?.wrap == .sides("both"))
        #expect(placements[1]?.horizontal == .offset(72))
        #expect(placements[2]?.wrap == .topAndBottom)
        #expect(placements[3]?.wrap == .none(behind: true), "behind the text")
    }

    @Test func textWrapsAroundFloatingPictures() throws {
        let (view, layout) = try laidOut()
        #expect(layout.placed.count == 4)
        // Behind the text: placed, but text runs over it.
        let behind = layout.placed[3]
        #expect(!behind.wraps && !behind.isInFront)
        #expect(abs(behind.frame.minX) < 0.5)
        #expect(
            lines(view).contains {
                $0.minX < behind.frame.maxX && $0.midY > behind.frame.minY && $0.midY < behind.frame.maxY
            })
        let right = layout.placed[0].frame
        #expect(abs(right.maxX - 468) < 0.5 && abs(right.width - 96) < 0.5, "on the right: \(right)")
        let beside = lines(view).filter { $0.midY > right.minY && $0.midY < right.maxY }
        #expect(!beside.isEmpty)
        for line in beside { #expect(line.maxX <= right.minX - 9 + 0.5, "text stops before it: \(line)") }

        let offset = layout.placed[1].frame
        #expect(abs(offset.minX - 72) < 0.5, "an inch in: \(offset)")
        let besideOffset = lines(view).filter { $0.midY > offset.minY && $0.midY < offset.maxY && $0.width > 1 }
        #expect(!besideOffset.isEmpty)
        for line in besideOffset { #expect(line.minX >= offset.maxX, "the narrow side stays empty: \(line)") }

        let band = layout.placed[2].frame
        for line in lines(view) where line.width > 1 {
            #expect(!(line.minY < band.maxY - 0.5 && line.maxY > band.minY + 0.5), "no text beside it: \(line)")
        }
        // A second pass changes nothing.
        let before = layout.placed.map(\.frame)
        #expect(!layout.update(view), "\(before) → \(layout.placed.map(\.frame))")
    }
}
