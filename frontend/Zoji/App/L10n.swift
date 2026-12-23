import Foundation

enum L10n {
    /// The language iOS selected for this app. This respects both the device's
    /// preferred languages and Settings > Zoji > Preferred Language.
    static var languageIdentifier: String {
        Bundle.main.preferredLocalizations.first
            ?? Locale.autoupdatingCurrent.language.languageCode?.identifier
            ?? "zh-Hans"
    }

    static var usesEnglish: Bool {
        languageIdentifier.lowercased().hasPrefix("en")
    }

    static var currentLanguageDisplayName: String {
        usesEnglish ? "English" : "简体中文"
    }

    static var locale: Locale {
        guard let region = Locale.autoupdatingCurrent.region?.identifier else {
            return Locale(identifier: languageIdentifier)
        }
        return Locale(identifier: "\(languageIdentifier)-\(region)")
    }

    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key)
    }

    /// Localizes catalog-backed values that are stored as data (for example,
    /// legacy Chinese breed names and generated reminder titles). Unknown
    /// values are returned unchanged, preserving user-entered content.
    static func dynamic(_ key: String) -> String {
        String(localized: String.LocalizationValue(key))
    }

    static func date(
        _ date: Date,
        dateStyle: Date.FormatStyle.DateStyle,
        timeStyle: Date.FormatStyle.TimeStyle
    ) -> String {
        date.formatted(
            Date.FormatStyle(date: dateStyle, time: timeStyle)
                .locale(locale)
        )
    }
}
