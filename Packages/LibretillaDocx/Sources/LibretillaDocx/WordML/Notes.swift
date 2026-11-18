import Foundation

/// The document's footnotes, endnotes and comments (`word/footnotes.xml`, `word/endnotes.xml`, `word/comments.xml`),
/// by `w:id`, for printing and editing (backlog 24). A save rewrites only the notes whose text changed; everything
/// else in their parts (a comment's author and date, say) keeps its bytes.
public struct Notes: Sendable {
    public var footnotes: [String: HeadersFooters.Story] = [:]
    public var endnotes: [String: HeadersFooters.Story] = [:]
    public var comments: [String: HeadersFooters.Story] = [:]
    /// Each kind's part, and each note's body as read (to tell which changed).
    var parts: [OpaqueInline.NoteKind: String] = [:]
    var originals: [OpaqueInline.NoteKind: [String: Data]] = [:]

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
                guard let id = note.attribute("w:id"), (note.attribute("w:type") ?? "normal") == "normal",
                    !note.endTagRange.isEmpty
                else { continue }
                var xml = Data("<w:ftr\(declarations)>".utf8)
                xml.append(doc.slice(note.startTagRange.upperBound..<note.endTagRange.lowerBound))
                xml.append(Data("</w:ftr>".utf8))
                guard let body = try? DocumentBody(data: xml, part: name), body.readOnlyReason == nil else { continue }
                let story = HeadersFooters.Story(partName: nil, body: body)
                notes.setStory(story, kind, id: id)
                notes.parts[kind] = name
                notes.originals[kind, default: [:]][id] = body.serialized()
            }
        }
        return notes
    }

    /// Writes the notes whose text changed back into their parts, between their own tags.
    static func writeNotes(_ notes: Notes, package: inout OPCPackage) {
        for (_, element, kind) in noteParts {
            let changed = notes.changed(kind)
            guard !changed.isEmpty, let name = notes.parts[kind], let data = package[name] else { continue }
            var bytes = Data([UInt8](data))
            guard let doc = try? RawXML.Document(data: bytes, part: name) else { continue }
            var edits: [(Range<Int>, Data)] = []
            for note in doc.root.childElements(named: element) {
                guard let id = note.attribute("w:id"), let story = changed[id], !note.endTagRange.isEmpty else {
                    continue
                }
                // The story's body without the stand-in root it was parsed in.
                let whole = story.body.serialized()
                let inner = whole.subdata(
                    in: story.body.prefix.count..<(whole.count - story.body.suffix.count))
                edits.append((note.startTagRange.upperBound..<note.endTagRange.lowerBound, inner))
            }
            for (range, inner) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
                bytes.replaceSubrange(range, with: inner)
            }
            package.setPart(name, data: bytes)
        }
    }
}
