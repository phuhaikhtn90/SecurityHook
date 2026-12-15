import Foundation

enum OfficeText {
    private static let maxParts = 2048
    private static let maxXMLBytes = 2 * 1024 * 1024
    private static let maxTextBytes = 512 * 1024

    static let extensions: Set<String> = ["docx", "xlsx", "pptx"]

    static func extract(_ data: Data, extension ext: String) -> [String]? {
        guard let parts = readParts(data, extension: ext),
              parts["[Content_Types].xml"]?.root == "Types" else { return nil }
        let main: [String: String] = ["docx": "word/document.xml", "xlsx": "xl/workbook.xml", "pptx": "ppt/presentation.xml"]
        let root: [String: String] = ["docx": "document", "xlsx": "workbook", "pptx": "presentation"]
        guard let mainPath = main[ext], parts[mainPath]?.root == root[ext] else { return nil }

        var remaining = maxTextBytes
        var result: [String] = []
        func append(_ text: String) -> Bool {
            remaining -= text.utf8.count
            guard remaining >= 0, !text.contains("\0") else { return false }
            result.append(text)
            return true
        }

        let shared = parts["xl/sharedStrings.xml"]?.strings ?? []
        for path in parts.keys.sorted() {
            guard let parser = parts[path], parser.paragraphs.allSatisfy(append) else { return nil }
            for row in parser.rows {
                var cells: [String] = []
                for cell in row {
                    if cell.type == "s" {
                        guard let index = Int(cell.text), shared.indices.contains(index) else { return nil }
                        cells.append(shared[index])
                    } else {
                        cells.append(cell.text)
                    }
                }
                guard append(cells.joined(separator: " : ")) else { return nil }
            }
        }
        return result
    }

    private static func includes(_ path: String, extension ext: String) -> Bool {
        if path == "[Content_Types].xml" { return true }
        guard path.hasSuffix(".xml") else { return false }
        switch ext {
        case "docx":
            return ["word/document", "word/header", "word/footer", "word/comments", "word/footnotes", "word/endnotes"]
                .contains { path.hasPrefix($0) }
        case "xlsx":
            return path == "xl/workbook.xml" || path == "xl/sharedStrings.xml"
                || path.hasPrefix("xl/worksheets/sheet") || path.hasPrefix("xl/comments")
        case "pptx":
            return path == "ppt/presentation.xml" || path.hasPrefix("ppt/slides/slide")
                || path.hasPrefix("ppt/notesSlides/notesSlide") || path.hasPrefix("ppt/comments/")
        default:
            return false
        }
    }

    private static func readParts(_ data: Data, extension ext: String) -> [String: Part]? {
        return data.withUnsafeBytes { buffer in
            guard let archive = archive_read_new() else { return nil }
            defer { archive_read_free(archive) }
            guard archive_read_support_format_zip(archive) == 0,
                  archive_read_open_memory(archive, buffer.baseAddress, buffer.count) == 0 else { return nil }
            var parts: [String: Part] = [:]
            var remaining = maxXMLBytes
            var chunk = [UInt8](repeating: 0, count: 16384)
            for _ in 0..<maxParts {
                var entry: OpaquePointer?
                let status = archive_read_next_header(archive, &entry)
                if status == 1 { return parts } // ARCHIVE_EOF
                guard status == 0, let entry, archive_entry_is_encrypted(entry) == 0,
                      let raw = archive_entry_pathname(entry), let path = String(validatingUTF8: raw) else { return nil }
                guard includes(path, extension: ext) else {
                    guard archive_read_data_skip(archive) == 0 else { return nil }
                    continue
                }
                guard parts[path] == nil else { return nil }
                var xml = Data()
                while true {
                    let count = chunk.withUnsafeMutableBytes { archive_read_data(archive, $0.baseAddress, $0.count) }
                    guard count >= 0, count <= remaining else { return nil }
                    if count == 0 { break }
                    xml.append(contentsOf: chunk.prefix(count))
                    remaining -= count
                }
                guard let text = String(data: xml, encoding: .utf8), !text.contains("\0"),
                      !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY") else { return nil }
                let part = Part()
                let parser = XMLParser(data: xml)
                parser.shouldProcessNamespaces = true
                parser.shouldResolveExternalEntities = false
                parser.delegate = part
                guard parser.parse() else { return nil }
                parts[path] = part
            }
            return nil
        }
    }

    private final class Part: NSObject, XMLParserDelegate {
        struct Cell {
            var type: String
            var text = ""
        }

        var root: String?
        var paragraphs: [String] = []
        var strings: [String] = []
        var rows: [[Cell]] = []
        private var row: [Cell] = []
        private var cell: Cell?
        private var paragraph: String?
        private var sharedString: String?
        private var inText = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if root == nil { root = name }
            switch name {
            case "p": paragraph = ""
            case "si": sharedString = ""
            case "c" where root == "worksheet": cell = Cell(type: attributes["t"] ?? "")
            case "t", "v", "text": inText = true
            case "tab", "br": paragraph?.append(" ")
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) {
            guard inText else { return }
            if cell != nil { cell?.text.append(text) }
            else if sharedString != nil { sharedString?.append(text) }
            else if paragraph != nil { paragraph?.append(text) }
            else { paragraphs.append(text) }
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            guard let text = String(data: block, encoding: .utf8) else {
                parser.abortParsing()
                return
            }
            self.parser(parser, foundCharacters: text)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "p": if let paragraph { paragraphs.append(paragraph); self.paragraph = nil }
            case "si": if let sharedString { strings.append(sharedString); self.sharedString = nil }
            case "c": if let cell { row.append(cell); self.cell = nil }
            case "row": if !row.isEmpty { rows.append(row); row.removeAll(keepingCapacity: true) }
            case "t", "v", "text": inText = false
            default: break
            }
        }
    }
}
