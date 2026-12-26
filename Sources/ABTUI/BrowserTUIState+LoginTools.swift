import ABCore
import TerminalUI

/// What `:zoom` asks of the pixel view.
public enum PixelZoomCommand: Sendable, Equatable {
    case stepIn
    case stepOut
    case scale(Double)
    case reset
}

/// Interactive login helpers in the pixel view and across views: software zoom/pan, Unicode/paste/secret
/// text prompts in pixel mode, and quick alert/confirm/prompt dialog handling.
extension BrowserTUIState {
    private static let panDirections: [Character: (dx: Double, dy: Double)] = [
        "H": (-PixelZoom.defaultPanStep, 0),
        "J": (0, PixelZoom.defaultPanStep),
        "K": (0, -PixelZoom.defaultPanStep),
        "L": (PixelZoom.defaultPanStep, 0)
    ]

    /// Keys intercepted before normal idle handling: dialog quick responses anywhere, and zoom/pan/text prompts
    /// in pixel mode.
    mutating func handleLoginIdleKey(_ press: TerminalUI.KeyPress) -> TUIKeyOutcome? {
        guard press.modifiers.subtracting(.shift).isEmpty,
              case .character(let character) = press.key
        else { return nil }
        if openDialog != nil, character == "y" || character == "n" {
            return .handled(handleDialogQuickKey(character))
        }
        guard mode == .pixel else { return nil }
        switch character {
        case "+", "=": return .handled(applyZoomCommand(.stepIn))
        case "-": return .handled(applyZoomCommand(.stepOut))
        case "0": return .handled(applyZoomCommand(.reset))
        case "T": return .handled(openPixelTextPrompt(isSecure: false))
        case "P": return .handled(openPixelTextPrompt(isSecure: true))
        default:
            if pixelZoom.isZoomed, let delta = Self.panDirections[character] {
                return .handled(panPixelView(dx: delta.dx, dy: delta.dy))
            }
            return nil
        }
    }

    // MARK: - Pixel text & secret prompts

    /// Opens a focused terminal `TextField` (`T`) or `SecureField` (`P`) in pixel mode for Hangul IME, paste,
    /// or masked password/OTP entry via `insertText`.
    public mutating func openPixelTextPrompt(isSecure: Bool) -> [BrowserTUIIntent] {
        guard mode == .pixel else {
            status = "press p for pixel view first"
            return []
        }
        guard lease.isHeldHere else {
            status = Self.takeoverHint
            return []
        }
        prompt = .pixelText(isSecure: isSecure)
        promptText = ""
        promptEdits += 1
        status = ""
        return []
    }

    mutating func submitPixelText(_ text: String, submitting: Bool) -> [BrowserTUIIntent] {
        guard lease.isHeldHere else {
            status = Self.takeoverHint
            return []
        }
        var intents: [BrowserTUIIntent] = []
        if !text.isEmpty {
            intents.append(.insertText(Redacted(text)))
        }
        if submitting {
            intents.append(.press(key: "Enter", ref: nil))
            status = "submitting text to page [redacted]"
        } else if !text.isEmpty {
            status = "sending text to page [redacted]"
        }
        return intents
    }

    // MARK: - Pixel zoom & pan

    /// Changes software zoom and ensures decoded RGBA pixels exist when zoomed.
    public mutating func applyZoomCommand(_ command: PixelZoomCommand) -> [BrowserTUIIntent] {
        guard mode == .pixel else {
            status = "press p for pixel view first"
            return []
        }
        let previous = pixelZoom.scale
        switch command {
        case .stepIn: pixelZoom.zoomIn()
        case .stepOut: pixelZoom.zoomOut()
        case .scale(let value): pixelZoom.setScale(value)
        case .reset: pixelZoom.reset()
        }
        if pixelZoom.isZoomed, pixel?.rgba == nil {
            pixel?.decodePixels()
        } else if !pixelZoom.isZoomed, graphics != .halfBlock {
            pixel?.rgba = nil
        }
        status = pixelZoom.isZoomed ? "zoom \(pixelZoom.label) · H/J/K/L pan · 0 reset" : "zoom 1×"
        guard abs(pixelZoom.scale - previous) > 0.001 else { return [] }
        return [.pixelZoom(pixelZoom.scale)]
    }

    private mutating func panPixelView(dx: Double, dy: Double) -> [BrowserTUIIntent] {
        let before = (pixelZoom.centerX, pixelZoom.centerY)
        pixelZoom.pan(dx: dx, dy: dy)
        status = pixelZoom.centerX == before.0 && pixelZoom.centerY == before.1
            ? "edge of \(pixelZoom.label) view" : "zoom \(pixelZoom.label) · H/J/K/L pan · 0 reset"
        return []
    }

    // MARK: - JavaScript dialog quick actions

    private mutating func handleDialogQuickKey(_ character: Character) -> [BrowserTUIIntent] {
        guard let dialog = openDialog else { return [] }
        guard lease.isHeldHere else {
            status = Self.takeoverHint
            return []
        }
        if character == "n" {
            status = "dismissing dialog"
            return [.dialogDismiss]
        }
        if dialog.kind == .prompt {
            prompt = .dialog(dialog)
            promptText = dialog.defaultPrompt ?? ""
            promptEdits += 1
            status = ""
            return []
        }
        status = "accepting dialog"
        return [.dialogAccept(text: nil)]
    }

    mutating func submitDialogPrompt(_ text: String) -> [BrowserTUIIntent] {
        guard lease.isHeldHere else {
            status = Self.takeoverHint
            return []
        }
        status = "accepting dialog [redacted]"
        return [.dialogAccept(text: Redacted(text))]
    }
}
