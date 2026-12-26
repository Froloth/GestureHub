@testable import HubCatalog
@testable import MacControl
import Testing

/// The old list keeps the texts that it had before the shortcuts behind another app got theirs.
struct MacEarlierTests {
    private static let texts = [
        "neither foreground nor chain. The app stays in the background. One single action can give a receipt",
        "foreground, single call: nothing. It always works in the foreground",
        "in the mode auto, only when one single action gave no error: with element"
    ]
    private static let answers = [
        ("read a whole document", "select all and copy it with act, and read the clipboard with pbpaste in a shell"),
        ("read a whole document", #""key":"cmd+a"},{"type":"press_key","key":"cmd+c"}"#),
        ("drag a file from Finder to Mail", "paste in the second one with cmd+v; or use the open panel"),
        ("shift click several files", "cmd+a selects all; a context menu"),
        ("copied text", "act can press cmd+c and cmd+v in an app\n")
    ]

    @Test(arguments: texts) func pageOfAct(_ text: String) {
        let catalog = MacCatalogTests.catalog
        #expect(catalog.help(tool: "act", on: .macCU).contains(text))
        #expect(!catalog.help(tool: "act").contains(text))
    }

    @Test(arguments: answers) func missingFeature(_ query: String, _ text: String) {
        let catalog = MacCatalogTests.catalog
        #expect((catalog.help(query: query, on: .macCU) + "\n").contains(text))
        #expect(!(catalog.help(query: query) + "\n").contains(text))
    }

    /// A refused copy leaves the old clipboard, and the first call in the mode auto only gives the receipt.
    @Test(arguments: ["read a whole document", "copied text"]) func clipboardNeedsAProof(_ query: String) {
        let page = MacCatalogTests.catalog.help(query: query)
        #expect(page.contains("so confirm that the copy worked before you read it with pbpaste"))
        #expect(page.contains("comes first and gives a receipt"))
    }
}
