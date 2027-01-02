import ABCore
import ABProtocol
import ABReader
import Foundation
import Testing

@Suite struct ABReaderTests {
    @Test func focusProjectionFoldsChromeAndStripsTUIFoldBanners() {
        var navItems: [SnapshotNode] = []
        for idx in 1...12 {
            let link = SnapshotNode(
                role: "link", name: "Navigation Item \(idx)", isInteractive: true, ref: .element(idx))
            navItems.append(SnapshotNode(role: "listitem", children: [link]))
        }
        let nav = SnapshotNode(role: "navigation", children: [SnapshotNode(role: "list", children: navItems)])
        let title = SnapshotNode(role: "heading", name: "Main Article", level: 1)
        let body = SnapshotNode(
            role: "paragraph",
            children: [SnapshotNode(role: "text", name: String(repeating: "Content word ", count: 8))])
        let button = SnapshotNode(role: "button", name: "Buy", isInteractive: true, ref: .element(20))
        let main = SnapshotNode(role: "main", children: [title, body, button])
        let snapshot = Snapshot(
            tab: "t1", url: "https://shop.example/item", title: "Item", generation: 3, nodes: [nav, main])
        let document = ReaderDocument(snapshot: snapshot)

        let focused = document.agentProjection(focusMode: true)
        #expect(focused.focusMode)
        #expect(focused.foldedChromeBlocks > 0)
        #expect(focused.blocks.allSatisfy { $0.kind != "fold" && !$0.text.contains("m toggle") })
        #expect(focused.blocks.contains { $0.kind == "heading" && $0.level == 1 && $0.text == "Main Article" })
        #expect(focused.blocks.contains { $0.refs == ["@e20"] })

        let mainOnly = document.agentProjection(focusMode: false, scopeMainOnly: true)
        #expect(mainOnly.foldedChromeBlocks == 0)
        #expect(mainOnly.blocks.allSatisfy { $0.landmark == "main" })
    }

    @Test func protectedPasswordValuesNeverSerializeInReaderOrSemanticJSON() throws {
        let password = SnapshotNode(
            role: "textbox",
            name: "Password",
            value: "SUPER_SECRET_PASSWORD",
            states: ["password", "filled"],
            isInteractive: true,
            ref: .element(2))
        let select = SnapshotNode(
            role: "combobox",
            name: "Size",
            states: [],
            isInteractive: true,
            ref: .element(3),
            children: [
                SnapshotNode(role: "option", name: "M", states: ["selected"]),
                SnapshotNode(role: "option", name: "L")
            ])
        let snapshot = Snapshot(
            tab: "t1", url: "https://shop.example/login", title: "Login", generation: 1, nodes: [password, select])

        let reader = ReaderDocument(snapshot: snapshot).agentProjection(focusMode: false)
        let semantic = AgentSemanticPayload.build(from: snapshot)
        let envelope = ReadEnvelope(
            session: "shop",
            profile: "shop",
            tab: "t1",
            url: snapshot.url,
            title: snapshot.title,
            generation: snapshot.generation,
            lease: ReadLeaseSummary(state: "agentControl"),
            reader: reader,
            semantic: semantic)
        let data = try JSONEncoder().encode(envelope)
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(!json.contains("SUPER_SECRET_PASSWORD"))
        #expect(json.contains("\"schema_version\":4"))
        #expect(json.contains("\"selected\":true"))
        let pwRow = try #require(semantic.rows.first { $0.ref == "@e2" })
        #expect(pwRow.value == nil)
        #expect(pwRow.states == ["password", "filled"])
        let selectRow = try #require(semantic.rows.first { $0.ref == "@e3" })
        #expect(selectRow.activation == "select")
        #expect(selectRow.options == [SelectOption(label: "M", isSelected: true), SelectOption(label: "L")])
    }

    @Test func readDifferAvoidsPositionalChurnAndResetsOnNewGeneration() {
        let initial = [
            AgentReaderBlock(block: ReaderBlock(id: "b0", kind: .heading(level: 1), text: "Title", landmark: .main)),
            AgentReaderBlock(block: ReaderBlock(id: "b1", kind: .prose, text: "Unchanged body", landmark: .main))
        ]
        let rows = [
            AgentTreeRow(row: TreeRow(id: "@e1", depth: 0, role: "button", name: "Save", ref: .element(1)))
        ]
        let baseReader = AgentReaderPayload(focusMode: true, foldedChromeBlocks: 0, blocks: initial)
        let baseSemantic = AgentSemanticPayload(rows: rows, omittedCount: 0)
        let first = ReadDiffer.apply(
            previous: nil, generation: 2, url: "https://example.test/", reader: baseReader, semantic: baseSemantic)
        #expect(first.delta.fullReset)

        // Inserting a banner at the top shifts positional IDs to b1/b2, but only the new banner should appear in delta.
        let shifted = [
            AgentReaderBlock(block: ReaderBlock(id: "b0", kind: .alert, text: "Banner", landmark: .main)),
            AgentReaderBlock(block: ReaderBlock(id: "b1", kind: .heading(level: 1), text: "Title", landmark: .main)),
            AgentReaderBlock(block: ReaderBlock(id: "b2", kind: .prose, text: "Unchanged body", landmark: .main))
        ]
        let second = ReadDiffer.apply(
            previous: first.nextBaseline, generation: 2, url: "https://example.test/",
            reader: AgentReaderPayload(focusMode: true, foldedChromeBlocks: 0, blocks: shifted),
            semantic: baseSemantic)
        #expect(!second.delta.fullReset)
        #expect(second.delta.changed)
        #expect(second.reader?.blocks.map(\.text) == ["Banner"])
        #expect(second.semantic?.rows.isEmpty == true)

        let reset = ReadDiffer.apply(
            previous: second.nextBaseline, generation: 3, url: "https://example.test/",
            reader: baseReader, semantic: baseSemantic)
        #expect(reset.delta.fullReset)
        #expect(reset.delta.fromGeneration == 2)
    }
}
