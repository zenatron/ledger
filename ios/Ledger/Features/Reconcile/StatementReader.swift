import JavaScriptCore
import PDFKit
import UIKit

/// Reads a bank statement on the phone, as the web reads it in the browser:
/// the document never leaves the device, only the rows found in it.
///
/// PDFKit gives each character's place on the page; those are grouped into
/// runs of text the way pdf.js reports them, and handed to the web's own
/// parser (`statement-reader.js`, bundled from src/lib/domain/reconcile) in
/// JavaScriptCore. So the phone finds exactly the rows the browser would.
enum StatementReader {
    struct Row: Decodable, Hashable {
        let date: String
        let amount: String
        let description: String
        let page: Int
    }

    struct Reading: Decodable {
        let rows: [Row]
        let confidence: String
        let skipped: Int
        let csv: String
    }

    struct Result {
        let reading: Reading
        let pageCount: Int
        /// A picture of a statement: no text to read, only pages to look at.
        let isScanned: Bool
    }

    enum Failure: LocalizedError {
        case unreadable, parser
        var errorDescription: String? {
            switch self {
            case .unreadable: "That PDF couldn't be opened. If it's password-protected, save an unlocked copy first."
            case .parser: "The statement reader couldn't start."
            }
        }
    }

    /// A page with almost no text is a picture of a page (the web's threshold).
    private static let scannedTextChars = 40

    static func read(_ url: URL) throws -> Result {
        guard let doc = PDFDocument(url: url), !doc.isLocked else { throw Failure.unreadable }
        var items: [TextItem] = []
        for n in 0..<doc.pageCount {
            guard let page = doc.page(at: n) else { continue }
            items += runs(on: page, number: n + 1)
        }
        let chars = items.reduce(0) { $0 + $1.text.trimmingCharacters(in: .whitespaces).count }
        let reading = try parse(items)
        return Result(reading: reading, pageCount: doc.pageCount, isScanned: chars < scannedTextChars)
    }

    /// The first `limit` pages as JPEGs, for the model to read a scanned statement.
    static func renderPages(_ url: URL, limit: Int) -> [Data] {
        guard let doc = PDFDocument(url: url) else { return [] }
        return (0..<min(doc.pageCount, limit)).compactMap { n in
            guard let page = doc.page(at: n) else { return nil }
            let box = page.bounds(for: .mediaBox)
            let scale = 2000 / max(box.width, box.height)
            let size = CGSize(width: box.width * scale, height: box.height * scale)
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.cgContext.translateBy(x: 0, y: size.height)
                ctx.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: ctx.cgContext)
            }
            return image.jpegData(compressionQuality: 0.92)
        }
    }

    // MARK: text runs

    struct TextItem: Encodable {
        let text: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let fontSize: Double
        let page: Int
    }

    /// Characters grouped into runs: a new run at a line break, a change of
    /// line, or a gap wider than a word space (a new column).
    static func runs(on page: PDFPage, number: Int) -> [TextItem] {
        guard let string = page.string as NSString?, string.length > 0 else { return [] }
        let pageHeight = page.bounds(for: .mediaBox).height
        var out: [TextItem] = []
        var text = ""
        var minX = 0.0, maxX = 0.0, baseline = 0.0, height = 0.0
        var pendingSpace = false

        func flush() {
            let t = text.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty {
                out.append(TextItem(text: t, x: minX, y: Double(pageHeight) - baseline, width: maxX - minX,
                                    height: height, fontSize: height, page: number))
            }
            text = ""
            pendingSpace = false
        }

        for i in 0..<string.length {
            let ch = string.character(at: i)
            guard let scalar = Unicode.Scalar(ch) else { continue }
            if CharacterSet.newlines.contains(scalar) { flush(); continue }
            if CharacterSet.whitespaces.contains(scalar) { pendingSpace = !text.isEmpty; continue }
            // A one-character selection, not characterBounds(at:): the
            // latter's index drifts from page.string's at every line break
            // and inserted space, which the selection's doesn't.
            guard let sel = page.selection(for: NSRange(location: i, length: 1)) else { continue }
            let b = sel.bounds(for: page)
            guard b.width > 0 || b.height > 0 else { continue }
            if !text.isEmpty {
                let sameLine = abs(Double(b.minY) - baseline) <= max(height, 1) * 0.5
                let gap = Double(b.minX) - maxX
                if !sameLine || gap > max(height, 1) * 0.9 { flush() }
            }
            if text.isEmpty {
                minX = Double(b.minX)
                maxX = Double(b.maxX)
                baseline = Double(b.minY)
                height = Double(b.height)
            } else if pendingSpace {
                text += " "
            }
            pendingSpace = false
            text += String(Character(scalar))
            maxX = max(maxX, Double(b.maxX))
            height = max(height, Double(b.height))
        }
        flush()
        return out
    }

    // MARK: the web's parser

    private static func call(_ name: String, _ input: String) throws -> String {
        guard let url = Bundle.main.url(forResource: "statement-reader", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8),
              let ctx = JSContext() else { throw Failure.parser }
        ctx.evaluateScript(script)
        guard let fn = ctx.objectForKeyedSubscript(name), !fn.isUndefined,
              let out = fn.call(withArguments: [input])?.toString() else { throw Failure.parser }
        return out
    }

    private static func parse(_ items: [TextItem]) throws -> Reading {
        let out = try call("readStatement", String(decoding: try JSONEncoder().encode(items), as: UTF8.self))
        guard let reading = try? JSONDecoder().decode(Reading.self, from: Data(out.utf8)) else { throw Failure.parser }
        return reading
    }

    /// Rows a person accepted, as the CSV the server takes (the web's own writer).
    static func csv(_ rows: [Row]) throws -> String {
        struct Out: Encodable { let date: String; let amount: String; let description: String; let page: Int }
        let json = try JSONEncoder().encode(rows.map { Out(date: $0.date, amount: $0.amount, description: $0.description, page: $0.page) })
        return try call("statementCsv", String(decoding: json, as: UTF8.self))
    }
}
