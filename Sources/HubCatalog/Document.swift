public import Foundation

/// A rule that a type cannot say, such as "every id is different". The function is one that the code already has. It
/// changes nothing, and it runs for calls and for examples.
public struct Validation: Sendable {
    /// One line for help.
    public let text: String
    /// Raised when the function accepts other values than before, so that the catalog gets another version.
    public let revision: Int
    /// The checked arguments, and the same as JSON with the new names. Its reads prove nothing about the handler.
    let check: @Sendable (Arguments, [String: Any]) throws -> Void

    public init(_ text: String, revision: Int = 1,
                check: @escaping @Sendable (Arguments, [String: Any]) throws -> Void) {
        self.text = text
        self.revision = revision
        self.check = check
    }
}

/// What an area does with the arguments of a call before the parser: it can bring what earlier versions took into the
/// form that the entry declares. The notes tell the caller what was changed. It runs for calls, for the audit and for
/// examples, and it changes nothing else.
public struct Preparation: Sendable {
    /// Raised when the function takes or changes other values than before, as for a validation.
    public let revision: Int
    let run: @Sendable ([String: Any], ToolList) throws -> (input: [String: Any], notes: [String])

    public init(revision: Int = 1,
                run: @escaping @Sendable ([String: Any], ToolList) throws -> (input: [String: Any], notes: [String])) {
        self.revision = revision
        self.run = run
    }
}

/// The content of a document that a parameter holds or names. It is read once, and these bytes were checked.
public struct Payload: Sendable {
    public let data: Data
    /// nil when the call holds the content itself.
    public let file: URL?
}

/// Where the content of a named file comes from.
public enum Files {
    /// This process reads it. `check` runs before the file is opened and while the reader waits for more. What it
    /// throws ends the read, so a cancelled call takes nothing out of a pipe.
    case reading(check: () throws -> Void)
    /// Another process gets the call and reads the file. A pipe gives its content once, so this one leaves it alone.
    case elsewhere
    /// The audit runs examples whose files are not there: each one holds the first example of its document.
    case examples

    public static var disk: Self { .reading {} }
}

/// A parameter that holds a document, its text, or the path of its file.
extension Parser {
    /// Checks the content like the arguments of a call, and keeps it for the handler.
    func document(_ value: Any?, of field: Parameter, at place: Place) throws -> Payload? {
        guard let name = field.document, let value,
              let document = others.first(where: { $0.kind == .document && $0.tool == name }) else { return nil }
        guard let payload = try payload(value, of: field, document, at: place) else { return nil }
        guard let content = try? JSONSerialization.jsonObject(with: payload.data) as? [String: Any] else {
            let holder = payload.file?.path ?? "the text"
            throw InputError(place.shown, "\(holder) does not hold a JSON object", help: help)
        }
        let parser = Self(entry: document, name: OldName(document.tool, on: []), list: .new, others: others,
                          files: files, help: list.isCommand ? help : document.helpCall)
        _ = try parser.checked(content, at: Place(shown: place.shown))
        return payload
    }

    /// Also what stands in the call itself has the limit of the file.
    private func limited(_ data: Data, _ size: Int, _ document: Entry, at place: Place) throws -> Payload {
        guard size <= document.byteLimit else {
            throw InputError(place.shown, "is larger than \(document.byteLimit) bytes", help: help)
        }
        return Payload(data: data, file: nil)
    }

    /// nil when another process reads the file.
    private func payload(_ value: Any, of field: Parameter, _ document: Entry, at place: Place) throws -> Payload? {
        guard let text = value as? String else {
            let data = try JSONSerialization.data(withJSONObject: value,
                                                  options: [.sortedKeys, .withoutEscapingSlashes])
            return try limited(data, data.count, document, at: place)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if field.documentText.contains(list), trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            // The spaces around it count too.
            return try limited(Data(trimmed.utf8), text.utf8.count, document, at: place)
        }
        let file = URL(fileURLWithPath: text)
        switch files {
        case .examples: return Payload(data: Data((document.examples.first ?? "").utf8), file: file)
        case .elsewhere: return nil
        case .reading(let check):
            do {
                return Payload(data: try FileContent.read(text, limit: document.byteLimit, check: check), file: file)
            } catch let error as FileContent.Problem {
                throw InputError(place.shown, error.text, help: help)
            }
        }
    }
}
