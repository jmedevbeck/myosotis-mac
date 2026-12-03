import AppKit
import UniformTypeIdentifiers

/// Tables and data, for people who write code: CSV ↔ JSON, and a file turned
/// into a data URI.
///
/// Nothing here uses `JSONSerialization`. It forgets the order of an object's
/// keys, and for a conversion to CSV the key order *is* the column order: a
/// file whose columns come out shuffled is a file someone has to fix by hand.
/// So JSON is read and written by the small parser below, which keeps keys in
/// the order the file gives them.
enum DataJobs {

    /// What the data ring is shown for.
    nonisolated static let extensions: Set<String> = ["csv", "tsv", "json"]

    enum Format: Equatable {
        /// `indent == false` is one line, for a payload rather than a reader.
        case json(indent: Bool)
        /// `excel` is the dialect a French Excel opens without asking:
        /// semicolons, CRLF, and a byte-order mark so accents survive.
        case csv(separator: Character, excel: Bool)

        var ext: String {
            switch self {
            case .json: return "json"
            case let .csv(separator, _): return separator == "\t" ? "tsv" : "csv"
            }
        }
    }

    // MARK: - Converting

    enum Failure: Error, Equatable {
        case unreadable
        case badJSON(String)
        /// JSON that is valid but is not a list of rows.
        case notTabular
        case empty

        var message: String {
            switch self {
            case .unreadable:        return L("Data: the file could not be read")
            case let .badJSON(where_): return L("JSON: invalid file (%@)", where_)
            case .notTabular:        return L("JSON: not a list of rows, no table to make")
            case .empty:             return L("Data: the file is empty")
            }
        }
    }

    static func convert(_ url: URL, to format: Format, output: URL) -> Result<URL, Failure> {
        guard let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
        let input: JSONValue
        if url.pathExtension.lowercased() == "json" {
            guard let text = decode(data) else { return .failure(.unreadable) }
            do { input = try JSONParser.parse(text) } catch let error as JSONParser.Failure {
                return .failure(.badJSON(error.position))
            } catch { return .failure(.unreadable) }
        } else {
            guard let text = decode(data) else { return .failure(.unreadable) }
            let rows = CSV.parse(text, separator: url.pathExtension.lowercased() == "tsv"
                                    ? "\t" : CSV.guessSeparator(text))
            guard !rows.isEmpty else { return .failure(.empty) }
            input = records(from: rows)
        }

        let out: Data
        switch format {
        case let .json(indent):
            out = Data((JSONWriter.write(input, indent: indent) + "\n").utf8)
        case let .csv(separator, excel):
            guard let table = table(from: input) else { return .failure(.notTabular) }
            let text = CSV.write(table, separator: separator,
                                 newline: excel ? "\r\n" : "\n")
            out = (excel ? Data([0xEF, 0xBB, 0xBF]) : Data()) + Data(text.utf8)
        }
        guard (try? out.write(to: output, options: .atomic)) != nil else {
            return .failure(.unreadable)
        }
        return .success(output)
    }

    /// UTF-8 first, with or without a BOM. Then Windows-1252, which is what a
    /// CSV saved by a French Excel is; Latin-1 last, because it decodes any
    /// byte sequence at all.
    static func decode(_ data: Data) -> String? {
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        return String(data: bytes, encoding: .utf8)
            ?? String(data: bytes, encoding: .windowsCP1252)
            ?? String(data: bytes, encoding: .isoLatin1)
    }

    // MARK: - Rows ↔ records

    /// The first row names the columns. A blank or repeated name would make
    /// two columns collide in an object, so each gets one of its own.
    static func records(from rows: [[String]]) -> JSONValue {
        var header: [String] = []
        var seen: [String: Int] = [:]
        let width = rows.map(\.count).max() ?? 0
        for index in 0..<width {
            var name = index < rows[0].count
                ? rows[0][index].trimmingCharacters(in: .whitespaces) : ""
            if name.isEmpty { name = "column\(index + 1)" }
            if let count = seen[name] {
                seen[name] = count + 1
                name += "_\(count + 1)"
            } else {
                seen[name] = 1
            }
            header.append(name)
        }
        let body = rows.dropFirst().map { row -> JSONValue in
            .object(header.enumerated().map { index, name in
                (name, typed(index < row.count ? row[index] : ""))
            })
        }
        return .array(Array(body))
    }

    /// A cell becomes a number or a boolean only when nothing is lost on the
    /// way: "007", "1e3" and a 20-digit account number stay text, because as
    /// numbers they would come back as 7, 1000 and a rounded float.
    static func typed(_ cell: String) -> JSONValue {
        switch cell {
        case "true":  return .bool(true)
        case "false": return .bool(false)
        default: break
        }
        guard cell.count <= 15,
              cell.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?$"#,
                         options: .regularExpression) != nil else {
            return .string(cell)
        }
        return .number(cell)
    }

    /// Rows for a CSV: a list of objects, a list of lists, or a list of plain
    /// values. A single object is one row. Anything nested goes in its cell as
    /// compact JSON, so nothing is dropped on the way.
    static func table(from value: JSONValue) -> [[String]]? {
        let items: [JSONValue]
        switch value {
        case let .array(list): items = list
        case .object: items = [value]
        default: return nil
        }
        guard !items.isEmpty else { return nil }

        if items.allSatisfy({ if case .object = $0 { return true }; return false }) {
            var columns: [String] = []
            var known = Set<String>()
            for case let .object(pairs) in items {
                for (key, _) in pairs where known.insert(key).inserted { columns.append(key) }
            }
            var rows = [columns]
            for case let .object(pairs) in items {
                var values: [String: JSONValue] = [:]
                for (key, value) in pairs { values[key] = value }
                rows.append(columns.map { values[$0].map(cell) ?? "" })
            }
            return rows
        }
        if items.allSatisfy({ if case .array = $0 { return true }; return false }) {
            return items.map { item in
                guard case let .array(cells) = item else { return [] }
                return cells.map(cell)
            }
        }
        return [["value"]] + items.map { [cell($0)] }
    }

    private static func cell(_ value: JSONValue) -> String {
        switch value {
        case let .string(text): return text
        case let .number(raw):  return raw
        case let .bool(flag):   return flag ? "true" : "false"
        case .null:             return ""
        case .array, .object:   return JSONWriter.write(value, indent: false)
        }
    }

    // MARK: - Data URI

    enum URIStyle: Equatable {
        case bare, css, img
    }

    /// Above this, a data URI stops being a convenience: it is a file pasted
    /// into a stylesheet, and the browser can no longer cache it on its own.
    static let heavyURI = 32 * 1_024
    /// Above this, nothing is copied: no editor wants 20 MB on one line.
    static let maxURISource = 10 * 1_024 * 1_024

    static func mimeType(for url: URL) -> String {
        if url.pathExtension.lowercased() == "svg" { return "image/svg+xml" }
        return UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
    }

    static func dataURI(_ url: URL, style: URIStyle) -> String? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= maxURISource,
              let data = try? Data(contentsOf: url) else { return nil }
        let uri = "data:\(mimeType(for: url));base64,\(data.base64EncodedString())"
        switch style {
        case .bare: return uri
        case .css:  return "url(\"\(uri)\")"
        case .img:
            let alt = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "\"", with: "&quot;")
            return "<img src=\"\(uri)\" alt=\"\(alt)\">"
        }
    }
}

// MARK: - CSV

enum CSV {

    /// The separator the header line uses most, outside quotes. A comma wins a
    /// tie: it is the format's own.
    static func guessSeparator(_ text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        for char in text {
            if char == "\"" { quoted.toggle(); continue }
            if !quoted, char == "\n" || char == "\r" { break }
            if !quoted, counts[char] != nil { counts[char]! += 1 }
        }
        let best = counts.max { a, b in
            a.value != b.value ? a.value < b.value : a.key != ","
        }
        return (best?.value ?? 0) > 0 ? best!.key : ","
    }

    /// RFC 4180, and the usual departures from it: LF or CR alone as line
    /// ends, a byte-order mark, a last line with no newline.
    static func parse(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text.unicodeScalars.map(Character.init))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var index = 0
        var touched = false

        func endField() { row.append(field); field = ""; touched = true }
        func endRow() {
            endField()
            // A blank line is not a row of one empty cell.
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
            touched = false
        }

        while index < chars.count {
            let char = chars[index]
            if quoted {
                if char == "\"" {
                    if index + 1 < chars.count, chars[index + 1] == "\"" {
                        field.append("\""); index += 1
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(char)
                }
            } else if char == "\"" && field.isEmpty {
                quoted = true
                touched = true
            } else if char == separator {
                endField()
            } else if char == "\r" || char == "\n" || char == "\r\n" {
                endRow()
                if char == "\r", index + 1 < chars.count, chars[index + 1] == "\n" { index += 1 }
            } else {
                field.append(char)
                touched = true
            }
            index += 1
        }
        if touched || !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    static func write(_ rows: [[String]], separator: Character, newline: String) -> String {
        rows.map { row in
            row.map { quote($0, separator: separator) }.joined(separator: String(separator))
        }.joined(separator: newline) + newline
    }

    private static func quote(_ field: String, separator: Character) -> String {
        let needs = field.contains(separator) || field.contains("\"")
            || field.contains("\n") || field.contains("\r")
            || field.hasPrefix(" ") || field.hasSuffix(" ")
        guard needs else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

// MARK: - JSON, keeping key order

indirect enum JSONValue: Equatable {
    case object([(String, JSONValue)])
    case array([JSONValue])
    case string(String)
    /// As written in the source: "1.50" stays "1.50", a 20-digit id stays
    /// exact. Converting to Double would change both.
    case number(String)
    case bool(Bool)
    case null

    static func == (a: JSONValue, b: JSONValue) -> Bool {
        switch (a, b) {
        case let (.object(x), .object(y)):
            return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        case let (.array(x), .array(y)): return x == y
        case let (.string(x), .string(y)): return x == y
        case let (.number(x), .number(y)): return x == y
        case let (.bool(x), .bool(y)): return x == y
        case (.null, .null): return true
        default: return false
        }
    }
}

enum JSONParser {

    struct Failure: Error {
        /// "line 3, column 14", for the message.
        let position: String
    }

    static func parse(_ text: String) throws -> JSONValue {
        var parser = State(Array(text.utf8))
        parser.skipSpace()
        if parser.peek == 0xEF { parser.index += 3 }   // a BOM left in place
        let value = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.index == parser.bytes.count else { throw parser.fail() }
        return value
    }

    private struct State {
        let bytes: [UInt8]
        var index = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }

        var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

        func fail() -> Failure {
            var line = 1, column = 1
            for byte in bytes[..<min(index, bytes.count)] {
                if byte == 0x0A { line += 1; column = 1 } else { column += 1 }
            }
            return Failure(position: L("line %d, column %d", line, column))
        }

        mutating func skipSpace() {
            while let byte = peek, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D {
                index += 1
            }
        }

        mutating func expect(_ literal: String) throws {
            for byte in literal.utf8 {
                guard peek == byte else { throw fail() }
                index += 1
            }
        }

        mutating func value(depth: Int) throws -> JSONValue {
            // A hostile file nested ten thousand deep would otherwise blow the
            // stack, and a crash is a worse answer than a refusal.
            guard depth < 512 else { throw fail() }
            skipSpace()
            switch peek {
            case UInt8(ascii: "{"):
                index += 1
                var pairs: [(String, JSONValue)] = []
                skipSpace()
                if peek == UInt8(ascii: "}") { index += 1; return .object(pairs) }
                while true {
                    skipSpace()
                    guard peek == UInt8(ascii: "\"") else { throw fail() }
                    let key = try string()
                    skipSpace()
                    try expect(":")
                    pairs.append((key, try value(depth: depth + 1)))
                    skipSpace()
                    if peek == UInt8(ascii: ",") { index += 1; continue }
                    if peek == UInt8(ascii: "}") { index += 1; return .object(pairs) }
                    throw fail()
                }
            case UInt8(ascii: "["):
                index += 1
                var items: [JSONValue] = []
                skipSpace()
                if peek == UInt8(ascii: "]") { index += 1; return .array(items) }
                while true {
                    items.append(try value(depth: depth + 1))
                    skipSpace()
                    if peek == UInt8(ascii: ",") { index += 1; continue }
                    if peek == UInt8(ascii: "]") { index += 1; return .array(items) }
                    throw fail()
                }
            case UInt8(ascii: "\""):
                return .string(try string())
            case UInt8(ascii: "t"): try expect("true");  return .bool(true)
            case UInt8(ascii: "f"): try expect("false"); return .bool(false)
            case UInt8(ascii: "n"): try expect("null");  return .null
            default:
                return try number()
            }
        }

        mutating func number() throws -> JSONValue {
            let start = index
            func digits() -> Bool {
                let from = index
                while let byte = peek, (0x30...0x39).contains(byte) { index += 1 }
                return index > from
            }
            if peek == UInt8(ascii: "-") { index += 1 }
            if peek == UInt8(ascii: "0") { index += 1 } else if !digits() { throw fail() }
            if peek == UInt8(ascii: ".") { index += 1; guard digits() else { throw fail() } }
            if peek == UInt8(ascii: "e") || peek == UInt8(ascii: "E") {
                index += 1
                if peek == UInt8(ascii: "+") || peek == UInt8(ascii: "-") { index += 1 }
                guard digits() else { throw fail() }
            }
            return .number(String(decoding: bytes[start..<index], as: UTF8.self))
        }

        mutating func string() throws -> String {
            index += 1   // the opening quote
            var out = [UInt8]()
            while let byte = peek {
                index += 1
                switch byte {
                case UInt8(ascii: "\""):
                    return String(decoding: out, as: UTF8.self)
                case UInt8(ascii: "\\"):
                    guard let escape = peek else { throw fail() }
                    index += 1
                    switch escape {
                    case UInt8(ascii: "\""): out.append(0x22)
                    case UInt8(ascii: "\\"): out.append(0x5C)
                    case UInt8(ascii: "/"):  out.append(0x2F)
                    case UInt8(ascii: "b"):  out.append(0x08)
                    case UInt8(ascii: "f"):  out.append(0x0C)
                    case UInt8(ascii: "n"):  out.append(0x0A)
                    case UInt8(ascii: "r"):  out.append(0x0D)
                    case UInt8(ascii: "t"):  out.append(0x09)
                    case UInt8(ascii: "u"):
                        var code = try hex4()
                        // A surrogate pair is two escapes for one character.
                        if (0xD800...0xDBFF).contains(code),
                           peek == UInt8(ascii: "\\"), index + 1 < bytes.count,
                           bytes[index + 1] == UInt8(ascii: "u") {
                            index += 2
                            let low = try hex4()
                            if (0xDC00...0xDFFF).contains(low) {
                                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                            }
                        }
                        let scalar = Unicode.Scalar(code) ?? "\u{FFFD}"
                        out.append(contentsOf: Array(String(Character(scalar)).utf8))
                    default:
                        throw fail()
                    }
                case 0x00...0x1F:
                    // A raw newline inside a string: not JSON, whatever a
                    // lenient reader would make of it.
                    index -= 1
                    throw fail()
                default:
                    out.append(byte)
                }
            }
            throw fail()
        }

        mutating func hex4() throws -> UInt32 {
            guard index + 4 <= bytes.count,
                  let code = UInt32(String(decoding: bytes[index..<index + 4], as: UTF8.self),
                                    radix: 16) else { throw fail() }
            index += 4
            return code
        }
    }
}

enum JSONWriter {

    static func write(_ value: JSONValue, indent: Bool) -> String {
        var out = ""
        emit(value, indent: indent, level: 0, into: &out)
        return out
    }

    private static func emit(_ value: JSONValue, indent: Bool, level: Int, into out: inout String) {
        let pad = indent ? String(repeating: "  ", count: level + 1) : ""
        let close = indent ? String(repeating: "  ", count: level) : ""
        let newline = indent ? "\n" : ""
        switch value {
        case let .object(pairs):
            guard !pairs.isEmpty else { out += "{}"; return }
            out += "{" + newline
            for (index, (key, item)) in pairs.enumerated() {
                out += pad + quoted(key) + (indent ? ": " : ":")
                emit(item, indent: indent, level: level + 1, into: &out)
                out += (index < pairs.count - 1 ? "," : "") + newline
            }
            out += close + "}"
        case let .array(items):
            guard !items.isEmpty else { out += "[]"; return }
            out += "[" + newline
            for (index, item) in items.enumerated() {
                out += pad
                emit(item, indent: indent, level: level + 1, into: &out)
                out += (index < items.count - 1 ? "," : "") + newline
            }
            out += close + "]"
        case let .string(text): out += quoted(text)
        case let .number(raw):  out += raw
        case let .bool(flag):   out += flag ? "true" : "false"
        case .null:             out += "null"
        }
    }

    private static func quoted(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}
