import AppKit
import Carbon.HIToolbox
import Foundation

// Text format: modifiers and key joined by `+`, case-insensitive, whitespace ignored.
// Modifiers: ctrl (= control), alt (= opt/option), cmd (= command), shift.
// Keys: a-z, 0-9, left/right/up/down, return (= enter), space, tab, escape (= esc),
// backspace (= delete), forwarddelete, home, end, pageup, pagedown, f1…f20,
// keypad0…keypad9, keypadenter, section (the § key on ISO keyboards), `-`, `=`, `[`, `]`, `;`, `'`, `,`, `.`, `/`, `` ` ``, `\`.
// Example: "ctrl+alt+left", "ctrl+alt+cmd+right", "ctrl+alt+return".
//
// At least one modifier is required: global hotkeys are system-wide, so a bare "a" or "left"
// would be swallowed in every app and make typing impossible.
struct KeyCombo: Codable, Hashable, CustomStringConvertible {
    let keyCode: UInt32
    let modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Nil for unknown keys/modifiers or when there is no modifier.
    init?(parsing text: String) {
        let normalized = text.lowercased().filter { !$0.isWhitespace }
        let pieces = normalized.split(separator: "+", omittingEmptySubsequences: false).map(String.init)

        var modifiers: UInt32 = 0
        var keyCode: UInt32?

        for piece in pieces {
            if let bit = Self.modifierTable[piece] {
                // Repeated modifier (ctrl+ctrl+a) is invalid.
                if modifiers & bit != 0 { return nil }
                modifiers |= bit
            } else if let code = Self.keyTable[piece] {
                // A second key (ctrl+alt+left+right) is invalid.
                if keyCode != nil { return nil }
                keyCode = code
            } else {
                // Empty piece ("ctrl++a") or unknown name.
                return nil
            }
        }

        guard modifiers != 0, let keyCode else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// Canonical lowercase text in "ctrl+alt+cmd+shift+<key>" order.
    var description: String {
        var parts: [String] = []
        for (name, bit) in Self.canonicalModifierOrder where modifiers & bit != 0 {
            parts.append(name)
        }
        // Numeric fallback for key codes not in the table.
        parts.append(Self.keyNameTable[keyCode] ?? "key\(keyCode)")
        return parts.joined(separator: "+")
    }

    var hotkey: Hotkey { Hotkey(keyCode: keyCode, modifiers: modifiers) }

    /// NSMenuItem key equivalent, for display only (the global trigger is the Carbon registration).
    /// Menus want characters, not key codes; arrows and F-keys use the private-use `NS*FunctionKey` scalars.
    var menuKeyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)? {
        let key: String
        if let scalar = Self.functionKeyScalars[keyCode] {
            key = String(Character(scalar))
        } else if let name = Self.keyNameTable[keyCode], name.count == 1 {
            key = name
        } else {
            return nil
        }

        return (key, modifierFlags)
    }

    /// Carbon mask → AppKit modifier flags, valid even when the key has no menu equivalent.
    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    // MARK: - Tables

    /// Modifier names → Carbon mask bit. Synonyms share a bit.
    private static let modifierTable: [String: UInt32] = [
        "ctrl": UInt32(controlKey), "control": UInt32(controlKey),
        "alt": UInt32(optionKey), "opt": UInt32(optionKey), "option": UInt32(optionKey),
        "cmd": UInt32(cmdKey), "command": UInt32(cmdKey),
        "shift": UInt32(shiftKey),
    ]

    /// Fixed order for `description`.
    private static let canonicalModifierOrder: [(String, UInt32)] = [
        ("ctrl", UInt32(controlKey)),
        ("alt", UInt32(optionKey)),
        ("cmd", UInt32(cmdKey)),
        ("shift", UInt32(shiftKey)),
    ]

    /// Key name → Carbon `kVK_*` code. Synonyms map to the same code; `keyNameTable` picks the canonical name.
    private static let keyTable: [String: UInt32] = {
        var table: [String: UInt32] = [:]

        // kVK_ANSI_* codes follow the physical layout, not the alphabet, so list them explicitly.
        let letters: [(String, Int)] = [
            ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D),
            ("e", kVK_ANSI_E), ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H),
            ("i", kVK_ANSI_I), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K), ("l", kVK_ANSI_L),
            ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P),
            ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T),
            ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X),
            ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z),
        ]
        let digits: [(String, Int)] = [
            ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
            ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7),
            ("8", kVK_ANSI_8), ("9", kVK_ANSI_9),
        ]
        let named: [(String, Int)] = [
            ("left", kVK_LeftArrow), ("right", kVK_RightArrow),
            ("up", kVK_UpArrow), ("down", kVK_DownArrow),
            ("return", kVK_Return), ("enter", kVK_Return),
            ("space", kVK_Space), ("tab", kVK_Tab),
            ("escape", kVK_Escape), ("esc", kVK_Escape),
            ("backspace", kVK_Delete), ("delete", kVK_Delete),
            ("forwarddelete", kVK_ForwardDelete),
            ("home", kVK_Home), ("end", kVK_End),
            ("pageup", kVK_PageUp), ("pagedown", kVK_PageDown),
        ]
        let functionKeys: [(String, Int)] = [
            ("f1", kVK_F1), ("f2", kVK_F2), ("f3", kVK_F3), ("f4", kVK_F4),
            ("f5", kVK_F5), ("f6", kVK_F6), ("f7", kVK_F7), ("f8", kVK_F8),
            ("f9", kVK_F9), ("f10", kVK_F10), ("f11", kVK_F11), ("f12", kVK_F12),
            ("f13", kVK_F13), ("f14", kVK_F14), ("f15", kVK_F15), ("f16", kVK_F16),
            ("f17", kVK_F17), ("f18", kVK_F18), ("f19", kVK_F19), ("f20", kVK_F20),
        ]
        // Keypad keys have different codes from the top-row digits, so they get their own names.
        let keypad: [(String, Int)] = [
            ("keypad0", kVK_ANSI_Keypad0), ("keypad1", kVK_ANSI_Keypad1), ("keypad2", kVK_ANSI_Keypad2),
            ("keypad3", kVK_ANSI_Keypad3), ("keypad4", kVK_ANSI_Keypad4), ("keypad5", kVK_ANSI_Keypad5),
            ("keypad6", kVK_ANSI_Keypad6), ("keypad7", kVK_ANSI_Keypad7), ("keypad8", kVK_ANSI_Keypad8),
            ("keypad9", kVK_ANSI_Keypad9), ("keypadenter", kVK_ANSI_KeypadEnter),
            ("section", kVK_ISO_Section),
        ]
        let punctuation: [(String, Int)] = [
            ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal),
            ("[", kVK_ANSI_LeftBracket), ("]", kVK_ANSI_RightBracket),
            (";", kVK_ANSI_Semicolon), ("'", kVK_ANSI_Quote),
            (",", kVK_ANSI_Comma), (".", kVK_ANSI_Period),
            ("/", kVK_ANSI_Slash), ("`", kVK_ANSI_Grave), ("\\", kVK_ANSI_Backslash),
        ]

        for (name, code) in letters + digits + named + functionKeys + keypad + punctuation {
            table[name] = UInt32(code)
        }
        return table
    }()

    /// Non-printable keys → Unicode scalar for NSMenuItem.keyEquivalent.
    /// All values are valid code points, so the `!` on `UnicodeScalar(Int)` is safe.
    private static let functionKeyScalars: [UInt32: UnicodeScalar] = {
        let pairs: [(Int, Int)] = [
            (kVK_LeftArrow, NSLeftArrowFunctionKey), (kVK_RightArrow, NSRightArrowFunctionKey),
            (kVK_UpArrow, NSUpArrowFunctionKey), (kVK_DownArrow, NSDownArrowFunctionKey),
            (kVK_Return, NSCarriageReturnCharacter), (kVK_Space, 0x20), (kVK_Tab, NSTabCharacter),
            (kVK_Escape, 0x1B), (kVK_Delete, NSBackspaceCharacter), (kVK_ForwardDelete, NSDeleteFunctionKey),
            (kVK_Home, NSHomeFunctionKey), (kVK_End, NSEndFunctionKey),
            (kVK_PageUp, NSPageUpFunctionKey), (kVK_PageDown, NSPageDownFunctionKey),
            (kVK_F1, NSF1FunctionKey), (kVK_F2, NSF2FunctionKey), (kVK_F3, NSF3FunctionKey),
            (kVK_F4, NSF4FunctionKey), (kVK_F5, NSF5FunctionKey), (kVK_F6, NSF6FunctionKey),
            (kVK_F7, NSF7FunctionKey), (kVK_F8, NSF8FunctionKey), (kVK_F9, NSF9FunctionKey),
            (kVK_F10, NSF10FunctionKey), (kVK_F11, NSF11FunctionKey), (kVK_F12, NSF12FunctionKey),
            (kVK_F13, NSF13FunctionKey), (kVK_F14, NSF14FunctionKey), (kVK_F15, NSF15FunctionKey),
            (kVK_F16, NSF16FunctionKey), (kVK_F17, NSF17FunctionKey), (kVK_F18, NSF18FunctionKey),
            (kVK_F19, NSF19FunctionKey), (kVK_F20, NSF20FunctionKey),
        ]
        var table: [UInt32: UnicodeScalar] = [:]
        for (code, scalar) in pairs {
            table[UInt32(code)] = UnicodeScalar(scalar)!
        }
        return table
    }()

    /// Carbon code → canonical key name.
    private static let keyNameTable: [UInt32: String] = {
        // Dictionary order would make the synonym winner arbitrary, so pin canonical names.
        let preferred: Set<String> = ["return", "escape", "backspace"]
        let aliases: Set<String> = ["enter", "esc", "delete"]

        var table: [UInt32: String] = [:]
        for (name, code) in keyTable where !aliases.contains(name) {
            if table[code] == nil || preferred.contains(name) {
                table[code] = name
            }
        }
        return table
    }()
}

// MARK: - Global shortcut safety

extension KeyCombo {
    /// Canonical name for the key code ("left", "f13", "keypad0"…), or nil.
    /// The recorder rejects keys without a name instead of writing "key<n>".
    static func keyName(for keyCode: UInt32) -> String? {
        keyNameTable[keyCode]
    }

    /// Nil if safe as a global hotkey; otherwise the reason shown to the user.
    /// Carbon captures the combo system-wide, so ⌘Q / ⌘C / ⌘← would break those commands in every app,
    /// and ⇧ alone would block capital letters. Combos with ⌃ or ⌥, and ⌘ + F-keys, are allowed.
    /// `init?(parsing:)` does not enforce this so existing files still load.
    var globalShortcutProblem: String? {
        let ctrl = UInt32(controlKey), alt = UInt32(optionKey)
        let cmd = UInt32(cmdKey), shift = UInt32(shiftKey)

        if modifiers & (ctrl | alt | cmd | shift) == 0 { return "A modifier is required" }
        if modifiers & (ctrl | alt) != 0 { return nil }

        if modifiers == shift { return "⇧ alone would block typing capital letters" }

        if modifiers == cmd, Self.commandReservedKeyCodes.contains(keyCode) {
            return "⌘+\(Self.displayName(for: keyCode)) alone would hijack a system shortcut"
        }
        return nil
    }

    /// Keys already used with ⌘ alone by apps and the system.
    private static let commandReservedKeyCodes: Set<UInt32> = {
        var names = Set("abcdefghijklmnopqrstuvwxyz0123456789".map(String.init))
        names.formUnion(["tab", "space", "return", "escape", "backspace", ",", ".",
                         "left", "right", "up", "down"])
        return Set(names.compactMap { keyTable[$0] })
    }()

    /// Readable key name for messages: "Q", "Tab", "Left", ","…
    private static func displayName(for keyCode: UInt32) -> String {
        guard let name = keyNameTable[keyCode] else { return "key\(keyCode)" }
        return name.count == 1 ? name.uppercased() : name.capitalized
    }
}

// MARK: - Recording notifications

extension Notification.Name {
    /// The recorder started listening. Carbon registrations are suspended so a currently
    /// registered combo reaches the recorder instead of being swallowed.
    static let parcelHotkeyRecordingDidStart = Notification.Name("ParcelHotkeyRecordingDidStart")
    /// Recording ended (key captured, cancelled or window closed). Carbon registrations are restored.
    static let parcelHotkeyRecordingDidEnd = Notification.Name("ParcelHotkeyRecordingDidEnd")
}
