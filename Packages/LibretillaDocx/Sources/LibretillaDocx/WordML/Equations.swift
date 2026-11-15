/// Office Math (OMML, ECMA-376 Part 1, §22.1) as linear text, close to Word's own linear format: what printing
/// shows for an equation (backlog 27), since Libretilla doesn't lay equations out. `E=mc^2`,
/// `(−b±√(b^2−4ac))/(2a)`, `∑_(i=1)^n i`.
enum Equation {
    /// The linear text of the math in `e` (an `m:oMath`, an `m:oMathPara`, or anything holding them).
    static func linearText(_ e: RawXML.Element) -> String {
        if e.name == "m:oMath" || e.name == "m:oMathPara" { return linear(e) }
        let maths = e.descendants(named: "m:oMath")
        return maths.map(linear).joined(separator: " ")
    }

    private static func linear(_ e: RawXML.Element) -> String {
        e.childElements.map(node).joined()
    }

    /// A part as an operand: wrapped in parentheses unless it's a single character or already bracketed.
    private static func operand(_ e: RawXML.Element?) -> String {
        guard let e else { return "" }
        let text = linear(e)
        if text.count <= 1 || (text.hasPrefix("(") && text.hasSuffix(")") && balanced(text.dropFirst().dropLast())) {
            return text
        }
        return "(\(text))"
    }

    private static func balanced(_ s: Substring) -> Bool {
        var depth = 0
        for c in s {
            if c == "(" { depth += 1 }
            if c == ")" {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0
    }

    private static func property(_ e: RawXML.Element, _ props: String, _ name: String) -> String? {
        e.firstChild(named: props)?.firstChild(named: name)?.attribute("m:val")
    }

    private static func node(_ e: RawXML.Element) -> String {
        let part = { (name: String) in e.firstChild(named: name) }
        switch e.name {
        case "m:r":
            return e.childElements(named: "m:t").map(\.text).joined()
                + e.childElements(named: "w:t").map(\.text).joined()
        case "m:oMath", "m:e", "m:num", "m:den", "m:sub", "m:sup", "m:deg", "m:lim", "m:fName", "m:box",
            "m:borderBox", "m:phant", "m:groupChr", "m:bar", "m:acc":
            return linear(e)
        case "m:f":
            return operand(part("m:num")) + "/" + operand(part("m:den"))
        case "m:sSup":
            return linear(part("m:e") ?? e) + "^" + operand(part("m:sup"))
        case "m:sSub":
            return linear(part("m:e") ?? e) + "_" + operand(part("m:sub"))
        case "m:sSubSup":
            return linear(part("m:e") ?? e) + "_" + operand(part("m:sub")) + "^" + operand(part("m:sup"))
        case "m:sPre":
            return "_" + operand(part("m:sub")) + "^" + operand(part("m:sup")) + linear(part("m:e") ?? e)
        case "m:rad":
            let radicand = part("m:e")
            switch part("m:deg").map(linear) ?? "" {
            case "": return "√" + operand(radicand)
            case "3": return "∛" + operand(radicand)
            case "4": return "∜" + operand(radicand)
            case let degree: return "√(" + degree + "&" + (radicand.map(linear) ?? "") + ")"
            }
        case "m:d":
            let open = property(e, "m:dPr", "m:begChr") ?? "("
            let close = property(e, "m:dPr", "m:endChr") ?? ")"
            let separator = property(e, "m:dPr", "m:sepChr") ?? "|"
            return open + e.childElements(named: "m:e").map(linear).joined(separator: separator) + close
        case "m:nary":
            let symbol = property(e, "m:naryPr", "m:chr") ?? "∫"
            var out = symbol
            if let sub = part("m:sub"), !linear(sub).isEmpty { out += "_" + operand(sub) }
            if let sup = part("m:sup"), !linear(sup).isEmpty { out += "^" + operand(sup) }
            return out + " " + linear(part("m:e") ?? e)
        case "m:func":
            return linear(part("m:fName") ?? e) + " " + operand(part("m:e"))
        case "m:limLow":
            return linear(part("m:e") ?? e) + "_" + operand(part("m:lim"))
        case "m:limUpp":
            return linear(part("m:e") ?? e) + "^" + operand(part("m:lim"))
        case "m:eqArr":
            return e.childElements(named: "m:e").map(linear).joined(separator: "; ")
        case "m:m":
            let rows = e.childElements(named: "m:mr").map {
                $0.childElements(named: "m:e").map(linear).joined(separator: "&")
            }
            return "■(" + rows.joined(separator: "@") + ")"
        case let name where name.hasSuffix("Pr") || name == "w:rPr" || name == "m:ctrlPr":
            return ""
        default:
            return linear(e)
        }
    }
}
