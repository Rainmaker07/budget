import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

enum ReportExportError: LocalizedError {
    case pdfNotOnMac
    case amountsHidden
    var errorDescription: String? {
        switch self {
        case .pdfNotOnMac: "PDF export comes to the Mac later. Export CSV instead."
        case .amountsHidden: "Amounts are hidden. Turn off Hide amounts to export."
        }
    }
}

/// A report as plain tables, for PDF and CSV export.
struct ReportDocument {
    struct Table {
        var title: String
        var header: [String]
        var rows: [[String]]
    }

    var title: String
    var subtitle: String
    var tables: [Table]

    /// Exports are built from the text on screen, so they'd hold ••• while
    /// amounts are hidden.
    private static func requireVisibleAmounts() throws {
        if PrivacyMode.shared.isOn { throw ReportExportError.amountsHidden }
    }

    /// A CSV file with every table one after another.
    func csvFile() throws -> URL {
        try Self.requireVisibleAmounts()
        var parts: [String] = []
        for table in tables {
            parts.append(CSVTable.write(header: [table.title], rows: []))
            parts.append(CSVTable.write(header: table.header, rows: table.rows))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).csv")
        try parts.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// An A4 PDF with the title and every table.
    @MainActor
    func pdfFile() throws -> URL {
        try Self.requireVisibleAmounts()
        #if os(iOS)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).pdf")
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let titleFont = UIFont.systemFont(ofSize: 22, weight: .bold)
        let headingFont = UIFont.systemFont(ofSize: 14, weight: .semibold)
        let bodyFont = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let boldFont = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let gray = UIColor.darkGray

        try renderer.writePDF(to: url) { context in
            var y = margin
            func newPage() {
                context.beginPage()
                y = margin
            }
            func draw(_ text: String, font: UIFont, color: UIColor = .black, x: CGFloat, width: CGFloat,
                      align: NSTextAlignment = .left) -> CGFloat {
                let style = NSMutableParagraphStyle()
                style.alignment = align
                style.lineBreakMode = .byTruncatingTail
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
                let height = ceil(font.lineHeight) + 2
                (text as NSString).draw(in: CGRect(x: x, y: y, width: width, height: height), withAttributes: attributes)
                return height
            }

            newPage()
            y += draw(title, font: titleFont, x: margin, width: page.width - margin * 2) + 2
            y += draw(subtitle, font: bodyFont, color: gray, x: margin, width: page.width - margin * 2)
            y += draw("Tides \(AppInfo.version) · \(Date.now.formatted(date: .abbreviated, time: .shortened))",
                      font: bodyFont, color: gray, x: margin, width: page.width - margin * 2) + 14

            for table in tables {
                if y > page.height - margin - 80 { newPage() }
                y += draw(table.title, font: headingFont, x: margin, width: page.width - margin * 2) + 4
                let columns = max(table.header.count, 1)
                let width = page.width - margin * 2
                let first = columns > 1 ? width * 0.4 : width
                let other = columns > 1 ? (width - first) / CGFloat(columns - 1) : 0
                func row(_ cells: [String], font: UIFont) {
                    if y > page.height - margin - 16 { newPage() }
                    var x = margin
                    var height: CGFloat = 0
                    for (index, cell) in cells.enumerated() {
                        let w = index == 0 ? first : other
                        height = max(height, draw(cell, font: font, x: x, width: w - 6, align: index == 0 ? .left : .right))
                        x += w
                    }
                    y += height
                }
                row(table.header, font: boldFont)
                for cells in table.rows { row(cells, font: bodyFont) }
                y += 14
            }
        }
        return url
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileName).pdf")
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        guard let pdf = CGContext(url as CFURL, mediaBox: &page, nil) else { throw ReportExportError.pdfNotOnMac }
        let titleFont = NSFont.systemFont(ofSize: 22, weight: .bold)
        let headingFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        let bodyFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let boldFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let gray = NSColor.darkGray
        var y = margin
        var open = false
        func newPage() {
            if open { NSGraphicsContext.restoreGraphicsState(); pdf.endPDFPage() }
            pdf.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            // Top-down coordinates like the iPhone version.
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)
            pdf.translateBy(x: 0, y: page.height)
            pdf.scaleBy(x: 1, y: -1)
            open = true
            y = margin
        }
        func draw(_ text: String, font: NSFont, color: NSColor = .black, x: CGFloat, width: CGFloat,
                  align: NSTextAlignment = .left) -> CGFloat {
            let style = NSMutableParagraphStyle()
            style.alignment = align
            style.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
            let height = ceil(font.boundingRectForFont.height) + 2
            (text as NSString).draw(in: CGRect(x: x, y: y, width: width, height: height), withAttributes: attributes)
            return height
        }

        newPage()
        y += draw(title, font: titleFont, x: margin, width: page.width - margin * 2) + 2
        y += draw(subtitle, font: bodyFont, color: gray, x: margin, width: page.width - margin * 2)
        y += draw("Tides \(AppInfo.version) · \(Date.now.formatted(date: .abbreviated, time: .shortened))",
                  font: bodyFont, color: gray, x: margin, width: page.width - margin * 2) + 14
        for table in tables {
            if y > page.height - margin - 80 { newPage() }
            y += draw(table.title, font: headingFont, x: margin, width: page.width - margin * 2) + 4
            let columns = max(table.header.count, 1)
            let width = page.width - margin * 2
            let first = columns > 1 ? width * 0.4 : width
            let other = columns > 1 ? (width - first) / CGFloat(columns - 1) : 0
            func row(_ cells: [String], font: NSFont) {
                if y > page.height - margin - 16 { newPage() }
                var x = margin
                var height: CGFloat = 0
                for (index, cell) in cells.enumerated() {
                    let w = index == 0 ? first : other
                    height = max(height, draw(cell, font: font, x: x, width: w - 6, align: index == 0 ? .left : .right))
                    x += w
                }
                y += height
            }
            row(table.header, font: boldFont)
            for cells in table.rows { row(cells, font: bodyFont) }
            y += 14
        }
        if open { NSGraphicsContext.restoreGraphicsState(); pdf.endPDFPage() }
        pdf.closePDF()
        return url
        #endif
    }

    private var fileName: String {
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "Tides \(safe) \(Date.now.formatted(.iso8601.year().month().day()))"
    }
}

/// A toolbar menu that exports a report as PDF or CSV.
struct ReportExportMenu: View {
    var document: () -> ReportDocument
    @State private var shared: SharedFile?
    @State private var error: String?

    var body: some View {
        Menu {
            Button("Export PDF", systemImage: "doc.richtext") { share { try document().pdfFile() } }
            Button("Export CSV", systemImage: "tablecells") { share { try document().csvFile() } }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .accessibilityLabel("Export report")
        .sheet(item: $shared) { file in ShareSheet(items: [file.url]) }
        .alert("Couldn't export", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func share(_ make: () throws -> URL) {
        do { shared = SharedFile(url: try make()) } catch { self.error = error.localizedDescription }
    }
}
