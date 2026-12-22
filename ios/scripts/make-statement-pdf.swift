// Regenerates LedgerUITests/Fixtures/uitest-statement.pdf, a text-layer bank
// statement for the Reconcile UI test:  swift scripts/make-statement-pdf.swift <out.pdf>

import CoreGraphics
import CoreText
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments[1])
var box = CGRect(x: 0, y: 0, width: 612, height: 792)
let ctx = CGContext(out as CFURL, mediaBox: &box, nil)!
ctx.beginPDFPage(nil)
func draw(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 10, bold: Bool = false) {
    let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
    let line = CTLineCreateWithAttributedString(attr)
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, ctx)
}
let f = DateFormatter(); f.dateFormat = "MM/dd/yyyy"
let today = Date()
draw("FIRST EXAMPLE BANK", 50, 740, size: 16, bold: true)
draw("Account statement  ·  Card ending 4242", 50, 720, size: 11)
draw("Date", 50, 680, bold: true); draw("Description", 140, 680, bold: true); draw("Amount", 480, 680, bold: true)
let rows: [(Int, String, String)] = [(-2, "UITEST BAKERY", "-6.75"), (-1, "UITEST HARDWARE STORE", "-23.40"), (0, "UITEST CINEMA", "-14.00")]
var y: CGFloat = 660
for (d, desc, amt) in rows {
    draw(f.string(from: today.addingTimeInterval(Double(d) * 86400)), 50, y)
    draw(desc, 140, y)
    draw(amt, 480, y)
    y -= 18
}
draw("Closing balance", 140, y - 20, bold: true); draw("1,234.56", 480, y - 20, bold: true)
ctx.endPDFPage()
ctx.closePDF()
print("ok")
