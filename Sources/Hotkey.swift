import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var key: UInt32 = 9
    var modifiers = UInt32(optionKey)
    var label = "⌥ V"

    init() {}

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

    init() {
        var event = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                let hotkey = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
                hotkey.action?()
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil else { return false }
        var replacement: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x434C4954, id: 1)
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
        if let registration {
            UnregisterEventHotKey(registration)
        }
        registration = replacement
        return true
    }

    deinit {
        if let registration {
            UnregisterEventHotKey(registration)
        }
        if let handler {
            RemoveEventHandler(handler)
        }
    }
}
