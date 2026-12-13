import AppKit

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

for layout in RussianLayout.allCases {
    expect(layout.flip("ghbdtn") == "привет", "EN → RU")
    expect(layout.flip("Руддщ") == "Hello", "RU → EN")
    expect(layout.flip("Ghbdtn Привет") == "Привет Ghbdtn", "Смешанный текст")
    expect(layout.flip("GHBDTN!") == "ПРИВЕТ!", "Регистр")
    expect(layout.flip("[];'.,{}:\"<>") == "хъжэюбХЪЖЭБЮ", "Пары знаков")
    expect(layout.flip("🪄 42\n\t!?") == "🪄 42\n\t!?", "Другие символы")
    let alphabet = "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
    let letters = alphabet + alphabet.lowercased()
    let punctuation = String((32...126).map { Character(Unicode.Scalar($0)!) })
    let original = "👨‍👧‍👦\n" + letters + punctuation + "\r\nПривет ghbdtn"
    expect(layout.flip(layout.flip(original)) == original, "Повторное нажатие")
    expect(layout.flip(letters).allSatisfy(\.isASCII), "Все 33 буквы")
    expect(layout.flip("") == "", "Пустая строка")
}
expect(RussianLayout.apple.flip("\\|") == "ёЁ", "Русская Apple")
expect(RussianLayout.pc.flip("`~") == "ёЁ", "Русская ПК")
expect(RussianLayout.language(of: "Aб") == nil, "Равное количество букв")
expect(RussianLayout.language(of: "123") == nil, "Цифры")
expect(RussianLayout.language(of: "я hello") == "en", "Выбор английского языка")
expect(RussianLayout.language(of: "Привет!") == "ru", "Выбор русского языка")

for bundle in ["com.openai.codex", "com.openai.chat", "com.anysphere.sand"] {
    let editor = EditorKind(bundleID: bundle)
    expect(editor == .chat, "Режим ввода чата для \(bundle)")
    expect(editor.selection(text: "ghbdtn", length: 6) == .text("ghbdtn"), "Выделение в чате")
    expect(editor.selection(text: "", length: 6) == .copy, "Редактор вернул только диапазон")
    expect(editor.selection(text: nil, length: nil) == .copy, "Редактор не передал данные выделения")
    expect(editor.selection(text: "ghbdtn", length: 0) == .copy, "Противоречивые данные")
}
let note = EditorKind(bundleID: "md.obsidian")
expect(note == .obsidian, "Режим Obsidian")
expect(note.selection(text: nil, length: nil) == .skip, "Защита от копирования строки")
expect(note.selection(text: "", length: 0) == .skip, "Курсор в заметке")
expect(note.selection(text: nil, length: 6) == .copy, "Диапазон в Obsidian")
expect(note.selection(text: "🙌ghbdtn", length: 8) == .text("🙌ghbdtn"), "Длина в UTF-16")
let native = EditorKind(bundleID: "com.apple.TextEdit")
expect(native == .standard, "Обычное поле")
expect(native.selection(text: "", length: 0) == .skip, "Пустое выделение")
expect(native.selection(text: nil, length: nil, requiresExplicitRange: true) == .skip, "Защита IDE")

var tap = DoubleTap()
expect(!tap.update(down: true, time: 0), "Нажатие")
expect(!tap.update(down: false, time: 0.1), "Одиночное нажатие")
expect(!tap.update(down: true, time: 0.2), "Второе нажатие")
expect(tap.update(down: false, time: 0.3), "Двойное нажатие")
expect(!tap.update(down: true, time: 1), "Сброс")
expect(!tap.update(down: false, time: 2), "Долгое нажатие")
expect(!tap.update(down: true, time: 2.1), "После удержания")
expect(!tap.update(down: false, time: 2.2), "Удержание не считается нажатием")

let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
let item = NSPasteboardItem()
item.setString("Оригинал", forType: .string)
item.setData(Data([42, 0, 44]), forType: .init("app.keyflip.test"))
expect(board.writeObjects([item]), "Создание тестового буфера")
let snapshot = ClipboardSnapshot(board)!
board.clearContents()
board.setString("Вставка", forType: .string)
snapshot.restore(board, ifUnchanged: board.changeCount)
expect(board.string(forType: .string) == "Оригинал", "Восстановление строки")
expect(board.data(forType: .init("app.keyflip.test")) == Data([42, 0, 44]), "Восстановление данных")
let revision = board.changeCount
board.clearContents()
board.setString("Новое копирование", forType: .string)
snapshot.restore(board, ifUnchanged: revision)
expect(board.string(forType: .string) == "Новое копирование", "Сохранение нового содержимого")
print("KeyFlip: все проверки пройдены")
