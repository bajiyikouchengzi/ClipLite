import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var key: UInt32 = 9
    var modifiers = UInt32(optionKey)
    var label = "⌥ V"

    init() {}

    private init(modifiers: UInt32, label: String) {
        self.modifiers = modifiers
        self.label = label
    }

    static let plain = Shortcut(modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧ V")
    static let next = Shortcut(modifiers: UInt32(controlKey | optionKey), label: "⌃⌥ V")

    func matches(_ other: Shortcut) -> Bool {
        key == other.key && modifiers == other.modifiers
    }

    var isSystemPaste: Bool { key == 9 && modifiers == UInt32(cmdKey) }

    var flags: NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { result.insert(.command) }
        if modifiers & UInt32(optionKey) != 0 { result.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { result.insert(.control) }
        if modifiers & UInt32(shiftKey) != 0 { result.insert(.shift) }
        return result
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard let name = event.charactersIgnoringModifiers?.uppercased(),
            name.count == 1,
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".contains(name),
            !flags.intersection([.control, .option, .command]).isEmpty
        else {
            return nil
        }
        key = UInt32(event.keyCode)
        modifiers = 0
        var symbols = ""
        for (flag, mask, glyph) in [
            (NSEvent.ModifierFlags.control, controlKey, "⌃"),
            (.option, optionKey, "⌥"),
            (.shift, shiftKey, "⇧"),
            (.command, cmdKey, "⌘"),
        ] where flags.contains(flag) {
            modifiers |= UInt32(mask)
            symbols += glyph
        }
        label = "\(symbols) \(name)"
    }
}

final class GlobalHotkey {
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    var action: (() -> Void)?

    private let identifier: UInt32
    private var registered: Shortcut?

    init(id: UInt32 = 1, onRelease: Bool = false) {
        identifier = id
        var event = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(onRelease ? kEventHotKeyReleased : kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                let hotkey = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
                // 同一个 Carbon 目标上的多个处理器必须按签名和 ID 分流。
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key
                )
                guard status == noErr, key.signature == 0x434C4954, key.id == hotkey.identifier,
                    hotkey.registration != nil
                else { return OSStatus(eventNotHandledErr) }
                hotkey.action?()
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil, !shortcut.isSystemPaste else { return false }
        if registered?.matches(shortcut) == true { return true }
        var replacement: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x434C4954, id: identifier)
        let status = RegisterEventHotKey(
            shortcut.key,
            shortcut.modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &replacement
        )
        // 新组合被其他应用占用时，保留原来的快捷键。
        guard status == noErr else { return false }
        unregister()
        registered = shortcut
        registration = replacement
        return true
    }

    func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        registered = nil
    }

    deinit {
        unregister()
        if let handler {
            RemoveEventHandler(handler)
        }
    }
}
