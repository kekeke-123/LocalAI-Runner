import SwiftUI

// MARK: - 数学

/// 把 LaTeX 近似排版成 Unicode 字符（不依赖任何排版引擎）
enum MathText {

    private static let symbols: [(String, String)] = [
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
        ("\\epsilon", "ε"), ("\\varepsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"),
        ("\\theta", "θ"), ("\\lambda", "λ"), ("\\mu", "μ"), ("\\nu", "ν"),
        ("\\xi", "ξ"), ("\\pi", "π"), ("\\rho", "ρ"), ("\\sigma", "σ"),
        ("\\tau", "τ"), ("\\phi", "φ"), ("\\varphi", "φ"), ("\\chi", "χ"),
        ("\\psi", "ψ"), ("\\omega", "ω"),
        ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
        ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"), ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
        ("\\times", "×"), ("\\cdot", "·"), ("\\div", "÷"), ("\\pm", "±"), ("\\mp", "∓"),
        ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"), ("\\neq", "≠"), ("\\ne", "≠"),
        ("\\approx", "≈"), ("\\equiv", "≡"), ("\\sim", "∼"), ("\\propto", "∝"),
        ("\\infty", "∞"), ("\\partial", "∂"), ("\\nabla", "∇"),
        ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\iint", "∬"), ("\\oint", "∮"),
        ("\\to", "→"), ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\Rightarrow", "⇒"),
        ("\\Leftarrow", "⇐"), ("\\leftrightarrow", "↔"), ("\\iff", "⇔"),
        ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"),
        ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"), ("\\varnothing", "∅"),
        ("\\forall", "∀"), ("\\exists", "∃"), ("\\neg", "¬"), ("\\wedge", "∧"), ("\\vee", "∨"),
        ("\\angle", "∠"), ("\\perp", "⊥"), ("\\parallel", "∥"), ("\\triangle", "△"),
        ("\\circ", "°"), ("\\degree", "°"), ("\\prime", "′"), ("\\ldots", "…"), ("\\dots", "…"),
        ("\\cdots", "⋯"), ("\\quad", "  "), ("\\qquad", "    "), (",", " "), ("\\;", " "), ("\\!", ""),
        ("\\\\", "\n"), ("\\%", "%"), ("\\$", "$"), ("\\&", "&"), ("\\#", "#"), ("\\_", "_"),
        ("\\{", "{"), ("\\}", "}"), ("\\left", ""), ("\\right", ""),
        ("\\sin", "sin"), ("\\cos", "cos"), ("\\tan", "tan"), ("\\log", "log"), ("\\ln", "ln"),
        ("\\lim", "lim"), ("\\max", "max"), ("\\min", "min")
    ]

    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷",
        "8": "⁸", "9": "⁹", "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ",
        "k": "ᵏ", "m": "ᵐ", "p": "ᵖ", "t": "ᵗ", "y": "ʸ"
    ]

    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇",
        "8": "₈", "9": "₉", "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "i": "ᵢ", "o": "ₒ", "u": "ᵤ", "x": "ₓ", "n": "ₙ", "m": "ₘ",
        "k": "ₖ", "t": "ₜ", "p": "ₚ", "s": "ₛ", "r": "ᵣ"
    ]

    static func convert(_ latex: String) -> String {
        var text = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        text = stripTextWrappers(text)
        text = convertFrac(text)
        text = convertSqrt(text)
        text = convertScripts(text)
        for (command, replacement) in symbols {
            text = text.replacingOccurrences(of: command, with: replacement)
        }
        // 剩下没认出来的命令去掉反斜杠，别显示一堆斜杠
        text = text.replacingOccurrences(of: "\\", with: "")
        text = text.replacingOccurrences(of: "  ", with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripTextWrappers(_ input: String) -> String {
        var text = input
        for command in ["\\text{", "\\mathrm{", "\\mathbf{", "\\operatorname{"] {
            while let range = text.range(of: command) {
                let rest = text[range.upperBound...]
                guard let close = matchingBrace(in: String(rest)) else { break }
                let inner = String(rest.prefix(close))
                let newRest = String(rest.dropFirst(close + 1))
                text = String(text[..<range.lowerBound]) + inner + newRest
            }
        }
        return text
    }

    private static func convertFrac(_ input: String) -> String {
        var text = input
        while let range = text.range(of: "\\frac") {
            let rest = String(text[range.upperBound...])
            guard let (numerator, afterNum) = takeGroup(rest) else { break }
            guard let (denominator, afterDen) = takeGroup(afterNum) else { break }
            let simple = numerator.count <= 6 && denominator.count <= 6
                && !numerator.contains(" ") && !denominator.contains(" ")
            let replacement = simple ? "\(numerator)/\(denominator)" : "(\(numerator))/(\(denominator))"
            text = String(text[..<range.lowerBound]) + replacement + afterDen
        }
        return text
    }

    private static func convertSqrt(_ input: String) -> String {
        var text = input
        while let range = text.range(of: "\\sqrt") {
            let rest = String(text[range.upperBound...])
            var body = rest
            var prefix = ""
            if body.hasPrefix("[") {
                if let close = body.firstIndex(of: "]") {
                    prefix = String(body[body.index(after: body.startIndex)..<close])
                    body = String(body[body.index(after: close)...])
                }
            }
            guard let (inner, after) = takeGroup(body) else { break }
            var replacement = "√(\(inner))"
            if !prefix.isEmpty { replacement = "\(superscriptNumber(prefix))√(\(inner))" }
            text = String(text[..<range.lowerBound]) + replacement + after
        }
        return text
    }

    private static func convertScripts(_ input: String) -> String {
        var text = input
        for (marker, table) in [("^", superscripts), ("_", subscripts)] {
            var result = ""
            var index = text.startIndex
            while index < text.endIndex {
                let character = text[index]
                if String(character) == marker {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "{" {
                        let rest = String(text[text.index(after: next)...])
                        if let close = matchingBrace(in: rest) {
                            let inner = String(rest.prefix(close))
                            result += renderScript(inner, table: table)
                            index = text.index(text.startIndex, offsetBy: text.distance(from: text.startIndex, to: next) + 1 + close + 1)
                            continue
                        }
                    } else if next < text.endIndex {
                        let inner = String(text[next])
                        result += renderScript(inner, table: table)
                        index = text.index(after: next)
                        continue
                    }
                }
                result.append(character)
                index = text.index(after: index)
            }
            text = result
        }
        return text
    }

    private static func renderScript(_ inner: String, table: [Character: Character]) -> String {
        var mapped = ""
        for character in inner {
            guard let value = table[character] else { return "^\(inner)" }
            mapped.append(value)
        }
        return mapped
    }

    private static func superscriptNumber(_ value: String) -> String {
        var mapped = ""
        for character in value {
            guard let item = superscripts[character] else { return value }
            mapped.append(item)
        }
        return mapped
    }

    /// 从 " {abc}rest" 里取出 abc 和剩余部分
    private static func takeGroup(_ input: String) -> (String, String)? {
        var text = input
        while text.hasPrefix(" ") { text.removeFirst() }
        guard text.hasPrefix("{") else {
            // 单个 token
            guard let first = text.first else { return nil }
            return (String(first), String(text.dropFirst()))
        }
        let body = String(text.dropFirst())
        guard let close = matchingBrace(in: body) else { return nil }
        return (String(body.prefix(close)), String(body.dropFirst(close + 1)))
    }

    private static func matchingBrace(in text: String) -> Int? {
        var depth = 1
        for (offset, character) in text.enumerated() {
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 { return offset }
            }
        }
        return nil
    }
}

// MARK: - 语法块

enum MDBlock {
    case heading(Int, String)
    case paragraph(String)
    case bullet([String])
    case ordered([String])
    case code(String, String)
    case quote(String)
    case table([String], [[String]])
    case math(String)
    case rule
}

enum MarkdownParser {

    private final class Box {
        let blocks: [MDBlock]
        init(_ blocks: [MDBlock]) { self.blocks = blocks }
    }

    private static let cache = NSCache<NSString, Box>()

    /// 带缓存，滚动和流式刷新时不会反复重解析
    static func parseCached(_ text: String) -> [MDBlock] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.blocks }
        let blocks = parse(text)
        cache.countLimit = 80
        cache.setObject(Box(blocks), forKey: key)
        return blocks
    }

    static func parse(_ text: String) -> [MDBlock] {
        var blocks: [MDBlock] = []
        var lines = text.components(separatedBy: "\n")
        var index = 0

        func flushParagraph(_ buffer: inout [String]) {
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            buffer.removeAll()
        }

        var paragraph: [String] = []

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 代码块
            if trimmed.hasPrefix("```") {
                flushParagraph(&paragraph)
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[index])
                    index += 1
                }
                index += 1
                blocks.append(.code(language, body.joined(separator: "\n")))
                continue
            }

            // 独立公式
            if trimmed.hasPrefix("$$") {
                flushParagraph(&paragraph)
                if trimmed.count > 4, trimmed.hasSuffix("$$") {
                    let inner = String(trimmed.dropFirst(2).dropLast(2))
                    blocks.append(.math(inner))
                    index += 1
                    continue
                }
                var body: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("$$") {
                    body.append(lines[index])
                    index += 1
                }
                index += 1
                blocks.append(.math(body.joined(separator: "\n")))
                continue
            }

            // 标题
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }.count
                let afterHashes = trimmed.dropFirst(hashes)
                if hashes <= 6, afterHashes.isEmpty || afterHashes.hasPrefix(" ") {
                    let title = String(trimmed.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty {
                        flushParagraph(&paragraph)
                        blocks.append(.heading(hashes, title))
                        index += 1
                        continue
                    }
                }
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph(&paragraph)
                blocks.append(.rule)
                index += 1
                continue
            }

            // 表格
            if trimmed.hasPrefix("|"), index + 1 < lines.count,
               lines[index + 1].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                let header = splitRow(trimmed)
                let separator = lines[index + 1].trimmingCharacters(in: .whitespaces)
                let isTable = separator.allSatisfy { "|-: ".contains($0) }
                if isTable, !header.isEmpty {
                    flushParagraph(&paragraph)
                    var rows: [[String]] = []
                    index += 2
                    while index < lines.count {
                        let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                        guard rowLine.hasPrefix("|") else { break }
                        rows.append(splitRow(rowLine))
                        index += 1
                    }
                    blocks.append(.table(header, rows))
                    continue
                }
            }

            // 列表
            if isBullet(trimmed) {
                flushParagraph(&paragraph)
                var items: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard isBullet(item) else { break }
                    items.append(String(item.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.bullet(items))
                continue
            }

            if let orderedItem = orderedText(trimmed) {
                flushParagraph(&paragraph)
                var items: [String] = [orderedItem]
                index += 1
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let value = orderedText(item) else { break }
                    items.append(value)
                    index += 1
                }
                blocks.append(.ordered(items))
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph(&paragraph)
                var body: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    guard item.hasPrefix(">") else { break }
                    body.append(String(item.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(body.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph(&paragraph)
                index += 1
                continue
            }

            paragraph.append(line)
            index += 1
        }

        flushParagraph(&paragraph)
        return blocks
    }

    private static func isBullet(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
    }

    private static func orderedText(_ line: String) -> String? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        var rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(".") || rest.hasPrefix(")") else { return nil }
        rest = rest.dropFirst()
        guard rest.hasPrefix(" ") else { return nil }
        return String(rest).trimmingCharacters(in: .whitespaces)
    }

    private static func splitRow(_ line: String) -> [String] {
        var body = line
        if body.hasPrefix("|") { body.removeFirst() }
        if body.hasSuffix("|") { body.removeLast() }
        return body.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }
}

// MARK: - 行内

enum MarkdownInline {

    /// 把一段行内文本变成 Text，$...$ 里的公式转 Unicode 后单独排版
    static func text(_ source: String, size: CGFloat = 15.5) -> Text {
        var result = Text("")
        for segment in split(source) {
            switch segment {
            case .plain(let value):
                result = result + styled(value, size: size)
            case .math(let value, let display):
                let converted = MathText.convert(value)
                let font: Font = display
                    ? .system(size: size + 1.5, weight: .regular, design: .serif)
                    : .system(size: size, weight: .regular, design: .serif)
                result = result + Text(converted)
                    .font(font.italic())
                    .foregroundColor(Palette.ink)
            }
        }
        return result
    }

    enum Segment {
        case plain(String)
        case math(String, Bool)
    }

    static func split(_ source: String) -> [Segment] {
        var segments: [Segment] = []
        var buffer = ""
        var index = source.startIndex

        func flush() {
            if !buffer.isEmpty {
                segments.append(.plain(buffer))
                buffer = ""
            }
        }

        while index < source.endIndex {
            let character = source[index]
            if character == "\\", source.index(after: index) < source.endIndex,
               source[source.index(after: index)] == "$" {
                buffer.append("$")
                index = source.index(index, offsetBy: 2)
                continue
            }
            if character == "$" {
                let next = source.index(after: index)
                if next < source.endIndex, source[next] == "$" {
                    if let end = source.range(of: "$$", range: source.index(next, offsetBy: 1)..<source.endIndex) {
                        flush()
                        let inner = String(source[source.index(next, offsetBy: 1)..<end.lowerBound])
                        segments.append(.math(inner, true))
                        index = end.upperBound
                        continue
                    }
                } else if let end = source.range(of: "$", range: next..<source.endIndex) {
                    let inner = String(source[next..<end.lowerBound])
                    if !inner.isEmpty, !inner.contains("\n") {
                        flush()
                        segments.append(.math(inner, false))
                        index = end.upperBound
                        continue
                    }
                }
            }
            buffer.append(character)
            index = source.index(after: index)
        }
        flush()
        return segments
    }

    static func styled(_ value: String, size: CGFloat) -> Text {
        var attributes = (try? AttributedString(
            markdown: value,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)

        var codeRanges: [Range<AttributedString.Index>] = []
        for run in attributes.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                codeRanges.append(run.range)
            }
        }
        for range in codeRanges {
            attributes[range].font = .system(size: size - 1.5, design: .monospaced)
            attributes[range].foregroundColor = Palette.accent
        }
        return Text(attributes)
    }
}

// MARK: - 渲染

struct MarkdownView: View {
    let text: String
    var size: CGFloat = 15.5
    var light: Bool = false

    var body: some View {
        if light {
            // 流式阶段不做解析，避免每个 token 重建一次富文本
            Text(MessageText.plainInline(text))
                .font(.system(size: size))
                .lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(MarkdownParser.parseCached(text).enumerated()), id: \.offset) { _, block in
                    view(for: block)
                }
            }
        }
    }

    @ViewBuilder
    private func view(for block: MDBlock) -> some View {
        switch block {
        case .heading(let level, let title):
            MarkdownInline.text(title, size: headingSize(level))
                .font(.system(size: headingSize(level), weight: .semibold))
                .padding(.top, level <= 2 ? 6 : 2)

        case .paragraph(let value):
            MarkdownInline.text(value, size: size)
                .font(.system(size: size))
                .lineSpacing(5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

        case .bullet(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.system(size: size))
                            .foregroundStyle(Palette.accent)
                        MarkdownInline.text(item, size: size)
                            .font(.system(size: size))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case .ordered(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).")
                            .font(.system(size: size - 1, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.inkDim)
                        MarkdownInline.text(item, size: size)
                            .font(.system(size: size))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case .code(let language, let body):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(language.isEmpty ? "code" : language)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.inkDim)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = body
                        Haptics.success()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.inkDim)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(body)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(Palette.ink.opacity(0.92))
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 11)
                }
            }
            .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.7)
            }

        case .quote(let value):
            MarkdownInline.text(value, size: size - 0.5)
                .font(.system(size: size - 0.5))
                .foregroundStyle(Palette.inkDim)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule().fill(Palette.accent.opacity(0.4)).frame(width: 2)
                }

        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    row(header, bold: true)
                    Rectangle().fill(Palette.hairline).frame(height: 0.7)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                        row(item, bold: false)
                    }
                }
            }

        case .math(let formula):
            let converted = MathText.convert(formula)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(converted)
                    .font(.system(size: size + 2, design: .serif).italic())
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .background(Palette.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        case .rule:
            Rectangle().fill(Palette.hairline).frame(height: 0.7).padding(.vertical, 2)
        }
    }

    private func row(_ cells: [String], bold: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                MarkdownInline.text(cell, size: size - 1.5)
                    .font(.system(size: size - 1.5, weight: bold ? .semibold : .regular))
                    .frame(minWidth: 72, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
            }
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 21
        case 2: return 18.5
        case 3: return 17
        default: return 15.5
        }
    }
}
