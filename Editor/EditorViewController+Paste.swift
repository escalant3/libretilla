import AppKit
import LibretillaDocx

/// Pasting text copied in another Libretilla document with its Word formatting (backlog 23), instead of through
/// RTF, which only says how the text looks.
extension EditorViewController {
    /// `text` (an internal copy) made this document's: the styles it uses copied in from `source` (or the ones of
    /// the same name here), its links pointing at new relationships, and its look drawn from this document's
    /// styles. Nil for copies holding pictures or list items, which still paste as RTF (their image parts and
    /// lists are the other document's).
    func adoptingCopy(_ text: NSAttributedString, from source: StyleSheet) -> NSAttributedString? {
        guard let document, text.length > 0 else { return nil }
        let all = NSRange(location: 0, length: text.length)
        var unsupported = false
        text.enumerateAttributes(in: all) { attrs, _, stop in
            let isObject =
                attrs[.libretillaOpaque] != nil
                || (attrs[.attachment] != nil && attrs[.libretillaPageBreak] == nil)
            let isListItem =
                attrs[.libretillaListMarker] != nil
                || (attrs[.libretillaParagraphFormat] as? ParagraphFormat)?.properties.hasNumbering == true
            if isObject || isListItem {
                unsupported = true
                stop.pointee = true
            }
        }
        guard !unsupported else { return nil }

        var imported: [String: String?] = [:]
        func style(_ id: String) -> String? {
            if let known = imported[id] { return known }
            let new = document.importStyle(id, from: source)
            imported[id] = new
            return new
        }
        let out = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.libretillaRun, in: all) { value, range, _ in
            guard let format = value as? RunFormat, let id = format.properties.styleId else { return }
            let new = style(id)
            guard new != id else { return }
            var properties = format.properties
            properties.styleId = new
            out.addAttribute(.libretillaRun, value: format.setting([.style], from: properties), range: range)
        }
        text.enumerateAttribute(.libretillaParagraphFormat, in: all) { value, range, _ in
            guard let format = value as? ParagraphFormat, let id = format.properties.styleId else { return }
            let new = style(id)
            guard new != id else { return }
            var properties = format.properties
            properties.styleId = new
            out.addAttribute(
                .libretillaParagraphFormat, value: format.setting([.style], from: properties), range: range)
        }
        // A link's relationship is the other document's: an external link gets a new one on save, and a link to a
        // bookmark there becomes plain text.
        text.enumerateAttribute(.libretillaHyperlink, in: all) { value, range, _ in
            guard let box = value as? HyperlinkBox else { return }
            if let url = box.url {
                out.addAttribute(
                    .libretillaHyperlink, value: HyperlinkBox(box.link.retargeted(to: url.absoluteString), url: url),
                    range: range)
            } else {
                out.removeAttribute(.libretillaHyperlink, range: range)
                out.removeAttribute(.link, range: range)
            }
        }
        // Shown as this document's styles say.
        let bridge = document.bridge
        for paragraph in AttributedStringBridge.paragraphRanges(in: out, touching: all) {
            bridge.restyle(out, paragraph: paragraph)
        }
        return out
    }

    /// Text pasted at `location` with no paragraph mark goes into the paragraph there, which keeps its own
    /// formatting (style, alignment, list), as in Word; the pasted runs keep theirs and are drawn in it.
    func fittingPaste(_ text: NSAttributedString, at location: Int) -> NSAttributedString {
        guard let storage = textView.textStorage, storage.length > 0, text.length > 0,
            !text.string.contains("\n")
        else { return text }
        let here = storage.attributes(at: min(location, storage.length - 1), effectiveRange: nil)
        let out = NSMutableAttributedString(attributedString: text)
        let all = NSRange(location: 0, length: out.length)
        for key: NSAttributedString.Key in [
            .libretillaParagraph, .libretillaParagraphFormat, .paragraphStyle, .libretillaPageBreakBefore,
            .libretillaListMarker,
        ] {
            if let value = here[key] {
                out.addAttribute(key, value: value, range: all)
            } else {
                out.removeAttribute(key, range: all)
            }
        }
        bridge.restyle(out, paragraph: all)
        return out
    }
}
