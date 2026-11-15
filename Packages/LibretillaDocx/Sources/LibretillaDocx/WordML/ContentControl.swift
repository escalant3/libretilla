import Foundation

/// An inline content control (`w:sdt`, ECMA-376 Part 1, §17.5.2) whose content is plain runs: a plain or rich text
/// control, as Word's forms and templates use ("Click or tap here to enter text."). Its text is typed into like
/// any other (backlog 22); everything around the runs (`w:sdtPr`, `w:sdtEndPr`, the tags) is kept byte for byte.
///
/// Controls of other kinds (check boxes, lists, dates, pictures, galleries), controls bound to a custom XML part
/// (Word would overwrite an edit from the part) and controls whose content is locked stay opaque.
public struct ContentControl: Sendable {
    /// Everything before the runs (`<w:sdt>` … `<w:sdtContent>`), and after them.
    public var head: Data
    public var tail: Data
    public var runs: [Run]
    /// Exact source bytes. While set, `serialized()` returns them verbatim.
    public var original: Data?

    public var text: String { runs.map(\.text).joined() }

    /// Showing its placeholder text (`w:showingPlcHdr`): typing replaces the placeholder, as in Word.
    public var isShowingPlaceholder: Bool {
        String(decoding: head, as: UTF8.self).contains("<w:showingPlcHdr")
    }

    init?(parsing e: RawXML.Element, in doc: RawXML.Document) {
        guard e.name == "w:sdt", let content = e.firstChild(named: "w:sdtContent") else { return nil }
        let properties = e.firstChild(named: "w:sdtPr")
        // Only text controls: those that declare another kind keep their behaviour in Word.
        let otherKinds: Set<String> = [
            "w:date", "w:dropDownList", "w:comboBox", "w:docPartObj", "w:docPartList", "w:picture", "w:citation",
            "w:bibliography", "w:group", "w:equation", "w14:checkbox", "w:dataBinding", "w15:repeatingSection",
            "w15:repeatingSectionItem",
        ]
        if let properties {
            for child in properties.childElements {
                if otherKinds.contains(child.name) { return nil }
                if child.name == "w:lock",
                    ["contentLocked", "sdtContentLocked"].contains(child.attribute("w:val") ?? "")
                {
                    return nil
                }
            }
        }
        // Every element but the content must be the control's own properties.
        for child in e.childElements where !["w:sdtPr", "w:sdtEndPr", "w:sdtContent"].contains(child.name) {
            return nil
        }
        var runs: [Run] = []
        for node in content.children {
            switch node {
            case .text(let t) where t.isWhitespace: continue
            case .element(let r) where r.name == "w:r":
                guard let run = Run(parsing: r, in: doc) else { return nil }
                runs.append(run)
            default: return nil
            }
        }
        guard !runs.isEmpty else { return nil }
        let whole = doc.slice(e.range)
        let start = content.startTagRange.upperBound - e.range.lowerBound
        let end = content.endTagRange.lowerBound - e.range.lowerBound
        head = Data(whole.prefix(start))
        tail = Data(whole.suffix(from: whole.startIndex + end))
        self.runs = runs
        original = whole
    }

    /// This control with `runs` as its content; keeps the source bytes if nothing changed. Typing into a control
    /// showing its placeholder ends the placeholder (`w:showingPlcHdr` goes).
    func with(runs new: [Run]) -> ContentControl {
        var control = self
        let same =
            new.count == runs.count
            && zip(new, runs).allSatisfy {
                $0.text == $1.text && $0.propertiesXML == $1.propertiesXML && $0.properties == $1.properties
            }
        guard !same else { return control }
        control.runs = new
        control.original = nil
        if isShowingPlaceholder, new.map(\.text).joined() != text {
            control.head = Self.removingPlaceholderFlag(head)
            // Typed text isn't placeholder text: it loses Word's grey "Placeholder Text" style.
            control.runs = new.map { run in
                guard run.properties.styleId == Self.placeholderStyle else { return run }
                var run = run
                run.properties.styleId = nil
                run.propertiesXML = ElementPatch.apply(
                    [.remove("w:rStyle")], to: run.propertiesXML, wrapper: "w:rPr",
                    order: ElementPatch.runPropertiesOrder)
                return run
            }
        }
        return control
    }

    static let placeholderStyle = "PlaceholderText"

    /// `head` without its `<w:showingPlcHdr/>` (in either form Word writes).
    static func removingPlaceholderFlag(_ head: Data) -> Data {
        var s = String(decoding: head, as: UTF8.self)
        if let r = s.range(of: #"<w:showingPlcHdr\s*/>"#, options: .regularExpression) {
            s.removeSubrange(r)
        } else if let r = s.range(of: #"<w:showingPlcHdr[^>]*>\s*</w:showingPlcHdr>"#, options: .regularExpression) {
            s.removeSubrange(r)
        }
        return Data(s.utf8)
    }

    public func serialized() -> Data {
        if let original { return original }
        var out = head
        for run in runs { out.append(run.serialized()) }
        out.append(tail)
        return out
    }
}
