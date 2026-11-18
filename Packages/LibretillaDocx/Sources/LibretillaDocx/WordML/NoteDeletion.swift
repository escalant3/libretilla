import Foundation

/// Deleting a footnote, endnote or comment (backlog 24): its reference is deleted like any character, and a save
/// takes out what only that reference used. Saves start from the document as read, so an undone deletion brings
/// the note back. Notes the document as read didn't refer to aren't touched.
extension OOXMLCodec {
    private static let references: [(type: String, reference: String, element: String)] = [
        (footnotesType, "w:footnoteReference", "w:footnote"), (endnotesType, "w:endnoteReference", "w:endnote"),
        (commentsType, "w:commentReference", "w:comment"),
    ]

    /// Removes the notes `original` (the main part as read) referred to and the main part in `package` no longer does.
    static func removeDeletedNotes(original: Data?, package: inout OPCPackage, main: String) {
        guard let original, let new = package[main], original != new,
            let before = try? RawXML.Document(data: Data([UInt8](original)), part: main),
            let after = try? RawXML.Document(data: Data([UInt8](new)), part: main),
            let rels = try? package.relationships(of: main)
        else { return }
        func ids(_ root: RawXML.Element, _ name: String) -> Set<String> {
            Set(root.descendants(named: name).compactMap { $0.attribute("w:id") })
        }
        for (type, reference, element) in references {
            var deleted = ids(before.root, reference).subtracting(ids(after.root, reference))
            guard !deleted.isEmpty,
                let name = rels.first(where: { $0.type == type && !$0.isExternal })?.resolvedPartName,
                let data = package[name], let doc = try? RawXML.Document(data: Data([UInt8](data)), part: name)
            else { continue }
            if element == "w:comment" {
                deleted = removeCommentDetails(of: deleted, comments: doc.root, rels: rels, package: &package)
                removeElements(
                    (after.root.descendants(named: "w:commentRangeStart")
                        + after.root.descendants(named: "w:commentRangeEnd"))
                        .filter { deleted.contains($0.attribute("w:id") ?? "") },
                    of: main, package: &package)
            }
            removeElements(
                doc.root.childElements(named: element).filter { deleted.contains($0.attribute("w:id") ?? "") },
                of: name, package: &package)
        }
    }

    /// Takes `deleted` comments out of Word's parts about comments (threads, ids, dates), and returns those that can
    /// go: a comment that still has replies stays, or they would lose their thread.
    private static func removeCommentDetails(
        of deleted: Set<String>, comments: RawXML.Element, rels: [Relationship], package: inout OPCPackage
    ) -> Set<String> {
        func part(_ suffix: String) -> (name: String, root: RawXML.Element)? {
            guard let name = rels.first(where: { $0.type.hasSuffix(suffix) && !$0.isExternal })?.resolvedPartName,
                let data = package[name], let doc = try? RawXML.Document(data: Data([UInt8](data)), part: name)
            else { return nil }
            return (name, doc.root)
        }
        var paragraphs: [String: Set<String>] = [:]
        for comment in comments.childElements(named: "w:comment") {
            guard let id = comment.attribute("w:id"), deleted.contains(id) else { continue }
            paragraphs[id] = Set(comment.descendants(named: "w:p").compactMap { $0.localAttribute("paraId") })
        }
        let extended = part("/commentsExtended")
        let leaving = Set(paragraphs.values.joined())
        let parents = Set(
            (extended?.root.childElements ?? []).filter { !leaving.contains($0.localAttribute("paraId") ?? "") }
                .compactMap { $0.localAttribute("paraIdParent") })
        let going = deleted.filter { (paragraphs[$0] ?? []).isDisjoint(with: parents) }
        let gone = Set(going.flatMap { paragraphs[$0] ?? [] })
        func isGone(_ e: RawXML.Element) -> Bool { gone.contains(e.localAttribute("paraId") ?? "") }
        if let extended {
            removeElements(extended.root.childElements.filter(isGone), of: extended.name, package: &package)
        }
        var durable = Set<String>()
        if let ids = part("/commentsIds") {
            let leavingIds = ids.root.childElements.filter(isGone)
            durable = Set(leavingIds.compactMap { $0.localAttribute("durableId") })
            removeElements(leavingIds, of: ids.name, package: &package)
        }
        if let extensible = part("/commentsExtensible") {
            removeElements(
                extensible.root.childElements.filter { durable.contains($0.localAttribute("durableId") ?? "") },
                of: extensible.name, package: &package)
        }
        return going
    }

    /// Cuts `elements`, parsed from the part's current bytes, out of it.
    private static func removeElements(_ elements: [RawXML.Element], of name: String, package: inout OPCPackage) {
        guard !elements.isEmpty, let data = package[name] else { return }
        var bytes = Data([UInt8](data))
        for range in elements.map(\.range).sorted(by: { $0.lowerBound > $1.lowerBound }) {
            bytes.removeSubrange(range)
        }
        package.setPart(name, data: bytes)
    }
}

extension RawXML.Element {
    /// An attribute's value by its name without the prefix (Word's newer parts use several prefixes for these).
    fileprivate func localAttribute(_ name: String) -> String? {
        attributes.first { $0.name == name || $0.name.hasSuffix(":" + name) }?.value
    }
}
