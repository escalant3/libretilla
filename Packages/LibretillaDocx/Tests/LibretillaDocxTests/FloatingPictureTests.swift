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

    @Test func picturesPlacedFromThePage() throws {
        func placement(_ h: String) throws -> FloatingPlacement {
            let xml =
                #"<wp:anchor xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" "#
                + #"distT="0" distB="0" distL="0" distR="0" simplePos="0" behindDoc="0">"#
                + #"<wp:positionH relativeFrom="page">\#(h)</wp:positionH>"#
                + #"<wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV>"#
                + "<wp:wrapSquare wrapText=\"bothSides\"/></wp:anchor>"
            return try #require(FloatingPlacement(anchor: try RawXML.Document(data: Data(xml.utf8)).root))
        }
        let size = CGSize(width: 96, height: 72)
        let page = (width: CGFloat(612), leftMargin: CGFloat(72))
        // 2″ from the paper's edge is 1″ into a column with 1″ margins.
        let offset = try placement("<wp:posOffset>1828800</wp:posOffset>")
        #expect(offset.fromPage)
        #expect(offset.frames(size: size, top: 0, columnWidth: 468, page: page).picture.minX == 72)
        // Centred on the page (equal margins: centred in the column too).
        let centre = try placement("<wp:align>center</wp:align>")
        #expect(centre.frames(size: size, top: 0, columnWidth: 468, page: page).picture.midX == 234)
        // In the right margin: kept in the column, where the text views draw.
        let right = try placement("<wp:align>right</wp:align>")
        #expect(right.frames(size: size, top: 0, columnWidth: 468, page: page).picture.maxX == 468)
    }

    /// Only the body's text views draw floating pictures: in cells, headers, footers and notes they stay inline.
    @Test func floatingPicturesStayInlineOutsideTheBody() throws {
        let doc = try OOXMLCodec().read(try Corpus.data("20-floating.docx"))
        func floating(_ bridge: AttributedStringBridge) -> Int {
            let text = bridge.attributedString(for: doc.body)
            var n = 0
            text.enumerateAttribute(.libretillaFloating, in: NSRange(location: 0, length: text.length)) { v, _, _ in
                if v != nil { n += 1 }
            }
            return n
        }
        let body = AttributedStringBridge(doc)
        #expect(floating(body) == 4)
        #expect(floating(body.forCell(width: 200)) == 0)
        #expect(floating(body.forStory(HeadersFooters.Story(partName: nil, body: doc.body))) == 0)
        // Shown inline instead: a picture-sized attachment.
        let inline = body.forCell(width: 200).attributedString(for: doc.body)
        var sizes: [CGSize] = []
        inline.enumerateAttribute(.attachment, in: NSRange(location: 0, length: inline.length)) { v, _, _ in
            if let a = v as? NSTextAttachment { sizes.append(a.bounds.size) }
        }
        #expect(sizes.filter { $0.width > 90 }.count == 4)
    }
}
