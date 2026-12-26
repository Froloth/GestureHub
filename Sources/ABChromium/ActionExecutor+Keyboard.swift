internal import ABCore

// MARK: - Keyboard input

extension ActionExecutor {
    static func typeText(
        _ text: String,
        into element: BrowserPage.ResolvedElement,
        on page: isolated BrowserPage
    ) async throws(ABError) {
        _ = try await page.send(
            "DOM.focus", params: ["backendNodeId": .number(Double(element.backendNodeID))],
            sessionID: element.sessionID)
        for character in text {
            if character == "\n" || character == "\r" {
                if let enter = try? KeyPress(parsing: "Enter") {
                    try await dispatchKeyPress(enter, sessionID: element.sessionID, on: page)
                }
            } else if character.isASCII, let keyPress = try? KeyPress(parsing: String(character)) {
                try await dispatchKeyPress(keyPress, sessionID: element.sessionID, on: page)
            } else {
                _ = try await page.send(
                    "Input.insertText",
                    params: ["text": .string(String(character))],
                    sessionID: element.sessionID
                )
            }
        }
    }

    static func dispatchKeyPress(
        _ keyPress: KeyPress,
        sessionID: String,
        on page: isolated BrowserPage
    ) async throws(ABError) {
        let downType = keyPress.text != nil ? "keyDown" : "rawKeyDown"
        var downParams: [String: JSONValue] = [
            "type": .string(downType),
            "key": .string(keyPress.key),
            "modifiers": .number(Double(keyPress.modifiers)),
            "windowsVirtualKeyCode": .number(Double(keyPress.windowsVirtualKeyCode)),
            "nativeVirtualKeyCode": .number(Double(keyPress.windowsVirtualKeyCode))
        ]
        if !keyPress.code.isEmpty {
            downParams["code"] = .string(keyPress.code)
        }
        if let text = keyPress.text {
            downParams["text"] = .string(text)
            downParams["unmodifiedText"] = .string(text)
        }
        // Headless Chromium has no menu, so nothing but this turns a Command key into an edit.
        if let command = editingCommand(keyPress) {
            downParams["commands"] = [.string(command)]
        }
        var upParams = downParams
        upParams["commands"] = nil
        upParams["type"] = "keyUp"
        upParams["text"] = nil
        upParams["unmodifiedText"] = nil
        let release = JSONValue.object(upParams)
        try await page.holding(
            "Input.dispatchKeyEvent", down: .object(downParams), up: { release }, sessionID: sessionID)
    }

    private static func editingCommand(_ keyPress: KeyPress) -> String? {
        let key = keyPress.key.lowercased()
        if keyPress.modifiers == KeyPress.metaModifier | KeyPress.shiftModifier { return key == "z" ? "redo" : nil }
        guard keyPress.modifiers == KeyPress.metaModifier else { return nil }
        return ["a": "selectAll", "c": "copy", "x": "cut", "v": "paste", "z": "undo"][key]
    }
}
