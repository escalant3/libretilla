import Foundation

/// Editing a text box's text (backlog 24). A text box is an opaque inline (a drawing, often with a VML copy as
/// `mc:Fallback`); its paragraphs (`w:txbxContent`) are read as a story, like a header's, and an edit writes them
/// into every copy of its content. Everything else in its XML keeps its bytes.
extension OpaqueInline {
    /// The text box's paragraphs (its first `w:txbxContent`), or nil if this isn't a text box Libretilla can edit.
    public var textBoxStory: HeadersFooters.Story? {
        guard case .object(let label) = display, label == "Text box",
            let doc = try? RawXML.Document(data: xml, part: kind),
            let content = doc.root.descendants(named: "w:txbxContent").first, !content.endTagRange.isEmpty
        else { return nil }
        var wrapped = Data("<w:ftr xmlns:w=\"\(wordprocessingMLNamespace)\">".utf8)
        wrapped.append(doc.slice(content.startTagRange.upperBound..<content.endTagRange.lowerBound))
        wrapped.append(Data("</w:ftr>".utf8))
        guard let body = try? DocumentBody(data: wrapped, part: "text box"), body.readOnlyReason == nil,
            // Content controls, tables or other blocks Libretilla doesn't read stay as they are.
            body.blocks.allSatisfy({ if case .paragraph = $0 { true } else { false } })
        else { return nil }
        return HeadersFooters.Story(partName: nil, body: body)
    }

    /// This text box with `story` as its text, in each of its copies (the drawing and its VML fallback).
    public func replacingTextBox(with story: HeadersFooters.Story) -> OpaqueInline? {
        guard textBoxStory != nil, let doc = try? RawXML.Document(data: xml, part: kind) else { return nil }
        let whole = story.body.serialized()
        let inner = whole.subdata(in: story.body.prefix.count..<(whole.count - story.body.suffix.count))
        var bytes = Data([UInt8](xml))
        let ranges = doc.root.descendants(named: "w:txbxContent").filter { !$0.endTagRange.isEmpty }
            .map { $0.startTagRange.upperBound..<$0.endTagRange.lowerBound }
        // A text box inside a text box: left alone.
        for a in ranges { for b in ranges where a != b && a.overlaps(b) { return nil } }
        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            bytes.replaceSubrange(range, with: inner)
        }
        var out = self
        out.xml = bytes
        return out
    }
}
