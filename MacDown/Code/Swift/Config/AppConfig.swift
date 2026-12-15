import Foundation
import Yams

/// Typed view of `config.yaml`.
///
/// Every key is optional in the file. Missing keys use the defaults below, so
/// an empty or missing file is valid. Unknown keys are ignored.
struct AppConfig: Equatable {
    enum Interface: String, Equatable {
        case classic
        case modern
    }

    struct Editor: Equatable {
        var ligatures = true
        var spellCheck = true
        var multiCursor = true
        var vim = false
    }

    struct Git: Equatable {
        var enabled = true
    }

    struct Lint: Equatable {
        var enabled = false
        /// Rule names. Empty means "use the default rule set".
        var rules: [String] = []
    }

    struct Charts: Equatable {
        /// Allow Vega-Lite `data.url` values that use http(s).
        var vegaLiteRemoteData = false
    }

    struct Fonts: Equatable {
        /// Reading font: a name from the font list ("Georgia", "JetBrains Mono Nerd Font") or any installed family.
        var body: String?
        /// Code font, the same way ("Cartograph CF Nerd Font").
        var code: String?
        /// Reading text size in CSS pixels. Nil keeps the style's own size.
        var size: Int?
    }

    var interface = Interface.classic
    var theme: String?
    /// One theme (`theme`) for both panes, or `editorTheme` and `previewTheme`.
    var syncThemes = true
    var editorTheme: String?
    var previewTheme: String?
    var editor = Editor()
    var git = Git()
    var lint = Lint()
    var charts = Charts()
    var fonts = Fonts()

    static let `default` = AppConfig()

    /// The theme each pane uses. Nil is the default (Studio) look.
    var editorThemeName: String? { syncThemes ? theme : editorTheme }
    var previewThemeName: String? { syncThemes ? theme : previewTheme }
}

// MARK: - Loading

extension AppConfig {
    struct LoadResult {
        var config: AppConfig
        /// Set when the file exists but could not be read or parsed. The
        /// config is then the default one.
        var error: Error?
    }

    /// Reads a config file. Never throws and never crashes: a missing file is
    /// the default config, and a broken file is the default config plus `error`.
    static func load(from url: URL = ConfigDirectory.configFile) -> LoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return LoadResult(config: .default, error: nil)
        }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            return LoadResult(config: try parse(text), error: nil)
        } catch {
            return LoadResult(config: .default, error: error)
        }
    }

    static func parse(_ yaml: String) throws -> AppConfig {
        guard let root = try Yams.load(yaml: yaml) else { return .default }
        guard let dict = root as? [String: Any] else {
            throw ConfigError.notAMapping
        }
        var config = AppConfig()

        if let value = dict["interface"] {
            guard let text = value as? String, let interface = Interface(rawValue: text.lowercased()) else {
                throw ConfigError.invalidValue(key: "interface", expected: "classic or modern")
            }
            config.interface = interface
        }
        if let value = dict["theme"] {
            guard let text = value as? String else {
                throw ConfigError.invalidValue(key: "theme", expected: "a theme name")
            }
            config.theme = text
        }
        try setBool(&config.syncThemes, dict, "sync-themes", parent: nil)
        for key in ["editor-theme", "preview-theme"] {
            guard let value = dict[key] else { continue }
            guard let text = value as? String else {
                throw ConfigError.invalidValue(key: key, expected: "a theme name")
            }
            if key == "editor-theme" { config.editorTheme = text } else { config.previewTheme = text }
        }
        if let section = try mapping(dict["editor"], key: "editor") {
            try setBool(&config.editor.ligatures, section, "ligatures", parent: "editor")
            try setBool(&config.editor.spellCheck, section, "spell-check", parent: "editor")
            try setBool(&config.editor.multiCursor, section, "multi-cursor", parent: "editor")
            try setBool(&config.editor.vim, section, "vim", parent: "editor")
        }
        if let section = try mapping(dict["git"], key: "git") {
            try setBool(&config.git.enabled, section, "enabled", parent: "git")
        }
        if let section = try mapping(dict["lint"], key: "lint") {
            try setBool(&config.lint.enabled, section, "enabled", parent: "lint")
            if let rules = section["rules"] {
                guard let list = rules as? [String] else {
                    throw ConfigError.invalidValue(key: "lint.rules", expected: "a list of rule names")
                }
                config.lint.rules = list
            }
        }
        if let section = try mapping(dict["fonts"], key: "fonts") {
            for (key, assign) in [("body", { (v: String?) in config.fonts.body = v }), ("code", { (v: String?) in config.fonts.code = v })] {
                if let value = section[key] {
                    guard let text = value as? String else {
                        throw ConfigError.invalidValue(key: "fonts.\(key)", expected: "a font name")
                    }
                    assign(text.trimmingCharacters(in: .whitespaces))
                }
            }
        }
        if let value = try mapping(dict["fonts"], key: "fonts")?["size"] {
            guard let size = value as? Int, (8...40).contains(size) else {
                throw ConfigError.invalidValue(key: "fonts.size", expected: "a number from 8 to 40")
            }
            config.fonts.size = size
        }
        if let section = try mapping(dict["charts"], key: "charts") {
            try setBool(&config.charts.vegaLiteRemoteData, section, "vega-lite-remote-data", parent: "charts")
        }
        return config
    }

    private static func mapping(_ value: Any?, key: String) throws -> [String: Any]? {
        guard let value = value else { return nil }
        guard let dict = value as? [String: Any] else {
            throw ConfigError.invalidValue(key: key, expected: "a mapping")
        }
        return dict
    }

    private static func setBool(_ target: inout Bool, _ section: [String: Any], _ key: String, parent: String?) throws {
        guard let value = section[key] else { return }
        guard let flag = value as? Bool else {
            throw ConfigError.invalidValue(key: parent.map { "\($0).\(key)" } ?? key, expected: "true or false")
        }
        target = flag
    }
}

enum ConfigError: Error, Equatable, LocalizedError {
    case notAMapping
    case invalidValue(key: String, expected: String)

    var errorDescription: String? {
        switch self {
        case .notAMapping:
            return "The config file must contain key/value pairs at the top level."
        case let .invalidValue(key, expected):
            return "Invalid value for “\(key)”. Expected \(expected)."
        }
    }
}
