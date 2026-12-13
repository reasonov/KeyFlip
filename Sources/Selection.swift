import AppKit
import Carbon

enum EditorKind {
    case standard, chat, obsidian

    init(bundleID: String?) {
        switch bundleID {
        case "com.openai.codex", "com.openai.chat", "com.anysphere.sand": self = .chat
        case "md.obsidian": self = .obsidian
        default: self = .standard
        }
    }

    enum Selection: Equatable {
        case skip, copy, text(String)
    }

    func selection(text: String?, length: Int?, requiresExplicitRange: Bool = false) -> Selection {
        if self == .standard {
            if length == 0 || text == "" { return .skip }
            if let text { return .text(text) }
            return length == nil && requiresExplicitRange ? .skip : .copy
        }

        // A web editor may expose just one of AXSelectedText and AXSelectedTextRange.
        if self == .obsidian && length == 0 { return .skip }
        if let text, !text.isEmpty {
            if let length, length != text.utf16.count { return .copy }
            return .text(text)
        }
        // Obsidian can copy the entire line when the selection is empty.
        if self == .obsidian && length == nil { return .skip }
        return .copy
    }
}

private struct Focus {
    let pid: pid_t
    let element: AXUIElement
    let editor: EditorKind

    static func prepareEditor(_ app: NSRunningApplication) {
        guard let bundle = app.bundleURL else { return }
        let framework = bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        guard EditorKind(bundleID: app.bundleIdentifier) != .standard ||
              FileManager.default.fileExists(atPath: framework.path) else { return }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.3)
        AXUIElementSetAttributeValue(target, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        pid = app.processIdentifier
        editor = EditorKind(bundleID: app.bundleIdentifier)
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.3)
        var object: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXFocusedUIElementAttribute as CFString, &object) == .success,
              let object, CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        let focused = object as! AXUIElement
        element = editor == .standard ? focused : Self.editableParent(of: focused)
        AXUIElementSetMessagingTimeout(element, 0.3)
        let role = attribute(kAXRoleAttribute) as? String ?? ""
        let subrole = attribute(kAXSubroleAttribute) as? String
        guard subrole != kAXSecureTextFieldSubrole,
              ![kAXButtonRole, kAXMenuItemRole, kAXStaticTextRole, "AXLink", kAXImageRole,
                kAXTableRole, kAXOutlineRole, kAXListRole].contains(role) else { return nil }

        // Copy in a terminal can target scrollback. Pasting there sends input to a shell.
        let terminals = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
                         "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty"]
        if terminals.contains(app.bundleIdentifier ?? ""), role != kAXTextFieldRole { return nil }
        if let ranges = attribute(kAXSelectedTextRangesAttribute) as? [AXValue], ranges.count > 1 { return nil }
    }

    // Chromium can expose a text leaf or a group within an editable field.
    private static func editableParent(of focused: AXUIElement) -> AXUIElement {
        var current = focused
        for _ in 0...4 {
            let role = attribute(kAXRoleAttribute, of: current) as? String
            if role == kAXTextAreaRole || role == kAXTextFieldRole { return current }
            guard role == kAXStaticTextRole || role == kAXGroupRole,
                  let parent = attribute(kAXParentAttribute, of: current),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = parent as! AXUIElement
        }
        return focused
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }

    private func attribute(_ name: String) -> CFTypeRef? {
        Self.attribute(name, of: element)
    }

    var current: Bool {
        guard let other = Focus() else { return false }
        return pid == other.pid && CFEqual(element, other.element)
    }

    var text: String? { attribute(kAXSelectedTextAttribute) as? String }

    func stillSelected(_ original: String?, range expected: CFRange?) -> Bool {
        guard current else { return false }
        if let original, text != original { return false }
        guard let expected else { return true }
        guard let range else { return false }
        return range.location == expected.location && range.length == expected.length
    }

    var requiresExplicitRange: Bool {
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        return ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode"].contains(bundle)
            || bundle.hasPrefix("com.jetbrains.")
    }

    var range: CFRange? {
        guard let value = attribute(kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &result), result.location >= 0 else { return nil }
        return result
    }

    func replace(with output: String) -> Bool {
        let name = kAXSelectedTextAttribute as CFString
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, name, &writable) == .success, writable.boolValue else {
            return false
        }
        let status = AXUIElementSetAttributeValue(element, name, output as CFString)
        // A timeout may mean the edit already happened. Never paste a second time.
        return status == .success || status == .cannotComplete
    }

    func select(_ selection: CFRange) -> Bool {
        var target = selection
        guard let value = AXValueCreate(.cfRange, &target) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    func matches(_ output: String, at selection: CFRange) -> Bool? {
        var target = selection
        guard let parameter = AXValueCreate(.cfRange, &target) else { return nil }
        var value: CFTypeRef?
        AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                   parameter, &value)
        guard let string = value as? String else { return nil }
        return string == output
    }
}

struct ClipboardSnapshot {
    private let items: [NSPasteboardItem]

    init?(_ board: NSPasteboard) {
        let revision = board.changeCount
        var saved: [NSPasteboardItem] = []
        for item in board.pasteboardItems ?? [] {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), copy.setData(data, forType: type) else { return nil }
            }
            saved.append(copy)
        }
        guard revision == board.changeCount else { return nil }
        items = saved
    }

    func restore(_ board: NSPasteboard, ifUnchanged revision: Int) {
        guard board.changeCount == revision else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}

final class SelectionEditor {
    private static let eventTag: Int64 = 0x4B464C50
    private var busy = false
    private var interrupted = false
    private var monitor: Any?
    private var pendingRestore: (() -> Void)?

    func finishClipboard() {
        pendingRestore?()
        pendingRestore = nil
    }

    func run(layout: RussianLayout, switchInput: Bool) {
        guard !busy, AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return }
        busy = true
        interrupted = false
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) != SelectionEditor.eventTag {
                self?.interrupted = true
            }
        }
        Task { @MainActor in
            defer {
                finishClipboard()
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
                busy = false
            }
            Focus.prepareEditor(app)
            // Wait for the renderer to publish its accessibility tree on first use.
            if EditorKind(bundleID: app.bundleIdentifier) != .standard {
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            // Let the user release the shortcut before generating copy/paste events.
            for _ in 0..<50 {
                if NSEvent.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard NSEvent.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty,
                  !interrupted, let target = Focus(), target.pid == app.processIdentifier else { return }
            if let output = await edit(target, layout: layout), switchInput, !interrupted, target.current {
                InputSources.select(for: output, layout: layout)
            }
        }
    }

    @MainActor
    private func edit(_ target: Focus, layout: RussianLayout) async -> String? {
        let reported = target.range
        let selection = target.editor.selection(text: target.text, length: reported?.length,
                                                requiresExplicitRange: target.requiresExplicitRange)
        guard selection != .skip else { return nil }
        let range = reported?.length == 0 ? nil : reported

        let board = NSPasteboard.general
        var saved: ClipboardSnapshot?
        var copyRevision: Int?
        let selected: String?
        let input: String
        if case .text(let text) = selection {
            selected = text
            input = text
        } else {
            selected = nil
            // Some web editors expose no AX selection. Require a fresh copy.
            guard let snapshot = ClipboardSnapshot(board), !interrupted, target.current else { return nil }
            saved = snapshot
            let previous = board.changeCount
            send(kVK_ANSI_C, to: target.pid, flags: .maskCommand)
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 15_000_000)
                guard !interrupted else { return nil }
                if board.changeCount != previous { break }
            }
            let copied = board.changeCount
            guard copied != previous else { return nil }
            copyRevision = copied
            pendingRestore = { snapshot.restore(board, ifUnchanged: copied) }
            guard let string = board.string(forType: .string), board.changeCount == copied else { return nil }
            // Editors can copy an entire line with an empty selection.
            guard range != nil || (!string.hasSuffix("\n") && !string.hasSuffix("\r") &&
                !(board.types ?? []).contains(where: { $0.rawValue.lowercased().contains("lineblock") })) else {
                return nil
            }
            if target.editor == .obsidian, let range, string.utf16.count != range.length { return nil }
            input = string
        }

        guard !input.isEmpty else { return nil }
        let result = layout.flip(input)
        guard input != result, !interrupted, target.stillSelected(selected, range: range) else { return nil }

        // Paste gives the editor a normal input event so its document model is updated.
        if target.editor != .standard || selected == nil || !target.replace(with: result) {
            guard let snapshot = saved ?? ClipboardSnapshot(board),
                  !interrupted, target.stillSelected(selected, range: range) else { return nil }
            if let copyRevision, board.changeCount != copyRevision { return nil }
            board.clearContents()
            let success = board.setString(result, forType: .string)
            let revision = board.changeCount
            pendingRestore = { snapshot.restore(board, ifUnchanged: revision) }
            guard success else { return nil }
            send(kVK_ANSI_V, to: target.pid, flags: .maskCommand)
            try? await Task.sleep(nanoseconds: target.editor == .standard ? 180_000_000 : 260_000_000)
            finishClipboard()
        }

        guard !interrupted, target.current else { return nil }
        if let range {
            let updated = CFRange(location: range.location, length: result.utf16.count)
            guard let now = target.range else { return nil }
            if now.length > 0 { return target.text == result ? result : nil }
            guard now.location == updated.location + updated.length,
                  target.matches(result, at: updated) != false else { return nil }
            if target.select(updated) {
                if target.editor == .standard { return result }
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard !interrupted, target.current, let current = target.range,
                      current.length == 0, current.location == now.location else { return result }
            }
        } else if let after = target.text, !after.isEmpty {
            return after == result ? result : nil
        }

        // With no writable AX range, limit synthetic selection to short, plain lines.
        if result.utf16.count <= 160, result.allSatisfy({ !$0.isNewline && $0.utf16.count == 1 }) {
            for _ in result { send(kVK_LeftArrow, to: target.pid, flags: .maskShift) }
        }
        return result
    }

    private func send(_ code: Int, to pid: pid_t, flags: CGEventFlags) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down) else { return }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
            event.postToPid(pid)
        }
    }
}
