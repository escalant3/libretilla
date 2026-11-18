import Foundation

/// The document's footnotes, endnotes and comments (`word/footnotes.xml`, `word/endnotes.xml`, `word/comments.xml`),
/// by `w:id`, for printing and editing (backlog 24). A save rewrites only the notes whose text changed; everything
/// else in their parts (a comment's author and date, say) keeps its bytes.
public struct Notes: Sendable {
    public var footnotes: [String: HeadersFooters.Story] = [:]
    public var endnotes: [String: HeadersFooters.Story] = [:]
    public var comments: [String: HeadersFooters.Story] = [:]
    /// Each note's body as read (to tell which changed; a new note has none).
    var originals: [OpaqueInline.NoteKind: [String: Data]] = [:]
    /// The highest `w:id` of each kind's part, separators included.
    var lastIds: [OpaqueInline.NoteKind: Int] = [:]

    public init() {}

    public func story(_ kind: OpaqueInline.NoteKind, id: String) -> HeadersFooters.Story? {
        stories(kind)[id]
    }

    /// Replaces a note's text (its `w:id` and kind stay).
    public mutating func setStory(_ story: HeadersFooters.Story, _ kind: OpaqueInline.NoteKind, id: String) {
        switch kind {
        case .footnote: footnotes[id] = story
        case .endnote: endnotes[id] = story
        case .comment: comments[id] = story
        }
    }

    private func stories(_ kind: OpaqueInline.NoteKind) -> [String: HeadersFooters.Story] {
        switch kind {
        case .footnote: footnotes
        case .endnote: endnotes
        case .comment: comments
        }
    }

    /// The notes of `kind` whose text changed since they were read.
    func changed(_ kind: OpaqueInline.NoteKind) -> [String: HeadersFooters.Story] {
        stories(kind).filter { id, story in
            story.body.serialized() != originals[kind]?[id]
        }
    }
}

extension OpaqueInline {
    /// A footnote or endnote reference's `w:id`.
    public var noteId: String? {
        guard noteReference != nil, let root = (try? RawXML.Document(data: xml, part: kind))?.root,
            let reference =
                (root.descendants(named: "w:footnoteReference") + root.descendants(named: "w:endnoteReference")).first
        else { return nil }
        return reference.attribute("w:id")
    }

    /// A comment reference's `w:id`.
    public var commentId: String? {
        guard case .object("Comment") = display, let root = (try? RawXML.Document(data: xml, part: kind))?.root
        else { return nil }
        return root.descendants(named: "w:commentReference").first?.attribute("w:id")
    }
}

extension OOXMLCodec {
    static let footnotesType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes"
    static let endnotesType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/endnotes"
    static let commentsType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments"
    private static let noteParts: [(type: String, element: String, kind: OpaqueInline.NoteKind)] = [
        (footnotesType, "w:footnote", .footnote), (endnotesType, "w:endnote", .endnote),
        (commentsType, "w:comment", .comment),
    ]

    /// Each note's paragraphs, parsed like a header's (separators and continuation notices left out).
    static func readNotes(package: OPCPackage, rels: [Relationship]) -> Notes {
        var notes = Notes()
        for (type, element, kind) in noteParts {
            guard let name = rels.first(where: { $0.type == type && !$0.isExternal })?.resolvedPartName,
                let data = package[name], let doc = try? RawXML.Document(data: Data([UInt8](data)), part: name)
            else { continue }
            // The root's namespace declarations, for each note parsed on its own.
            let declarations = doc.root.attributes.filter { $0.name.hasPrefix("xmlns") }.map {
                " \($0.name)=\"\(RawXML.escapeAttribute($0.value))\""
            }.joined()
            for note in doc.root.childElements(named: element) {
                if let id = note.attribute("w:id").flatMap(Int.init) {
                    notes.lastIds[kind] = max(notes.lastIds[kind] ?? 0, id)
                }
                guard let id = note.attribute("w:id"), (note.attribute("w:type") ?? "normal") == "normal",
                    !note.endTagRange.isEmpty
                else { continue }
                var xml = Data("<w:ftr\(declarations)>".utf8)
                xml.append(doc.slice(note.startTagRange.upperBound..<note.endTagRange.lowerBound))
                xml.append(Data("</w:ftr>".utf8))
                guard let body = try? DocumentBody(data: xml, part: name), body.readOnlyReason == nil else { continue }
                let story = HeadersFooters.Story(partName: nil, body: body)
                notes.setStory(story, kind, id: id)
                notes.originals[kind, default: [:]][id] = body.serialized()
            }
        }
        return notes
    }

    /// Writes the notes whose text changed back into their parts, between their own tags, and adds the new notes the
    /// main part refers to (one whose reference was undone is left out), creating their part if there's none.
    static func writeNotes(_ notes: Notes, package: inout OPCPackage, main: String) throws {
        let rels = (try? package.relationships(of: main)) ?? []
        let root = package[main].flatMap { try? RawXML.Document(data: Data([UInt8]($0)), part: main).root }
        for (type, element, kind) in noteParts {
            let referenced = Set(
                root?.descendants(named: element + "Reference").compactMap { $0.attribute("w:id") } ?? [])
            let changed = notes.changed(kind).filter {
                notes.originals[kind]?[$0.key] != nil || referenced.contains($0.key)
            }
            guard !changed.isEmpty else { continue }
            func inner(_ story: HeadersFooters.Story) -> Data {
                // The story's body without the stand-in root it was parsed in.
                let whole = story.body.serialized()
                return whole.subdata(in: story.body.prefix.count..<(whole.count - story.body.suffix.count))
            }
            var added = Data()
            for (id, story) in changed.filter({ notes.originals[kind]?[$0.key] == nil })
                .sorted(by: { Int($0.key) ?? 0 < Int($1.key) ?? 0 })
            {
                added.append(Data("<\(element) w:id=\"\(id)\">".utf8))
                added.append(inner(story))
                added.append(Data("</\(element)>".utf8))
            }
            guard let name = rels.first(where: { $0.type == type && !$0.isExternal })?.resolvedPartName,
                let data = package[name]
            else {
                try package.setRelatedPart(
                    of: main, type: type, contentType: "\(notesContentType)\(element.dropFirst(2))s+xml",
                    defaultName: "\(element.dropFirst(2))s.xml", data: newNotesPart(element, notes: added))
                continue
            }
            var bytes = Data([UInt8](data))
            guard let doc = try? RawXML.Document(data: bytes, part: name) else { continue }
            var edits: [(Range<Int>, Data)] = []
            for note in doc.root.childElements(named: element) {
                guard let id = note.attribute("w:id"), let story = changed[id], !note.endTagRange.isEmpty else {
                    continue
                }
                edits.append((note.startTagRange.upperBound..<note.endTagRange.lowerBound, inner(story)))
            }
            if !added.isEmpty {
                if doc.root.endTagRange.isEmpty {  // `<w:footnotes/>`
                    var open = doc.slice(doc.root.startTagRange)
                    while let last = open.last, last == UInt8(ascii: ">") || last == UInt8(ascii: "/") || last == 0x20 {
                        open.removeLast()
                    }
                    edits.append((doc.root.range, open + Data(">".utf8) + added + Data("</\(doc.root.name)>".utf8)))
                } else {
                    edits.append((doc.root.endTagRange.lowerBound..<doc.root.endTagRange.lowerBound, added))
                }
            }
            for (range, inner) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
                bytes.replaceSubrange(range, with: inner)
            }
            package.setPart(name, data: bytes)
        }
    }

    private static let notesContentType = "application/vnd.openxmlformats-officedocument.wordprocessingml."

    /// A new notes part: the two separators Word expects, then `notes`.
    private static func newNotesPart(_ element: String, notes: Data) -> Data {
        var out = Data(
            ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
                + "<\(element)s xmlns:w=\"\(wordprocessingMLNamespace)\">"
                + "<\(element) w:type=\"separator\" w:id=\"-1\"><w:p><w:r><w:separator/></w:r></w:p></\(element)>"
                + "<\(element) w:type=\"continuationSeparator\" w:id=\"0\"><w:p><w:r><w:continuationSeparator/></w:r>"
                + "</w:p></\(element)>").utf8)
        out.append(notes)
        out.append(Data("</\(element)s>".utf8))
        return out
    }
}

extension DocxDocument {
    /// Adds an empty footnote or endnote and returns its reference, to put in the text. Saved once the text has it.
    public mutating func addNote(_ kind: OpaqueInline.NoteKind) -> OpaqueInline? {
        guard kind != .comment else { return nil }
        let name = kind == .footnote ? "footnote" : "endnote"
        let title = name.prefix(1).uppercased() + name.dropFirst()
        func style(_ id: String, _ element: String) -> String {
            styles.styles[id] == nil ? "" : "<w:\(element) w:val=\"\(id)\"/>"
        }
        let mark = "<w:rPr>\(style(title + "Reference", "rStyle"))<w:vertAlign w:val=\"superscript\"/></w:rPr>"
        let paragraphStyle = style(title + "Text", "pStyle")
        let xml =
            "<w:ftr xmlns:w=\"\(wordprocessingMLNamespace)\"><w:p>"
            + (paragraphStyle.isEmpty ? "" : "<w:pPr>\(paragraphStyle)</w:pPr>")
            + "<w:r>\(mark)<w:\(name)Ref/></w:r><w:r><w:t xml:space=\"preserve\"> </w:t></w:r></w:p></w:ftr>"
        guard let body = try? DocumentBody(data: Data(xml.utf8), part: name) else { return nil }
        let id = max(notes.lastIds[kind] ?? 0, 0) + 1
        notes.lastIds[kind] = id
        notes.setStory(HeadersFooters.Story(partName: nil, body: body), kind, id: String(id))
        let reference = Data("<w:r>\(mark)<w:\(name)Reference w:id=\"\(id)\"/></w:r>".utf8)
        guard let doc = try? RawXML.Document(data: reference, part: name) else { return nil }
        return OpaqueInline(parsing: doc.root, in: doc)
    }
}
