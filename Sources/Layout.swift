import Foundation

enum RussianLayout: String, CaseIterable {
    case apple = "Русская"
    case pc = "Русская — ПК"

    var sourceID: String {
        self == .apple ? "com.apple.keylayout.Russian" : "com.apple.keylayout.RussianWin"
    }

    private static let appleMap = makeMap(yo: ("\\", "|"))
    private static let pcMap = makeMap(yo: ("`", "~"))

    // Each key has exactly one partner, even when both alphabets occur in a word.
    private static func makeMap(yo: (Character, Character)) -> [Character: Character] {
        let english = Array("qwertyuiop[]asdfghjkl;'zxcvbnm,." +
                            "QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>") + [yo.0, yo.1]
        let russian = Array("йцукенгшщзхъфывапролджэячсмитьбю" +
                            "ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮёЁ")
        precondition(english.count == russian.count)
        return Dictionary(uniqueKeysWithValues: zip(english + russian, russian + english))
    }

    func flip(_ text: String) -> String {
        let map = self == .apple ? Self.appleMap : Self.pcMap
        return String(text.map { map[$0] ?? $0 })
    }

    static func language(of result: String) -> String? {
        var balance = 0
        for scalar in result.unicodeScalars {
            switch scalar.value {
            case 65...90, 97...122: balance += 1
            case 0x410...0x44f, 0x401, 0x451: balance -= 1
            default: break
            }
        }
        guard balance != 0 else { return nil }
        return balance > 0 ? "en" : "ru"
    }
}
