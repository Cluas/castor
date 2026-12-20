import AppKit
import Foundation
import os
import SwiftUI

internal enum MarkdownBlock: Sendable, Equatable {
    case heading(level: Int, text: String)
    case codeBlock(language: String?, code: String)
    case table(headers: [String], rows: [[String]])
    case listItem(indent: Int, marker: String, ordered: Bool, text: String)
    case blockquote(text: String)
    case divider
    case paragraph(text: String)
}

internal enum MarkdownBlockParser {
    private struct CacheState: Sendable {
        var entries: [String: [MarkdownBlock]] = [:]
        var order: [String] = []
    }

    private static let cacheLock = OSAllocatedUnfairLock<CacheState>(initialState: CacheState())
    private static let maxCacheEntries = 48

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        if let cached = cacheLock.withLock({ $0.entries[markdown] }) {
            return cached
        }
        let parsed = parseUncached(markdown)
        cacheLock.withLock { state in
            if state.entries[markdown] == nil {
                state.order.append(markdown)
                if state.order.count > maxCacheEntries {
                    let evicted = state.order.removeFirst()
                    state.entries.removeValue(forKey: evicted)
                }
            }
            state.entries[markdown] = parsed
        }
        return parsed
    }

    private static func parseUncached(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var i = 0

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            let joined = paragraphLines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphLines.removeAll()
            if !joined.isEmpty {
                blocks.append(.paragraph(text: joined))
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block (``` or ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                let langRaw = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let lang = langRaw.isEmpty ? nil : langRaw
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let candidate = lines[i]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        i += 1
                        break
                    }
                    codeLines.append(candidate)
                    i += 1
                }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Blank line
            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // Horizontal divider
            if isDivider(trimmed) {
                flushParagraph()
                blocks.append(.divider)
                i += 1
                continue
            }

            // ATX Heading (# .. ######)
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            // Markdown pipe table (header row followed by separator row)
            if i + 1 < lines.count,
               line.contains("|"),
               isTableSeparator(lines[i + 1]) {
                flushParagraph()
                let headers = splitTableRow(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i]
                    let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowLine.contains("|") {
                        break
                    }
                    rows.append(splitTableRow(rowLine))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while i < lines.count {
                    let qTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qTrimmed.hasPrefix(">") else { break }
                    var content = String(qTrimmed.dropFirst())
                    if content.hasPrefix(" ") {
                        content.removeFirst()
                    }
                    quoteLines.append(content)
                    i += 1
                }
                blocks.append(.blockquote(text: quoteLines.joined(separator: "\n")))
                continue
            }

            // List item (unordered or ordered)
            if let listItem = parseListItem(line) {
                flushParagraph()
                blocks.append(.listItem(
                    indent: listItem.indent,
                    marker: listItem.marker,
                    ordered: listItem.ordered,
                    text: listItem.text
                ))
                i += 1
                continue
            }

            paragraphLines.append(line)
            i += 1
        }

        flushParagraph()
        return blocks
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let noSpaces = trimmed.replacingOccurrences(of: " ", with: "")
        guard noSpaces.count >= 3 else { return false }
        return noSpaces.allSatisfy { $0 == "-" }
            || noSpaces.allSatisfy { $0 == "*" }
            || noSpaces.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" {
                hashes += 1
            } else {
                break
            }
        }
        guard (1...6).contains(hashes), hashes < trimmed.count else { return nil }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: hashes)
        guard trimmed[idx] == " " || trimmed[idx] == "\t" else { return nil }
        let text = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (hashes, text)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let cells = splitTableRow(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let s = cell.trimmingCharacters(in: .whitespaces)
            guard s.count >= 2 else { return false }
            let core = s.replacingOccurrences(of: ":", with: "")
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|"), !working.hasSuffix("\\|") { working.removeLast() }

        var cells: [String] = []
        var current = ""
        var inBackticks = false
        var escaped = false

        for ch in working {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
                continue
            }
            if ch == "`" {
                inBackticks.toggle()
                current.append(ch)
                continue
            }
            if ch == "|" && !inBackticks {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(ch)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseListItem(_ line: String) -> (indent: Int, marker: String, ordered: Bool, text: String)? {
        var leadingSpaces = 0
        for ch in line {
            if ch == " " { leadingSpaces += 1 }
            else if ch == "\t" { leadingSpaces += 2 }
            else { break }
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let indentLevel = min(4, leadingSpaces / 2)

        for bullet in ["- ", "* ", "+ ", "• "] {
            if trimmed.hasPrefix(bullet) {
                let text = String(trimmed.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
                return (indentLevel, "•", false, text)
            }
        }

        // Ordered list (e.g. "1. ", "12) ")
        var digits = ""
        var cursor = trimmed.startIndex
        while cursor < trimmed.endIndex, trimmed[cursor].isNumber, digits.count < 4 {
            digits.append(trimmed[cursor])
            cursor = trimmed.index(after: cursor)
        }
        if !digits.isEmpty, cursor < trimmed.endIndex {
            let sep = trimmed[cursor]
            let afterSep = trimmed.index(after: cursor)
            if (sep == "." || sep == ")"), afterSep < trimmed.endIndex, trimmed[afterSep] == " " {
                let text = String(trimmed[trimmed.index(after: afterSep)...]).trimmingCharacters(in: .whitespaces)
                return (indentLevel, "\(digits)\(sep)", true, text)
            }
        }

        return nil
    }
}

internal enum ConsoleInlineMarkdown {
    static func text(
        _ raw: String,
        baseSize: CGFloat = 12.5,
        baseWeight: Font.Weight = .regular,
        baseColor: Color = ConsolePalette.textPrimary
    ) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var attributed = try? AttributedString(markdown: raw, options: options) else {
            return Text(raw)
                .font(.system(size: baseSize, weight: baseWeight))
                .foregroundStyle(baseColor)
        }

        for run in attributed.runs {
            let range = run.range
            let intent = run.inlinePresentationIntent ?? []

            if intent.contains(.code) {
                attributed[range].font = .system(size: max(10.5, baseSize - 0.5), weight: .medium, design: .monospaced)
                attributed[range].foregroundColor = ConsolePalette.cyanGlow
                attributed[range].backgroundColor = Color.white.opacity(0.08)
            } else if run.link != nil {
                var weight = baseWeight
                if intent.contains(.stronglyEmphasized) {
                    weight = .semibold
                }
                if intent.contains(.emphasized) {
                    attributed[range].font = .system(size: baseSize, weight: weight).italic()
                } else {
                    attributed[range].font = .system(size: baseSize, weight: weight)
                }
                attributed[range].foregroundColor = ConsolePalette.cyanGlow
                attributed[range].underlineStyle = .single
            } else {
                var weight = baseWeight
                if intent.contains(.stronglyEmphasized) {
                    weight = .semibold
                }
                if intent.contains(.emphasized) {
                    attributed[range].font = .system(size: baseSize, weight: weight).italic()
                } else {
                    attributed[range].font = .system(size: baseSize, weight: weight)
                }
                attributed[range].foregroundColor = baseColor
            }
        }

        return Text(attributed)
    }
}

internal struct ConsoleMarkdownView: View {
    let markdown: String
    let compact: Bool
    let copiedCodeKey: String?
    let onCopyCode: ((String, String) -> Void)?

    init(
        markdown: String,
        compact: Bool = false,
        copiedCodeKey: String? = nil,
        onCopyCode: ((String, String) -> Void)? = nil
    ) {
        self.markdown = markdown
        self.compact = compact
        self.copiedCodeKey = copiedCodeKey
        self.onCopyCode = onCopyCode
    }

    private var baseFontSize: CGFloat {
        compact ? 12.0 : 13.0
    }

    private var blocks: [MarkdownBlock] {
        MarkdownBlockParser.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                renderBlock(block, index: idx, isFirst: idx == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock, index: Int, isFirst: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            let size: CGFloat = {
                switch level {
                case 1: return compact ? 15 : 17.5
                case 2: return compact ? 14 : 15.5
                case 3: return compact ? 13 : 14
                default: return compact ? 12.5 : 13
                }
            }()
            VStack(alignment: .leading, spacing: 5) {
                ConsoleInlineMarkdown.text(text, baseSize: size, baseWeight: .bold, baseColor: ConsolePalette.textPrimary)
                    .textSelection(.enabled)
                if level <= 2 && !compact {
                    Rectangle()
                        .fill(ConsolePalette.subtleDivider)
                        .frame(height: 1)
                }
            }
            .padding(.top, isFirst ? 0 : 4)

        case .paragraph(let text):
            ConsoleInlineMarkdown.text(
                text,
                baseSize: baseFontSize,
                baseColor: compact ? ConsolePalette.textSecondary : Color.white.opacity(0.90)
            )
            .lineSpacing(4.5)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)

        case .listItem(let indent, let marker, let ordered, let text):
            HStack(alignment: .top, spacing: 8) {
                if indent > 0 {
                    Spacer().frame(width: CGFloat(indent) * 14)
                }

                if ordered {
                    Text(marker)
                        .font(.system(size: baseFontSize - 0.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.90))
                        .frame(minWidth: 18, alignment: .trailing)
                } else {
                    Circle()
                        .fill(ConsolePalette.cyanGlow.opacity(0.85))
                        .frame(width: 5, height: 5)
                        .padding(.top, 6.5)
                }

                ConsoleInlineMarkdown.text(
                    text,
                    baseSize: baseFontSize,
                    baseColor: compact ? ConsolePalette.textSecondary : Color.white.opacity(0.90)
                )
                .lineSpacing(4.0)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }

        case .blockquote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(ConsolePalette.cyanGlow.opacity(0.65))
                    .frame(width: 3)

                ConsoleInlineMarkdown.text(text, baseSize: baseFontSize, baseColor: ConsolePalette.textSecondary)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ConsolePalette.cyanGlow.opacity(0.06))
            )

        case .codeBlock(let language, let code):
            let blockKey = "\(compact ? "brief" : "result")-code-\(index)"
            MarkdownCodeBlockView(
                language: language,
                code: code,
                isCopied: copiedCodeKey == blockKey,
                onCopy: {
                    if let onCopyCode {
                        onCopyCode(code, blockKey)
                    } else {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    }
                }
            )

        case .table(let headers, let rows):
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(Array(headers.enumerated()), id: \.offset) { colIdx, header in
                            ConsoleInlineMarkdown.text(header, baseSize: 11.5, baseWeight: .bold, baseColor: ConsolePalette.cyanGlow)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(minWidth: 132, maxWidth: 320, alignment: .leading)
                                .textSelection(.enabled)
                            if colIdx + 1 < headers.count {
                                Rectangle()
                                    .fill(ConsolePalette.subtleDivider)
                                    .frame(width: 1)
                                    .gridCellUnsizedAxes(.vertical)
                            }
                        }
                    }
                    .background(Color.white.opacity(0.055))

                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        Rectangle()
                            .fill(ConsolePalette.subtleDivider)
                            .frame(height: 1)
                            .gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            ForEach(0..<headers.count, id: \.self) { colIdx in
                                let value = colIdx < row.count ? row[colIdx] : ""
                                ConsoleInlineMarkdown.text(value, baseSize: 12, baseColor: ConsolePalette.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .frame(minWidth: 132, maxWidth: 320, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                if colIdx + 1 < headers.count {
                                    Rectangle()
                                        .fill(ConsolePalette.subtleDivider)
                                        .frame(width: 1)
                                        .gridCellUnsizedAxes(.vertical)
                                }
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .divider:
            Rectangle()
                .fill(ConsolePalette.subtleDivider)
                .frame(height: 1)
                .padding(.vertical, 2)
        }
    }
}

private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String
    let isCopied: Bool
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text((language?.isEmpty == false ? language! : "code").uppercased())
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .tracking(0.7)
                    .foregroundStyle(ConsolePalette.textMuted)

                Spacer()

                Button {
                    onCopy()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9))
                        Text(isCopied ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"))
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(isCopied ? ConsolePalette.emerald : ConsolePalette.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(isCopied ? ConsolePalette.emerald.opacity(0.14) : Color.white.opacity(0.08)))
                    .contentShape(Capsule())
                }
                .contentShape(Capsule())
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.04))

            Rectangle()
                .fill(ConsolePalette.subtleDivider)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.42))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }
}
