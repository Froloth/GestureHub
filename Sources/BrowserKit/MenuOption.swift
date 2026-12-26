import Foundation

let optionSelected = "Selected the option with scripted input and change events."

let optionChanged = "Input and change were sent, but the menu now shows another option."

func selectionResult(_ value: Any?) throws -> String {
    guard let result = value as? String, result == optionSelected || result == optionChanged else {
        throw elementRefusal(value as? String ?? "The element is gone. Read the page again.")
    }
    return result
}

/// No write until a match is found. Value takes precedence if another option has that label.
func optionScript(_ choice: String) -> String {
    """
    if (el.localName !== 'select' || el.matches(':disabled')) return 'Expected an enabled select menu.';
    if (document.visibilityState === 'hidden' || !el.getClientRects().length) return 'Show the menu first.';
    const requested = \(jsString(choice)), options = Array.from(el.options);
    const item = options.find(o => o.value === requested) || options.find(o => o.label === requested);
    if (!item || item.matches(':disabled')) {
      const enabled = options.filter(o => !o.matches(':disabled'));
      const shown = enabled.slice(0, 100).map(o => JSON.stringify([cut(o.value, 80), cut(o.label, 80)]));
      const rest = enabled.length - shown.length;
      return (item ? 'That option is disabled.' : 'Choose an enabled option.') +
        ' Options: ' + (shown.join(', ') || 'none') + (rest ? ' … (' + rest + ' more)' : '');
    }
    el.selectedIndex = item.index;
    const EventClass = el.ownerDocument.defaultView.Event;
    for (const type of ['input', 'change']) el.dispatchEvent(new EventClass(type, {bubbles:true}));
    return el.selectedIndex === item.index && el.options[item.index] === item ? \(jsString(optionSelected)) : \(jsString(optionChanged));
    """
}
