import Foundation
import Speech

nonisolated enum TranscriptionLanguage {
    private static let localeKey = "transcriptionLocale"
    static let defaultLocale = Locale(identifier: "en_US")
    /// Languages Apple's speech models lack, transcribed on this Mac with Whisper instead.
    private static let whisperLocales = [Locale(identifier: "lv_LV")]

    static var selected: Locale {
        get {
            guard let identifier = UserDefaults.standard.string(forKey: localeKey) else {
                return defaultLocale
            }
            return Locale(identifier: identifier)
        }
        set {
            UserDefaults.standard.set(newValue.identifier, forKey: localeKey)
        }
    }

    /// Languages the on-device speech models can transcribe, sorted by name.
    static func supported() async -> [Locale] {
        let appleLocales = await SpeechTranscriber.supportedLocales
        let whisperOnly = whisperLocales.filter { locale in !appleLocales.contains { matches($0, locale) } }
        return (appleLocales + whisperOnly)
            .sorted { title(for: $0).localizedStandardCompare(title(for: $1)) == .orderedAscending }
    }

    static func title(for locale: Locale) -> String {
        // Swiss German speech uses de-CH, which transcribes into Standard German (no dialect model exists).
        return Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    static func usesWhisper(_ locale: Locale) -> Bool {
        whisperLocales.contains { matches($0, locale) }
    }

    static func matches(_ lhs: Locale, _ rhs: Locale) -> Bool {
        lhs.identifier(.bcp47) == rhs.identifier(.bcp47)
    }
}
