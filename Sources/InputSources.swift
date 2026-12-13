import Carbon

enum InputSources {
    static func enabled() -> [(id: String, source: TISInputSource)] {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout!] as CFDictionary
        let layouts = TISCreateInputSourceList(filter, false).takeRetainedValue() as! [TISInputSource]
        return layouts.compactMap { layout in
            guard let property = TISGetInputSourceProperty(layout, kTISPropertyInputSourceID) else { return nil }
            let id = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
            return (id, layout)
        }
    }

    static var detectedLayout: RussianLayout {
        let ids = enabled().map(\.id)
        return RussianLayout.allCases.first { ids.contains($0.sourceID) } ?? .apple
    }

    static func select(for result: String, layout: RussianLayout) {
        guard let language = RussianLayout.language(of: result) else { return }
        let targets = language == "ru" ? [layout.sourceID] : [
            "com.apple.keylayout.US", "com.apple.keylayout.ABC", "com.apple.keylayout.British"
        ]
        let layouts = enabled()
        for id in targets {
            if let target = layouts.first(where: { $0.id == id }) {
                TISSelectInputSource(target.source)
                return
            }
        }
    }
}
