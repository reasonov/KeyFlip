import AppKit
import SwiftUI
import ServiceManagement

final class Preferences: ObservableObject {
    private let defaults = UserDefaults.standard
    private let hotKey = HotKey()
    private let editor = SelectionEditor()
    private var recorder: Any?

    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "enabled"); register() }
    }
    @Published var trigger: Trigger {
        didSet { defaults.set(trigger.rawValue, forKey: "trigger"); register() }
    }
    @Published var layout: RussianLayout {
        didSet { defaults.set(layout.rawValue, forKey: "layout") }
    }
    @Published var switchInput: Bool {
        didSet { defaults.set(switchInput, forKey: "switchInput") }
    }
    @Published private(set) var shortcut: Shortcut
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var recording = false
    @Published private(set) var shortcutError = ""
    @Published private(set) var loginError = ""
    @Published private(set) var login = SMAppService.mainApp.status
    var accessChanged: (Bool) -> Void = { _ in }

    var title: String { trigger == .combo ? shortcut.title : trigger.rawValue }

    init() {
        let saved = UserDefaults.standard
        enabled = saved.object(forKey: "enabled") as? Bool ?? true
        switchInput = saved.bool(forKey: "switchInput")
        layout = RussianLayout(rawValue: saved.string(forKey: "layout") ?? "") ?? InputSources.detectedLayout
        trigger = Trigger(rawValue: saved.string(forKey: "trigger") ?? "") ?? .combo
        let data = saved.data(forKey: "shortcut") ?? Data()
        shortcut = (try? JSONDecoder().decode(Shortcut.self, from: data)) ?? .standard
        hotKey.onTrigger = { [weak self] window in self?.perform(in: window) }
        register()
    }

    private func register() {
        hotKey.stop()
        shortcutError = ""
        guard enabled, !recording else { return }
        if !hotKey.start(trigger, shortcut: shortcut) {
            shortcutError = "Не удалось назначить клавиши. Выберите другое сочетание."
        }
    }

    func refreshAccess() {
        let access = AXIsProcessTrusted()
        guard access != trusted else { return }
        trusted = access
        accessChanged(access)
        // A permission change can be observed inside the current hot-key callback.
        DispatchQueue.main.async { [weak self] in self?.register() }
    }

    func refresh() {
        refreshAccess()
        let status = SMAppService.mainApp.status
        if status != login { login = status }
    }

    func perform(in localWindow: NSWindow? = nil) {
        guard enabled, !recording else { return }
        if localWindow != nil || NSApp.isActive {
            guard let view = (localWindow ?? NSApp.keyWindow)?.firstResponder as? NSTextView, view.isEditable else { return }
            let range = view.selectedRange()
            guard range.length > 0 else { return }
            let input = (view.string as NSString).substring(with: range)
            let output = layout.flip(input)
            guard input != output else { return }
            view.insertText(output, replacementRange: range)
            view.setSelectedRange(NSRange(location: range.location, length: output.utf16.count))
            if switchInput { InputSources.select(for: output, layout: layout) }
        } else {
            refreshAccess()
            guard trusted else { return }
            editor.run(layout: layout, switchInput: switchInput)
        }
    }

    func record() {
        guard !recording else { cancelRecording(); return }
        hotKey.stop()
        shortcutError = ""
        recording = true
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.cancelRecording()
            } else if let value = Shortcut(event: event) {
                guard self.hotKey.start(.combo, shortcut: value) else {
                    self.shortcutError = "Это сочетание занято. Нажмите другое или Esc для отмены."
                    return nil
                }
                self.shortcut = value
                self.defaults.set(try? JSONEncoder().encode(value), forKey: "shortcut")
                self.cancelRecording()
            } else {
                self.shortcutError = "Используйте ⌃, ⌥ или ⌘. Сочетания ⌘C и ⌘V нужны для замены."
            }
            return nil
        }
    }

    func cancelRecording() {
        guard recording else { return }
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        recording = false
        register()
    }

    func openAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func enableLoginOnInstall() {
        let directory = Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path
        guard ["/Applications", NSHomeDirectory() + "/Applications"].contains(directory),
              !defaults.bool(forKey: "loginConfigured") else { return }
        if login == .notRegistered { setLogin(true) }
    }

    func setLogin(_ value: Bool) {
        defaults.set(true, forKey: "loginConfigured")
        loginError = ""
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refresh() }
    }

    func terminate() {
        editor.finishClipboard()
        hotKey.stop()
    }
}

struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    @State private var example = "ghbdtn"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("KeyFlip").font(.title2.bold())
                    Text("Исправление раскладки  ·  EN ↔ RU").foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Включено", isOn: $preferences.enabled).toggleStyle(.switch).labelsHidden()
                    .disabled(preferences.recording)
            }.padding(.horizontal, 22).padding(.top, 14)
            Form {
                if !preferences.trusted {
                    Section {
                        Label("macOS не дала этой версии KeyFlip доступ к другим приложениям. Если переключатель уже включён, удалите KeyFlip из списка кнопкой «−» и добавьте заново из «Программ» кнопкой «+».",
                              systemImage: "lock.shield").fixedSize(horizontal: false, vertical: true)
                        Button("Открыть настройки доступа…") { preferences.openAccess() }
                    }
                }
                Section("Горячая клавиша") {
                    Picker("Способ запуска", selection: $preferences.trigger) {
                        ForEach(Trigger.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.disabled(preferences.recording)
                    if preferences.trigger == .combo {
                        LabeledContent("Сочетание") {
                            Button(preferences.recording ? "Нажмите клавиши…  Esc для отмены" : preferences.shortcut.title) {
                                preferences.record()
                            }
                        }
                    }
                    if !preferences.shortcutError.isEmpty {
                        Text(preferences.shortcutError).foregroundStyle(.red)
                    }
                }

                Section("Поведение") {
                    Picker("Русская раскладка", selection: $preferences.layout) {
                        ForEach(RussianLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Переключать язык ввода после замены", isOn: $preferences.switchInput)
                    Toggle("Открывать при входе в систему", isOn: Binding(
                        get: { preferences.login == .enabled || preferences.login == .requiresApproval },
                        set: { preferences.setLogin($0) }
                    ))
                    if preferences.login == .requiresApproval {
                        Button("Разрешить в объектах входа…") { SMAppService.openSystemSettingsLoginItems() }
                    } else if !preferences.loginError.isEmpty {
                        Text(preferences.loginError).foregroundStyle(.red)
                    }
                }.disabled(preferences.recording)
                Section("Проверка") {
                    TextField("Текст", text: $example).labelsHidden().textFieldStyle(.roundedBorder)
                    Text("Выделите текст и нажмите \(preferences.title). Повторите для отмены.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.formStyle(.grouped)
        }
        .frame(width: 480, height: preferences.trusted ? 550 : 705)
    }
}
