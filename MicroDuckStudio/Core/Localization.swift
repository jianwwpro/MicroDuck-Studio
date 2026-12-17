import Foundation
import SwiftUI

/// 应用语言：跟随系统 / 简体中文 / English。
final class AppLanguage: ObservableObject {
    static let shared = AppLanguage()
    private static let storageKey = "studio.language"

    enum Mode: String, CaseIterable, Identifiable {
        case system
        case zh
        case en

        var id: String { rawValue }
    }

    @Published var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.storageKey)
            LanguageRuntime.current = Self.resolve(mode)
        }
    }

    var effectiveCode: String { Self.resolve(mode) }

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.storageKey) ?? Mode.system.rawValue
        let resolved = Mode(rawValue: saved) ?? .system
        mode = resolved
        LanguageRuntime.current = Self.resolve(resolved)
    }

    private static func resolve(_ mode: Mode) -> String {
        switch mode {
        case .zh: return "zh"
        case .en: return "en"
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh") ? "zh" : "en"
        }
    }
}

/// 轻量运行时翻译：源码以中文作为 key，英文模式下查 `en.json`。
enum LanguageRuntime {
    /// 当前语言代码（zh / en）。
    static var current = "zh"

    static let en: [String: String] = {
        guard let url = Bundle.main.url(forResource: "en", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }()

    static func translate(_ key: String, args: [String]) -> String {
        if current == "en", let template = en[key] {
            var result = template
            for (index, arg) in args.enumerated() {
                result = result.replacingOccurrences(of: "{{\(index)}}", with: arg)
            }
            return result
        }
        var result = key
        for arg in args {
            guard let range = result.range(of: "%@") else { break }
            result.replaceSubrange(range, with: arg)
        }
        return result
    }
}

/// 本地化字符串 helper：`L("中文")` 或 `L("共 %@ 项", String(count))`。
func L(_ key: String, _ args: String...) -> String {
    LanguageRuntime.translate(key, args: args)
}
