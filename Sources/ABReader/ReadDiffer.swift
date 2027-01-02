/// Previous full `read` result stored per `(SessionID, TabID)` for `delta: true` diffs.
public struct ReadBaseline: Sendable, Equatable {
    public var generation: Int
    public var url: String
    public var blocks: [AgentReaderBlock]
    public var rows: [AgentTreeRow]

    public init(generation: Int, url: String, blocks: [AgentReaderBlock], rows: [AgentTreeRow]) {
        self.generation = generation
        self.url = url
        self.blocks = blocks
        self.rows = rows
    }
}

/// Computes same-generation deltas for `AgentReaderPayload` and `AgentSemanticPayload`.
///
/// Reader blocks use positional `b0`/`b1` IDs, so matching uses non-empty `@eN` refs first and content
/// signatures second; inserting a block near the top therefore does not mark unchanged blocks below it.
public enum ReadDiffer {
    public struct Outcome: Sendable, Equatable {
        public var reader: AgentReaderPayload?
        public var semantic: AgentSemanticPayload?
        public var delta: ReadDeltaSummary
        public var nextBaseline: ReadBaseline
    }

    public static func apply(
        previous: ReadBaseline?,
        generation: Int,
        url: String,
        reader: AgentReaderPayload?,
        semantic: AgentSemanticPayload?
    ) -> Outcome {
        let currentBlocks = reader?.blocks ?? previous?.blocks ?? []
        let currentRows = semantic?.rows ?? previous?.rows ?? []
        let next = ReadBaseline(generation: generation, url: url, blocks: currentBlocks, rows: currentRows)
        guard let previous, previous.generation == generation, previous.url == url else {
            return Outcome(
                reader: reader,
                semantic: semantic,
                delta: ReadDeltaSummary(changed: true, fromGeneration: previous?.generation, fullReset: true),
                nextBaseline: next)
        }
        let blockDiff = reader.map { diffBlocks(from: previous.blocks, to: $0.blocks) }
        let rowDiff = semantic.map { diffRows(from: previous.rows, to: $0.rows) }
        let changed = (blockDiff?.changed ?? false) || (rowDiff?.changed ?? false)
        let nextReader = reader.map { payload in
            AgentReaderPayload(
                focusMode: payload.focusMode,
                foldedChromeBlocks: payload.foldedChromeBlocks,
                blocks: blockDiff?.addedOrChanged ?? [])
        }
        let nextSemantic = semantic.map { payload in
            AgentSemanticPayload(rows: rowDiff?.addedOrChanged ?? [], omittedCount: payload.omittedCount)
        }
        let summary = ReadDeltaSummary(
            changed: changed,
            fromGeneration: previous.generation,
            fullReset: false,
            removedBlockIDs: blockDiff?.removedIDs ?? [],
            removedRowIDs: rowDiff?.removedIDs ?? [])
        return Outcome(reader: nextReader, semantic: nextSemantic, delta: summary, nextBaseline: next)
    }

    private struct DiffSet<Item: Sendable & Equatable> {
        var addedOrChanged: [Item]
        var removedIDs: [String]
        var changed: Bool { !addedOrChanged.isEmpty || !removedIDs.isEmpty }
    }

    private static func diffBlocks(
        from old: [AgentReaderBlock], to new: [AgentReaderBlock]
    ) -> DiffSet<AgentReaderBlock> {
        var unmatchedByRefs: [String: [Int]] = [:]
        var unmatchedBySignature: [String: [Int]] = [:]
        for (index, block) in old.enumerated() {
            if !block.refs.isEmpty {
                unmatchedByRefs[block.refs.joined(separator: ","), default: []].append(index)
            } else {
                unmatchedBySignature[block.contentSignature, default: []].append(index)
            }
        }
        var consumed = Set<Int>()
        var changed: [AgentReaderBlock] = []
        for block in new {
            if let oldIndex = consumeMatch(
                for: block, refsMap: &unmatchedByRefs, sigMap: &unmatchedBySignature) {
                consumed.insert(oldIndex)
                if old[oldIndex].contentSignature != block.contentSignature || old[oldIndex].refs != block.refs {
                    changed.append(block)
                }
            } else {
                changed.append(block)
            }
        }
        let removedIDs = old.enumerated().compactMap { index, block in
            consumed.contains(index) ? nil : block.id
        }
        return DiffSet(addedOrChanged: changed, removedIDs: removedIDs)
    }

    private static func consumeMatch(
        for block: AgentReaderBlock,
        refsMap: inout [String: [Int]],
        sigMap: inout [String: [Int]]
    ) -> Int? {
        if !block.refs.isEmpty {
            let key = block.refs.joined(separator: ",")
            if var list = refsMap[key], !list.isEmpty {
                let first = list.removeFirst()
                refsMap[key] = list
                return first
            }
        } else {
            let sig = block.contentSignature
            if var list = sigMap[sig], !list.isEmpty {
                let first = list.removeFirst()
                sigMap[sig] = list
                return first
            }
        }
        return nil
    }

    private static func diffRows(from old: [AgentTreeRow], to new: [AgentTreeRow]) -> DiffSet<AgentTreeRow> {
        let oldByID = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        let newIDs = Set(new.map(\.id))
        let changed = new.filter { oldByID[$0.id] != $0 }
        let removedIDs = old.compactMap { newIDs.contains($0.id) ? nil : $0.id }
        return DiffSet(addedOrChanged: changed, removedIDs: removedIDs)
    }
}
