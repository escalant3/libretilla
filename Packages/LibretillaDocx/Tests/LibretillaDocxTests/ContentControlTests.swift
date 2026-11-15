import AppKit
import Foundation
import Testing

@testable import LibretillaDocx

/// Typing into text content controls (backlog 22).
@MainActor
@Suite struct ContentControlTests {
    static let placeholder =
        #"<w:sdt><w:sdtPr><w:alias w:val="Name"/><w:id w:val="42"/><w:showingPlcHdr/><w:text/></w:sdtPr>"#
        + #"<w:sdtContent><w:r><w:rPr><w:rStyle w:val="PlaceholderText"/></w:rPr>"#
        + "<w:t>Click here to enter text.</w:t></w:r></w:sdtContent></w:sdt>"

    func body(_ inner: String) throws -> DocumentBody {
        let xml =
            #"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p>"#
            + "<w:r><w:t xml:space=\"preserve\">Name: </w:t></w:r>" + inner + "</w:p></w:body></w:document>"
        return try DocumentBody(data: Data(xml.utf8))
    }

    func inlines(_ body: DocumentBody) -> [Inline] {
        guard case .paragraph(let p) = body.blocks[0] else { return [] }
        return p.inlines
    }

    func edited(_ body: DocumentBody, _ change: (NSMutableAttributedString) -> Void) -> DocumentBody {
        let bridge = AttributedStringBridge(styles: StyleSheet())
        let text = NSMutableAttributedString(attributedString: bridge.attributedString(for: body))
        change(text)
        return bridge.body(from: text, base: body).body
    }

    @Test func textControlsAreModelledAndRoundTrip() throws {
        let original = try body(Self.placeholder)
        guard case .contentControl(let control) = inlines(original).last else {
            Issue.record("a content control")
            return
        }
        #expect(control.text == "Click here to enter text.")
        #expect(control.isShowingPlaceholder)
        #expect(edited(original) { _ in }.serialized() == original.serialized(), "untouched")
    }

    @Test func typingReplacesThePlaceholder() throws {
        let original = try body(Self.placeholder)
        let after = edited(original) { text in
            let r = (text.string as NSString).range(of: "Click here to enter text.")
            let attrs = text.attributes(at: r.location, effectiveRange: nil)
            text.replaceCharacters(in: r, with: NSAttributedString(string: "Ada Lovelace", attributes: attrs))
        }
        let xml = String(decoding: after.serialized(), as: UTF8.self)
        #expect(xml.contains(#"<w:sdtPr><w:alias w:val="Name"/><w:id w:val="42"/><w:text/></w:sdtPr>"#), "\(xml)")
        #expect(xml.contains("<w:t>Ada Lovelace</w:t>"))
        #expect(!xml.contains("PlaceholderText"), "typed text isn't placeholder text")
        #expect(xml.contains("Name: </w:t></w:r><w:sdt>"), "the control stays in place")
    }

    @Test func editingPartOfTheTextKeepsTheControl() throws {
        let original = try body(
            #"<w:sdt><w:sdtPr><w:id w:val="7"/></w:sdtPr><w:sdtContent><w:r><w:t>Acme Ltd</w:t></w:r></w:sdtContent></w:sdt>"#
        )
        let after = edited(original) { text in
            let r = (text.string as NSString).range(of: "Ltd")
            text.replaceCharacters(in: r, with: "Inc")
        }
        let xml = String(decoding: after.serialized(), as: UTF8.self)
        #expect(
            xml.contains(#"<w:sdt><w:sdtPr><w:id w:val="7"/></w:sdtPr><w:sdtContent><w:r><w:t>Acme Inc</w:t>"#),
            "\(xml)")
    }

    @Test func otherControlsStayOpaque() throws {
        let bound =
            #"<w:sdt><w:sdtPr><w:id w:val="1"/><w:dataBinding w:xpath="/a" w:storeItemID="{X}"/><w:text/></w:sdtPr>"#
            + "<w:sdtContent><w:r><w:t>Bound</w:t></w:r></w:sdtContent></w:sdt>"
        let date =
            #"<w:sdt><w:sdtPr><w:id w:val="2"/><w:date/></w:sdtPr><w:sdtContent><w:r><w:t>1/1/2026</w:t></w:r>"#
            + "</w:sdtContent></w:sdt>"
        let locked =
            #"<w:sdt><w:sdtPr><w:lock w:val="contentLocked"/></w:sdtPr><w:sdtContent><w:r><w:t>Fixed</w:t></w:r>"#
            + "</w:sdtContent></w:sdt>"
        let field =
            #"<w:sdt><w:sdtPr/><w:sdtContent><w:fldSimple w:instr=" DATE "><w:r><w:t>Today</w:t></w:r></w:fldSimple>"#
            + "</w:sdtContent></w:sdt>"
        for xml in [bound, date, locked, field] {
            guard case .opaque = inlines(try body(xml)).last else {
                Issue.record("opaque: \(xml)")
                continue
            }
        }
    }

    @Test func aControlSplitByOtherTextKeepsOneId() throws {
        let original = try body(
            #"<w:sdt><w:sdtPr><w:id w:val="9"/></w:sdtPr><w:sdtContent><w:r><w:t>left right</w:t></w:r></w:sdtContent></w:sdt>"#
        )
        let after = edited(original) { text in
            let r = NSRange(location: (text.string as NSString).range(of: "left right").location + 4, length: 1)
            // Pasted text: no control attribute.
            let attrs = text.attributes(at: r.location, effectiveRange: nil)
                .filter { $0.key != .libretillaContentControl }
            text.replaceCharacters(in: r, with: NSAttributedString(string: " middle ", attributes: attrs))
        }
        let xml = String(decoding: after.serialized(), as: UTF8.self)
        #expect(xml.components(separatedBy: "<w:sdt>").count == 2, "one control: \(xml)")
        #expect(xml.contains("<w:t>left</w:t></w:r></w:sdtContent></w:sdt>"))
        #expect(xml.contains("right"))
    }

    /// The paragraph mark after a control isn't the control's: typing on the next line doesn't go into it.
    @Test func theParagraphMarkIsNotTheControls() throws {
        let original = try body(Self.placeholder)
        let text = AttributedStringBridge(styles: StyleSheet()).attributedString(for: original)
        let end = (text.string as NSString).range(of: "\n").location
        #expect(text.attribute(.libretillaContentControl, at: end, effectiveRange: nil) == nil)
        #expect(
            AttributedStringBridge.contentControl(forTypingAt: NSRange(location: end + 1, length: 0), in: text) == nil)
        // Return at the control's end: the new paragraph mark may carry the control, the next line still isn't it.
        let typed = NSMutableAttributedString(attributedString: text)
        typed.insert(
            NSAttributedString(string: "\n", attributes: typed.attributes(at: end - 1, effectiveRange: nil)), at: end)
        #expect(
            AttributedStringBridge.contentControl(forTypingAt: NSRange(location: end + 1, length: 0), in: typed) == nil)
    }
}
