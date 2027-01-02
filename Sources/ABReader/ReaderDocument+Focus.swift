/// Focus mode: the navigation, banner and sidebars before the main content fold into one line, and so do
/// the page tools and appearance settings between the title and the first paragraph of an article.
extension ReaderDocument {
    /// Less chrome than this many lines stays in view: folding it would save almost nothing.
    public static let minimumFoldedLines = 6
    /// A site search of at most this many lines stays in view above the fold line.
    public static let maximumKeptSearchLines = 3
    /// A paragraph with at least this many characters besides its refs is article text.
    public static let minimumProseCharacters = 40
    /// The block and row id of the fold line.
    public static let foldID = "fold-chrome"
    /// The block and row id of the fold line of the page tools inside the main content.
    public static let toolsFoldID = "fold-tools"

    /// The blocks with the chrome before the first main block and the page tools inside the main content
    /// replaced by fold lines.
    public func foldedBlocks(
        measure: Int = ReaderDocument.maximumMeasure, chromeExpanded: Bool = false, toolsExpanded: Bool = false
    ) -> [ReaderBlock] {
        Self.foldedTools(
            foldedChrome(measure: measure, chromeExpanded: chromeExpanded), measure: measure, expanded: toolsExpanded)
    }

    /// How many chrome and tool blocks focus mode folds at `measure`.
    func foldedBlockCounts(measure: Int = Self.maximumMeasure) -> (kept: [ReaderBlock], foldedCount: Int) {
        let result = foldedBlocks(measure: measure, chromeExpanded: false, toolsExpanded: false)
        let kept = result.filter { block in
            if case .fold = block.kind { return false }
            return true
        }
        return (kept, max(0, blocks.count - kept.count))
    }

    private func foldedChrome(measure: Int, chromeExpanded: Bool) -> [ReaderBlock] {
        guard let mainIndex = blocks.firstIndex(where: { $0.landmark == .main }),
              let firstChrome = blocks[..<mainIndex].firstIndex(where: { $0.landmark == .chrome })
        else { return blocks }
        let leading = blocks[firstChrome..<mainIndex]
        let search = leading.filter { $0.landmark == .chrome && $0.traits.contains(.search) }
        let keepsSearch = Self.lineCount(search, measure: measure) <= Self.maximumKeptSearchLines
        let folds = { (block: ReaderBlock) in
            block.landmark == .chrome && !(keepsSearch && block.traits.contains(.search))
        }
        let lines = Self.lineCount(leading.filter(folds), measure: measure)
        guard lines >= Self.minimumFoldedLines else { return blocks }
        let fold = ReaderBlock(
            id: Self.foldID, kind: .fold(collapsedLines: lines, expanded: chromeExpanded),
            text: Self.foldText(lines: lines, expanded: chromeExpanded))
        let kept = chromeExpanded ? Array(leading) : leading.filter { !folds($0) }
        return Array(blocks[..<firstChrome]) + [fold] + kept + Array(blocks[mainIndex...])
    }

    /// `blocks` with the page tools of an article folded into one line.
    static func foldedTools(_ blocks: [ReaderBlock], measure: Int, expanded: Bool) -> [ReaderBlock] {
        guard let mainStart = blocks.firstIndex(where: { $0.landmark == .main }) else { return blocks }
        let start = isHeading(blocks[mainStart]) ? mainStart + 1 : mainStart
        guard let prose = blocks[start...].firstIndex(where: isArticleText) else { return blocks }
        var end = start
        while end < prose, isTool(blocks[end]) { end += 1 }
        while end > start, isHeading(blocks[end - 1]) { end -= 1 }
        let run = blocks[start..<end]
        guard run.contains(where: { !$0.refs.isEmpty }), !run.contains(where: { $0.traits.contains(.textInput) })
        else { return blocks }
        let lines = lineCount(run, measure: measure)
        guard lines >= minimumFoldedLines else { return blocks }
        let fold = ReaderBlock(
            id: toolsFoldID, kind: .fold(collapsedLines: lines, expanded: expanded),
            text: toolsFoldText(lines: lines, expanded: expanded), landmark: .main)
        return Array(blocks[..<start]) + [fold] + (expanded ? Array(run) : []) + Array(blocks[end...])
    }

    /// `▸ navigation & toc (27 lines folded) · m toggle`, or the line above the unfolded chrome.
    public static func foldText(lines: Int, expanded: Bool) -> String {
        expanded
            ? "▾ navigation & toc (\(lines) lines shown) · m fold"
            : "▸ navigation & toc (\(lines) lines folded) · m toggle"
    }

    /// `▸ tools & appearance (12 lines folded) · m toggle`, or the line above the unfolded tools.
    public static func toolsFoldText(lines: Int, expanded: Bool) -> String {
        expanded
            ? "▾ tools & appearance (\(lines) lines shown) · m fold"
            : "▸ tools & appearance (\(lines) lines folded) · m toggle"
    }

    private static func lineCount(_ blocks: some Sequence<ReaderBlock>, measure: Int) -> Int {
        blocks.reduce(0) { $0 + ReaderLayout.lines(of: $1, measure: measure).count }
    }

    private static func isHeading(_ block: ReaderBlock) -> Bool {
        if case .heading = block.kind { return true }
        return false
    }

    /// A paragraph of the main content with at least `minimumProseCharacters` characters besides its refs.
    public static func isArticleText(_ block: ReaderBlock) -> Bool {
        guard block.landmark == .main, block.kind == .prose else { return false }
        let words = block.text.split(separator: " ").filter { !isRefMark($0) }
        return words.joined(separator: " ").count >= minimumProseCharacters
    }

    private static func isTool(_ block: ReaderBlock) -> Bool {
        guard block.landmark == .main else { return false }
        switch block.kind {
        case .control, .listItem, .heading: return true
        case .prose: return !isArticleText(block)
        case .tableRow, .alert, .image, .fold: return false
        }
    }

    private static func isRefMark(_ word: Substring) -> Bool {
        word.hasPrefix("[e") && word.hasSuffix("]") && word.dropFirst(2).dropLast().allSatisfy(\.isNumber)
            && word.count > 3
    }
}
