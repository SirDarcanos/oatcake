// Two pieces of Markdown side by side in one text (SelectableMarkdown's `beside`): the two cells of
// a borderless table, so a drag selects from one into the other, ⌘A selects both, and they're
// copied and read out in order, the first and then the second. Home's brief has its two parts so.

import AppKit

/**
 * `first` and `second` as the two columns of a one-row table, each half the width with `gap`
 * between them, laid out again at whatever width the text is given (AnswerTextView lays text
 * blocks out afresh when its width changes). Each column is its Markdown as markdownText makes it,
 * every paragraph of it in that column's cell, keeping its own indents and spacing. A heading
 * that opens a column is its title: bold, a step smaller than the text, close above what it heads.
 */
func markdownColumns(_ first: String, _ second: String, fontSize: CGFloat, gap: CGFloat = 28, marks: [String] = []) -> NSAttributedString {
    let table = NSTextTable()
    table.numberOfColumns = 2
    // Each column half the width whatever is in it, rather than as wide as its text.
    table.layoutAlgorithm = .fixedLayoutAlgorithm
    table.setContentWidth(100, type: .percentageValueType)
    let out = NSMutableAttributedString()
    for (column, markdown) in [first, second].enumerated() {
        let cell = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: column, columnSpan: 1)
        cell.setContentWidth(50, type: .percentageValueType)
        // The gap, half on each side of the line between them. No border, and no background.
        cell.setWidth(gap / 2, type: .absoluteValueType, for: .padding, edge: column == 0 ? .maxX : .minX)
        cell.verticalAlignment = .topAlignment
        let text = NSMutableAttributedString(attributedString: markdownText(markdown, fontSize: fontSize, marks: marks))
        titleColumn(text, fontSize: fontSize)
        // A cell ends with a paragraph break of its own, as a Markdown table's cells do.
        let last = text.length > 0 ? text.attributes(at: text.length - 1, effectiveRange: nil) : [:]
        text.append(NSAttributedString(string: "\n", attributes: [.font: last[.font] ?? NSFont.systemFont(ofSize: fontSize),
                                                                    .paragraphStyle: last[.paragraphStyle] ?? NSParagraphStyle.default]))
        // Every paragraph is in the cell: around a quote's or a code block's box, if it has one.
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let style = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as? NSMutableParagraphStyle else { return }
            style.textBlocks = [cell] + style.textBlocks
            text.addAttribute(.paragraphStyle, value: style, range: range)
        }
        out.append(text)
    }
    // The last cell's closing paragraph break isn't a line of its own at the end.
    out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
    return out
}

/// A column's opening heading as its title: bold, at the size callout text is beside body text,
/// with 4 points under it rather than the space before a block.
private func titleColumn(_ text: NSMutableAttributedString, fontSize: CGFloat) {
    guard text.length > 0, text.attribute(.markdownHeading, at: 0, effectiveRange: nil) != nil else { return }
    let string = text.string as NSString
    let title = string.paragraphRange(for: NSRange(location: 0, length: 0))
    text.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize * 12 / 13, weight: .bold), range: title)
    guard NSMaxRange(title) < text.length,
          let style = (text.attribute(.paragraphStyle, at: NSMaxRange(title), effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
    else { return }
    style.paragraphSpacingBefore = 4
    text.addAttribute(.paragraphStyle, value: style, range: string.paragraphRange(for: NSRange(location: NSMaxRange(title), length: 0)))
}
