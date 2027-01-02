import Foundation

/// The small part of TOML that recipes and cleanup rules use. Inline tables
/// are read past, because nothing here needs their contents.
struct TomlDocument {
    enum Value: Equatable {
        case text(String), number(Int64), flag(Bool), texts([String]), other
    }

    struct Table {
        let name: String
        var values: [String: Value] = [:]
    }

    struct Failure: Error, LocalizedError {
        let line: Int
        let reason: String
        var errorDescription: String? { "Line \(line): \(reason)" }
    }

    /// The first table holds the keys above any heading and has no name.
    private(set) var tables = [Table(name: "")]

    private var rest: Substring
    private var line = 1

    init(_ text: String) throws {
        rest = text[...]
        while true {
            try skipBlank(acrossLines: true)
            guard let next = rest.first else { break }
            if next == "[" { try readHeading() } else { try readPair() }
            try skipBlank(acrossLines: false)
            guard rest.isEmpty || rest.first!.isNewline else { throw failure("unexpected text after the value") }
        }
    }

    func tables(named name: String) -> [Table] { tables.filter { $0.name == name } }

    private func failure(_ reason: String) -> Failure { Failure(line: line, reason: reason) }

    private mutating func take() throws -> Character {
        guard let next = rest.popFirst() else { throw failure("the file ends too early") }
        if next.isNewline { line += 1 }
        return next
    }

    private mutating func skipBlank(acrossLines: Bool) throws {
        while let next = rest.first {
            if next == "#" {
                while let comment = rest.first, !comment.isNewline { rest.removeFirst() }
            } else if next == " " || next == "\t" || (acrossLines && next.isNewline) {
                _ = try take()
            } else { return }
        }
    }

    private mutating func readHeading() throws {
        let doubled = rest.hasPrefix("[[")
        rest.removeFirst(doubled ? 2 : 1)
        let name = readName()
        let end = doubled ? "]]" : "]"
        guard !name.isEmpty, rest.hasPrefix(end) else { throw failure("bad heading") }
        rest.removeFirst(end.count)
        if !doubled, tables.contains(where: { $0.name == name }) { throw failure("[\(name)] appears twice") }
        tables.append(Table(name: name))
    }

    private mutating func readPair() throws {
        let key = readName()
        try skipBlank(acrossLines: false)
        guard !key.isEmpty, rest.first == "=" else { throw failure("expected a key and a value") }
        rest.removeFirst()
        try skipBlank(acrossLines: false)
        let value = try readValue()
        guard tables[tables.count - 1].values.updateValue(value, forKey: key) == nil else {
            throw failure("\(key) appears twice")
        }
    }

    private mutating func readName() -> String {
        let name = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }
        rest.removeFirst(name.count)
        return String(name)
    }

    private mutating func readValue() throws -> Value {
        switch rest.first {
        case "\"": return .text(try readText())
        case "[": return try readList()
        case "{":
            try skipInlineTable()
            return .other
        default:
            let word = readName()
            if word == "true" || word == "false" { return .flag(word == "true") }
            guard let number = Int64(word) else { throw failure("unsupported value") }
            return .number(number)
        }
    }

    private mutating func readText() throws -> String {
        rest.removeFirst()
        var text = ""
        while true {
            let next = try take()
            switch next {
            case "\"": return text
            case "\\":
                let escaped = try take()
                guard let plain = ["\"": "\"", "\\": "\\", "n": "\n", "t": "\t"][escaped] else {
                    throw failure("unsupported escape")
                }
                text += plain
            case _ where next.isNewline: throw failure("text must end on its own line")
            default: text.append(next)
            }
        }
    }

    private mutating func readList() throws -> Value {
        rest.removeFirst()
        var texts: [String] = []
        var onlyTexts = true
        while true {
            try skipBlank(acrossLines: true)
            if rest.first == "]" { break }
            if case .text(let text) = try readValue() { texts.append(text) } else { onlyTexts = false }
            try skipBlank(acrossLines: true)
            if rest.first == "," { rest.removeFirst() } else if rest.first != "]" { throw failure("bad list") }
        }
        rest.removeFirst()
        return onlyTexts ? .texts(texts) : .other
    }

    private mutating func skipInlineTable() throws {
        rest.removeFirst()
        while true {
            try skipBlank(acrossLines: true)
            if rest.first == "}" { break }
            guard !readName().isEmpty else { throw failure("bad inline table") }
            try skipBlank(acrossLines: false)
            guard rest.first == "=" else { throw failure("bad inline table") }
            rest.removeFirst()
            try skipBlank(acrossLines: false)
            _ = try readValue()
            try skipBlank(acrossLines: true)
            if rest.first == "," { rest.removeFirst() } else if rest.first != "}" { throw failure("bad inline table") }
        }
        rest.removeFirst()
    }
}
