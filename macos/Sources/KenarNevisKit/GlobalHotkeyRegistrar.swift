import AppKit
import Carbon

/// Registers a system-wide Carbon global hotkey without requiring Accessibility/TCC input-tap prompts.
@MainActor
public final class GlobalHotkeyRegistrar {
    public struct ParsedShortcut: Equatable {
        public let keyCode: UInt32
        public let carbonModifiers: UInt32
        public let displayLabel: String
    }

    public static let defaultSpec = "opt+cmd+n"

    public static let presetSpecs: [(spec: String, label: String)] = [
        ("opt+cmd+n", "⌥⌘N"),
        ("ctrl+opt+cmd+space", "⌃⌥⌘Space"),
        ("ctrl+opt+cmd+n", "⌃⌥⌘N"),
        ("opt+space", "⌥Space"),
        ("cmd+shift+k", "⌘⇧K"),
    ]

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?
    internal private(set) var registeredSpec: String?

    public init() {}

    public func register(spec: String, onTrigger: @escaping () -> Void) {
        unregister()

        let parsed = Self.parse(spec: spec)
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let instance = Unmanaged<GlobalHotkeyRegistrar>.fromOpaque(userData)
                    .takeUnretainedValue()
                Task { @MainActor in
                    instance.onTrigger?()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4B4E_4E56), id: 1) // 'KNNV'
        let registerStatus = RegisterEventHotKey(
            parsed.keyCode,
            parsed.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            unregister()
            return
        }

        self.onTrigger = onTrigger
        self.registeredSpec = spec
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        self.onTrigger = nil
        self.registeredSpec = nil
    }

    internal func triggerRegisteredHotkey() {
        onTrigger?()
    }

    public static func parse(spec: String) -> ParsedShortcut {
        let parts = spec
            .lowercased()
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var mods: UInt32 = 0
        var symbols = ""
        if parts.contains("ctrl") || parts.contains("control") {
            mods |= UInt32(controlKey)
            symbols += "⌃"
        }
        if parts.contains("opt") || parts.contains("option") || parts.contains("alt") {
            mods |= UInt32(optionKey)
            symbols += "⌥"
        }
        if parts.contains("shift") {
            mods |= UInt32(shiftKey)
            symbols += "⇧"
        }
        if parts.contains("cmd") || parts.contains("command") {
            mods |= UInt32(cmdKey)
            symbols += "⌘"
        }
        if mods == 0 {
            mods = UInt32(optionKey | cmdKey)
            symbols = "⌥⌘"
        }

        let keyToken = parts.last ?? "n"
        let (code, keyLabel): (UInt32, String) = switch keyToken {
        case "n": (UInt32(kVK_ANSI_N), "N")
        case "k": (UInt32(kVK_ANSI_K), "K")
        case "s": (UInt32(kVK_ANSI_S), "S")
        default: (UInt32(kVK_Space), "Space")
        }

        return ParsedShortcut(
            keyCode: code,
            carbonModifiers: mods,
            displayLabel: "\(symbols)\(keyLabel)"
        )
    }
}
