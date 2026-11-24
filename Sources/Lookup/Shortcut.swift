import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut, stored in the form AppKit menus match against:
/// `key` is the key press's `charactersIgnoringModifiers`, so ⇧⌘] is "}" and ⌃⇧⇥ is "\u{19}".
struct Shortcut: Codable, Hashable, Sendable {
    var key: String
    var modifierFlags: UInt

    static let usableModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.modifierFlags = modifiers.intersection(Self.usableModifiers).rawValue
    }

    /// The shortcut for a key press, or nil if the press can't be a shortcut.
    /// It needs ⌘, ⌃ or ⌥, unless it is a function key such as F5.
    init?(event: NSEvent) {
        guard event.type == .keyDown, var key = event.charactersIgnoringModifiers, !key.isEmpty else { return nil }
        let modifiers = event.modifierFlags.intersection(Self.usableModifiers)
        let hasCommandLikeModifier = !modifiers.isDisjoint(with: [.command, .option, .control])
        guard hasCommandLikeModifier || Self.isFunctionKey(key) else { return nil }
        // Tab, ⇧⇥ and ⌥⇥ move keyboard focus and never reach the menus; Tab needs ⌃ or ⌘.
        if key == "\t" || key == "\u{19}", modifiers.isDisjoint(with: [.command, .control]) { return nil }

        // On a non-Latin layout (Russian, Greek, …) menus still match the Latin letter on the key.
        if key.unicodeScalars.count == 1, let scalar = key.unicodeScalars.first, !scalar.isASCII,
           !(0xF700...0xF8FF).contains(scalar.value),
           let latin = Self.latinKey(keyCode: event.keyCode, shift: modifiers.contains(.shift)) {
            key = latin
        }
        self.init(key, modifiers)
    }

    /// The character a key types on the user's Latin (ASCII-capable) keyboard layout.
    private static func latinKey(keyCode: UInt16, shift: Bool) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let modifierState: UInt32 = shift ? UInt32(shiftKey >> 8) & 0xFF : 0
        let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), modifierState, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                    characters.count, &length, &characters)
        guard status == noErr, length > 0 else { return nil }
        let result = String(utf16CodeUnits: characters, count: length)
        return result.unicodeScalars.allSatisfy(\.isASCII) ? result : nil
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    /// Readable form, e.g. "⌃⇧⇥" or "⌥⌘T".
    var displayString: String { Self.symbols(for: modifiers) + keyName }

    static func symbols(for modifiers: NSEvent.ModifierFlags) -> String {
        var symbols = ""
        if modifiers.contains(.control) { symbols += "⌃" }
        if modifiers.contains(.option) { symbols += "⌥" }
        if modifiers.contains(.shift) { symbols += "⇧" }
        if modifiers.contains(.command) { symbols += "⌘" }
        return symbols
    }

    private var keyName: String {
        guard let scalar = key.unicodeScalars.first else { return "" }
        if let name = Self.keyNames[scalar.value] { return name }
        if Self.isFunctionKey(key) { return "F\(scalar.value - 0xF704 + 1)" }
        let upper = key.uppercased()
        return upper.count == 1 ? upper : key   // "ß".uppercased() is "SS"
    }

    /// F1…F35 arrive as private-use characters 0xF704…0xF726.
    private static func isFunctionKey(_ key: String) -> Bool {
        guard let value = key.unicodeScalars.first?.value else { return false }
        return (0xF704...0xF726).contains(value)
    }

    private static let keyNames: [UInt32: String] = [
        0x09: "⇥", 0x19: "⇥", 0x0D: "↩", 0x03: "⌤", 0x20: "Space", 0x7F: "⌫", 0x08: "⌫", 0x1B: "⎋",
        0xF700: "↑", 0xF701: "↓", 0xF702: "←", 0xF703: "→",
        0xF727: "Ins", 0xF728: "⌦", 0xF729: "↖", 0xF72B: "↘", 0xF72C: "⇞", 0xF72D: "⇟",
        0xF739: "⌧", 0xF746: "Help",
    ]
}
