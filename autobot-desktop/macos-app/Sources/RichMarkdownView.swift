import AppKit
import SwiftUI

// MARK: - Enterprise Rich Markdown Renderer (Zero @State macros, zero external deps)

enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case bulletList(id: Int, items: [String])
    case orderedList(id: Int, items: [(Int, String)])
    case table(id: Int, headers: [String], rows: [[String]])
    case codeBlock(id: Int, language: String, code: String)
    case blockquote(id: Int, text: String)
    case divider(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .bulletList(let id, _),
             .orderedList(let id, _),
             .table(let id, _, _),
             .codeBlock(let id, _, _),
             .blockquote(let id, _),
             .divider(let id):
            return id
        }
    }
}

enum MarkdownParser {
    /// Strip internal OpenAI/model citation artifacts like 【id†screenshot】 or 【4:0†source】
    static func sanitize(_ raw: String) -> String {
        raw.replacingOccurrences(of: "【[^】]*】", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    static func parse(_ raw: String) -> [MarkdownBlock] {
        let cleaned = sanitize(raw)
        let lines = cleaned.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0
        var nextId = 0

        func makeId() -> Int {
            defer { nextId += 1 }
            return nextId
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.codeBlock(id: makeId(), language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Horizontal divider
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider(id: makeId()))
                i += 1
                continue
            }

            // 3. ATX Heading (# .. ####)
            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(id: makeId(), level: heading.0, text: heading.1))
                i += 1
                continue
            }

            // 4. Pipe Table (header row + separator row like |---|---|)
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                    var cells = splitTableRow(rowTrim)
                    while cells.count < headers.count { cells.append("") }
                    rows.append(Array(cells.prefix(max(headers.count, 1))))
                    i += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(id: makeId(), headers: headers, rows: rows))
                    continue
                }
            }

            // 5. Blockquote
            if trimmed.hasPrefix(">") {
                var qLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if !t.hasPrefix(">") { break }
                    qLines.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.blockquote(id: makeId(), text: qLines.joined(separator: "\n")))
                continue
            }

            // 6. Unordered bullet list
            if isBulletLine(trimmed) {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let body = stripBulletPrefix(t) {
                        items.append(body)
                        i += 1
                    } else if !t.isEmpty && !isBlockBoundary(lines, at: i) && !items.isEmpty {
                        items[items.count - 1] += " " + t
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(id: makeId(), items: items))
                continue
            }

            // 7. Ordered numbered list
            if let firstOrd = parseOrderedLine(trimmed) {
                var items: [(Int, String)] = [firstOrd]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let ord = parseOrderedLine(t) {
                        items.append(ord)
                        i += 1
                    } else if !t.isEmpty && !isBlockBoundary(lines, at: i) {
                        items[items.count - 1].1 += " " + t
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(id: makeId(), items: items))
                continue
            }

            // 8. Paragraph (collect contiguous plain lines)
            var pLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let t = lines[i].trimmingCharacters(in: .whitespaces)
                if t.isEmpty || isBlockBoundary(lines, at: i) { break }
                pLines.append(t)
                i += 1
            }
            blocks.append(.paragraph(id: makeId(), text: pLines.joined(separator: "\n")))
        }

        return blocks
    }

    private static func isBlockBoundary(_ lines: [String], at idx: Int) -> Bool {
        let t = lines[idx].trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("```") || t.hasPrefix(">") || t == "---" || t == "***" || t == "___" { return true }
        if parseHeading(t) != nil || isBulletLine(t) || parseOrderedLine(t) != nil { return true }
        if t.contains("|") && idx + 1 < lines.count && isTableSeparator(lines[idx + 1]) { return true }
        return false
    }

    private static func parseHeading(_ t: String) -> (Int, String)? {
        var level = 0
        for ch in t {
            if ch == "#" { level += 1 } else { break }
        }
        guard level >= 1 && level <= 4 else { return nil }
        let rest = t.dropFirst(level)
        guard rest.first == " " else { return nil }
        return (level, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isBulletLine(_ t: String) -> Bool {
        stripBulletPrefix(t) != nil
    }

    private static func stripBulletPrefix(_ t: String) -> String? {
        for prefix in ["- ", "* ", "• "] {
            if t.hasPrefix(prefix) {
                return String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func parseOrderedLine(_ t: String) -> (Int, String)? {
        guard let dotIdx = t.firstIndex(of: ".") else { return nil }
        let numPart = t[..<dotIdx]
        guard !numPart.isEmpty, numPart.count <= 3, let n = Int(numPart) else { return nil }
        let afterDot = t.index(after: dotIdx)
        guard afterDot < t.endIndex, t[afterDot] == " " else { return nil }
        let rest = t[t.index(after: afterDot)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : (n, rest)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("|") && t.contains("-") else { return false }
        let stripped = t.replacingOccurrences(of: "[|:\\-\\s]", with: "", options: .regularExpression)
        return stripped.isEmpty
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func adaptiveColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }

    static var enterpriseSlateNS: NSColor {
        adaptiveColor(
            light: NSColor(calibratedRed: 0.24, green: 0.28, blue: 0.56, alpha: 1.0),
            dark: NSColor(calibratedRed: 0.66, green: 0.72, blue: 0.98, alpha: 1.0)
        )
    }

    /// Renders inline Markdown (**bold**, *italic*, `code`, [links](url)) with tinted monospace code pills + bare URL auto-linking!
    static func inlineAttributed(_ raw: String, fontSize: CGFloat, compact: Bool = false) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        var attr = (try? AttributedString(markdown: raw, options: opts)) ?? AttributedString(raw)

        // Auto-link bare http(s):// URLs that aren't already Markdown links or inline code
        let plain = String(attr.characters)
        if plain.contains("http://") || plain.contains("https://"),
           let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        {
            let nsRange = NSRange(plain.startIndex..<plain.endIndex, in: plain)
            for match in detector.matches(in: plain, options: [], range: nsRange) {
                guard let url = match.url,
                      let strRange = Range(match.range, in: plain),
                      let attrStart = AttributedString.Index(strRange.lowerBound, within: attr),
                      let attrEnd = AttributedString.Index(strRange.upperBound, within: attr)
                else { continue }
                let range = attrStart..<attrEnd
                let isCode = attr[range].inlinePresentationIntent?.contains(.code) ?? false
                if !isCode && attr[range].link == nil {
                    attr[range].link = url
                }
            }
        }

        // Style inline code spans & hyperlinks cleanly like an editorial enterprise UI (Light + Dark adaptive)
        let codeColor = adaptiveColor(
            light: NSColor(calibratedRed: 0.22, green: 0.25, blue: 0.62, alpha: 1.0),
            dark: NSColor(calibratedRed: 0.72, green: 0.78, blue: 1.0, alpha: 1.0)
        )
        let codeBg = adaptiveColor(
            light: NSColor(calibratedRed: 0.26, green: 0.34, blue: 0.88, alpha: 0.08),
            dark: NSColor(calibratedRed: 0.45, green: 0.55, blue: 1.0, alpha: 0.16)
        )
        let linkColor = adaptiveColor(
            light: NSColor(calibratedRed: 0.05, green: 0.34, blue: 0.85, alpha: 1.0),
            dark: NSColor(calibratedRed: 0.42, green: 0.68, blue: 1.0, alpha: 1.0)
        )

        for run in attr.runs {
            let range = run.range
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attr[range].font = .system(size: max(fontSize - 1.2, 10.5), weight: .medium, design: .monospaced)
                attr[range].foregroundColor = Color(nsColor: codeColor)
                attr[range].backgroundColor = Color(nsColor: codeBg)
            }
            if run.link != nil {
                attr[range].foregroundColor = Color(nsColor: linkColor)
                attr[range].underlineStyle = .single
            }
        }
        _ = compact
        return attr
    }
}

struct RichMarkdownView: View {
    let text: String
    let accent: Color
    var compact: Bool = false

    private var baseSize: CGFloat { compact ? 12.5 : 14 }
    private var inkPrimary: Color { Color(nsColor: .labelColor) }
    private var enterpriseSlate: Color { Color(nsColor: MarkdownParser.enterpriseSlateNS) }

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(blocks) { block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(_, let level, let headingText):
            let size: CGFloat = {
                switch level {
                case 1: return compact ? 15 : 18
                case 2: return compact ? 14 : 16
                default: return compact ? 13 : 14.5
                }
            }()
            Text(MarkdownParser.inlineAttributed(headingText, fontSize: size, compact: compact))
                .font(.system(size: size, weight: level <= 2 ? .bold : .semibold))
                .foregroundStyle(inkPrimary)
                .padding(.top, level <= 2 ? (compact ? 4 : 6) : 3)

        case .paragraph(_, let bodyText):
            Text(MarkdownParser.inlineAttributed(bodyText, fontSize: baseSize, compact: compact))
                .font(.system(size: baseSize))
                .foregroundStyle(inkPrimary.opacity(0.92))
                .lineSpacing(compact ? 3 : 4.5)
                .fixedSize(horizontal: false, vertical: true)

        case .bulletList(_, let items):
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 9) {
                        Circle()
                            .fill(enterpriseSlate.opacity(0.65))
                            .frame(width: 5, height: 5)
                            .padding(.top, compact ? 6 : 7.5)
                        Text(MarkdownParser.inlineAttributed(item, fontSize: baseSize, compact: compact))
                            .font(.system(size: baseSize))
                            .foregroundStyle(inkPrimary.opacity(0.92))
                            .lineSpacing(compact ? 2.5 : 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)

        case .orderedList(_, let items):
            VStack(alignment: .leading, spacing: compact ? 5 : 7) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, pair in
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(pair.0)")
                            .font(.system(size: compact ? 10 : 11, weight: .bold))
                            .foregroundStyle(enterpriseSlate)
                            .frame(width: compact ? 18 : 20, height: compact ? 18 : 20)
                            .background(Circle().fill(enterpriseSlate.opacity(0.11)))
                            .padding(.top, 1)
                        Text(MarkdownParser.inlineAttributed(pair.1, fontSize: baseSize, compact: compact))
                            .font(.system(size: baseSize))
                            .foregroundStyle(inkPrimary.opacity(0.92))
                            .lineSpacing(compact ? 2.5 : 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 2)

        case .table(_, let headers, let rows):
            VStack(spacing: 0) {
                // Header row
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { cIdx, h in
                        Text(MarkdownParser.inlineAttributed(h, fontSize: compact ? 11.5 : 12.5, compact: compact))
                            .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                            .foregroundStyle(enterpriseSlate)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, compact ? 8 : 12)
                            .padding(.vertical, compact ? 6 : 8)
                            .fixedSize(horizontal: false, vertical: true)
                        if cIdx < headers.count - 1 {
                            Divider().opacity(0.35)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(enterpriseSlate.opacity(0.07))

                Divider().opacity(0.45)

                // Data rows
                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { cIdx, cell in
                            Text(MarkdownParser.inlineAttributed(cell, fontSize: compact ? 11.5 : 13, compact: compact))
                                .font(.system(size: compact ? 11.5 : 13))
                                .foregroundStyle(inkPrimary.opacity(0.92))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, compact ? 8 : 12)
                                .padding(.vertical, compact ? 6 : 8)
                                .fixedSize(horizontal: false, vertical: true)
                            if cIdx < row.count - 1 {
                                Divider().opacity(0.25)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .background(rIdx % 2 == 1 ? Color.primary.opacity(0.022) : Color.clear)
                    if rIdx < rows.count - 1 {
                        Divider().opacity(0.25)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )

        case .codeBlock(_, let language, let code):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language.isEmpty ? "code" : language)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(code, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.045))

                Divider().opacity(0.35)

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: compact ? 11 : 12, design: .monospaced))
                        .foregroundStyle(inkPrimary.opacity(0.9))
                        .padding(11)
                }
            }
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.025)))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 1))

        case .blockquote(_, let qText):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(accent.opacity(0.75))
                    .frame(width: 3)
                Text(MarkdownParser.inlineAttributed(qText, fontSize: baseSize - 0.5, compact: compact))
                    .font(.system(size: baseSize - 0.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.05)))

        case .divider:
            Divider().opacity(0.45).padding(.vertical, 2)
        }
    }
}
