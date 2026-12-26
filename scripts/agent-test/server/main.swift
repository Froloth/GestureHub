// The test server of the agent test. It serves the real tool list and the real `help`, and only checks every other
// call: nothing is executed. The same program writes the reference pages and the names for the checks.
//
//   agent-test-server serve [--log FILE]         MCP on standard input and output
//   agent-test-server pages FOLDER [--log FILE]  MCP with one tool, which reads the skill pages of the folder
//   agent-test-server reference FOLDER           one page for each tool that the catalog has
//   agent-test-server vocabulary                 every name of the catalog, as JSON
//   agent-test-server parse                      one call for each line, and one answer for each line
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
var words = Array(CommandLine.arguments.dropFirst())
let usage = "usage: agent-test-server serve [--log FILE] | pages FOLDER [--log FILE] | reference FOLDER | vocabulary | parse\n"

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data(text.utf8))
    exit(64)
}

do {
    let log = try words.firstIndex(of: "--log").map { index -> CallLog in
        guard index + 1 < words.count else { fail(usage) }
        let path = words[index + 1]
        words.removeSubrange(index...(index + 1))
        return try CallLog(path)
    }
    switch (words.first, words.count) {
    case ("serve", 1): try Connection(CatalogTools(), log: log).run()
    case ("pages", 2): try Connection(PageTools(folder: words[1]), log: log).run()
    case ("reference", 2): try Reference.write(to: URL(fileURLWithPath: words[1], isDirectory: true))
    case ("vocabulary", 1): print(try JSON.text(Vocabulary.all))
    case ("parse", 1):
        while let line = readLine() {
            print(try JSON.text(CallCheck.answer(JSON.object(Data(line.utf8)))))
        }
    default: fail(usage)
    }
} catch {
    fail("agent-test-server: \(error.localizedDescription)\n")
}
