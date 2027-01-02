import ABReader

/// `m`, `:focus`, the fold line, and `{` / `}` between sections, as pure state changes.
extension BrowserTUIState {
    /// The reader lines as the pane draws them, folded when focus mode is on.
    public func readerRows(width: Int) -> [ReaderRow] {
        reader.rows(
            width: width, focusMode: focusMode, chromeExpanded: chromeExpanded, toolsExpanded: toolsExpanded,
            imageMode: imageMode)
    }

    /// `m`: folds the navigation and the page tools back when either was shown, or turns focus mode on
    /// or off.
    public mutating func toggleFocusMode() {
        guard !(focusMode && (chromeExpanded || toolsExpanded)) else {
            chromeExpanded = false
            toolsExpanded = false
            relayoutReader()
            status = "navigation folded · m turns focus mode off"
            return
        }
        setFocusMode(!focusMode)
    }

    /// `:focus on|off`: turns focus mode on or off, with the navigation and the page tools folded.
    public mutating func setFocusMode(_ isOn: Bool) {
        focusMode = isOn
        chromeExpanded = false
        toolsExpanded = false
        relayoutReader()
        status = isOn ? "focus mode on" : "focus mode off"
    }

    /// A click on the fold line: shows the folded navigation, or folds it again.
    public mutating func toggleChrome() {
        guard focusMode else { return }
        chromeExpanded.toggle()
        relayoutReader()
        status = chromeExpanded ? "navigation shown · m folds it" : "navigation folded"
    }

    /// A click on the fold line of the page tools: shows them, or folds them again.
    public mutating func toggleTools() {
        guard focusMode else { return }
        toolsExpanded.toggle()
        relayoutReader()
        status = toolsExpanded ? "page tools shown · m folds them" : "page tools folded"
    }

    /// Unfolds the navigation or the page tools when a line matching `isTarget` is folded inside them.
    mutating func unfold(showing isTarget: (ReaderRow) -> Bool) {
        guard focusMode, !readerRows(width: readerViewportWidth).contains(where: isTarget) else { return }
        let width = readerViewportWidth
        let inChrome = reader.rows(width: width, focusMode: true, chromeExpanded: true, toolsExpanded: toolsExpanded)
        let inTools = reader.rows(width: width, focusMode: true, chromeExpanded: chromeExpanded, toolsExpanded: true)
        if !chromeExpanded, inChrome.contains(where: isTarget) {
            chromeExpanded = true
        } else if !toolsExpanded, inTools.contains(where: isTarget) {
            toolsExpanded = true
        }
        countReaderLines()
    }

    /// `s`: focuses the site search box, unfolding the navigation it is in, and opens its input when this
    /// TUI holds the lease. The first searchbox of the page, else the first field of a `search` landmark.
    mutating func focusSiteSearch() -> [BrowserTUIIntent] {
        let field = reader.blocks.first { $0.traits.isSuperset(of: [.search, .textInput]) }
            ?? reader.blocks.first { $0.kind == .control && $0.traits.contains(.search) }
        guard let number = field?.refs.first else {
            status = "no search box on this page"
            return []
        }
        focusedRowID = "@e\(number)"
        revealReaderLine { $0.refs.contains(number) }
        guard lease.isHeldHere else {
            status = "site search @e\(number) · \(Self.takeoverHint)"
            return []
        }
        return activateFocusedRow()
    }

    /// Counts the reader lines again after the fold or the image mode changed, with the top line kept in
    /// range.
    mutating func relayoutReader() {
        countReaderLines()
        scrollReaderTo(readerScrollTop)
    }

    /// `{` and `}`: puts the previous or next heading at the top of the pane.
    mutating func jumpSection(_ offset: Int) {
        let rows = readerRows(width: readerViewportWidth)
        let headings = rows.indices.filter { rows[$0].style == .heading && rows[$0].id == rows[$0].blockID }
        guard !headings.isEmpty else {
            status = "no sections"
            return
        }
        let target: Int
        if let cursor = readerSectionCursor {
            target = cursor + offset
        } else if offset > 0 {
            target = headings.firstIndex { $0 > readerScrollTop } ?? headings.count - 1
        } else {
            target = headings.lastIndex { $0 < readerScrollTop } ?? 0
        }
        let index = min(max(0, target), headings.count - 1)
        let row = rows[headings[index]]
        scrollReaderTo(headings[index])
        readerSectionCursor = index
        let title = reader.blocks.first { $0.id == row.blockID }?.text ?? row.text
        status = "section \(index + 1)/\(headings.count) · \(TUIText.clipped(title, to: 40))"
    }
}
