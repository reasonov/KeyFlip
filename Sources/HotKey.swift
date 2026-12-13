import AppKit
import Carbon

enum Trigger: String, CaseIterable {
    case combo = "Сочетание клавиш"
    case shift = "Дважды ⇧ Shift"
    case control = "Дважды ⌃ Control"
    case option = "Дважды ⌥ Option"

    var modifier: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .control: return .control
        case .option: return .option
        case .combo: return []
        }
    }
}

struct Shortcut: Codable, Equatable {
    var key: UInt32
    var modifiers: UInt32
    var title: String

    static let standard = Shortcut(key: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey),
                                   title: "⌃⌥Пробел")

    func matches(_ event: NSEvent) -> Bool {
        guard key == event.keyCode, let typed = Shortcut(event: event) else { return false }
        return modifiers == typed.modifiers
    }

    init(key: UInt32, modifiers: UInt32, title: String) {
        self.key = key
        self.modifiers = modifiers
        self.title = title
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
        let modifiers = flags.intersection([.command, .option, .control, .shift])
        if modifiers == .command && [kVK_ANSI_C, kVK_ANSI_V].contains(Int(event.keyCode)) { return nil }
        let names = [kVK_Space: "Пробел", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
                     kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        let label = names[Int(event.keyCode)] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !label.isEmpty, label.unicodeScalars.allSatisfy({ $0.value < 0xf700 }) else { return nil }
        let parts: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
            (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
        ]
        let active = parts.filter { flags.contains($0.0) }
        self.init(key: UInt32(event.keyCode),
                  modifiers: UInt32(active.reduce(0) { $0 | $1.1 }),
                  title: active.map { $0.2 }.joined() + label)
    }
}

struct DoubleTap {
    private var pressed: TimeInterval?
    private var released: TimeInterval?

    mutating func update(down: Bool, time: TimeInterval) -> Bool {
        if down {
            pressed = time
            return false
        }
        guard let start = pressed, time - start <= 0.4 else {
            self = DoubleTap()
            return false
        }
        pressed = nil
        if let previous = released, start - previous <= 0.35 {
            released = nil
            return true
        }
        released = time
        return false
    }
}

final class HotKey {
    var onTrigger: (NSWindow?) -> Void = { _ in }
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var monitors: [Any] = []
    private var tap = DoubleTap()

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x4B464C50 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue().onTrigger(nil)
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        stop()
        if let handler { RemoveEventHandler(handler) }
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        tap = DoubleTap()
    }

    func start(_ trigger: Trigger, shortcut: Shortcut) -> Bool {
        stop()
        if trigger == .combo {
            let id = EventHotKeyID(signature: 0x4B464C50, id: 1)
            guard handler != nil, RegisterEventHotKey(shortcut.key, shortcut.modifiers, id,
                GetApplicationEventTarget(), 0, &hotKey) == noErr else { return false }
            // Events delivered directly to a window can bypass the system hot key.
            if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
                guard shortcut.matches(event) else { return event }
                if !event.isARepeat { self?.onTrigger(event.window) }
                return nil
            }) {
                monitors.append(local)
            }
            return true
        }

        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let observe: (NSEvent, NSWindow?) -> Void = { [weak self] event, localWindow in
            guard let self else { return }
            let flags = event.modifierFlags.intersection([.command, .shift, .control, .option, .function])
            guard event.type == .flagsChanged, flags.isEmpty || flags == trigger.modifier else {
                self.tap = DoubleTap()
                return
            }
            if self.tap.update(down: !flags.isEmpty, time: event.timestamp) {
                self.onTrigger(localWindow)
            }
        }
        guard let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            observe(event, nil)
        }) else { return false }
        monitors.append(global)
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            observe(event, event.window)
            return event
        }) {
            monitors.append(local)
        }
        return true
    }
}
