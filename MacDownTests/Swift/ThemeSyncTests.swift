import XCTest
@testable import MacDown

/// One theme for both panes, or one each.
final class ThemeSyncTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func service(_ yaml: String) throws -> ThemeService {
        try yaml.write(to: directory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        return ThemeService(configDirectory: directory, cacheDirectory: directory.appendingPathComponent("cache"))
    }

    func testSyncedThemesIgnoreThePerPaneKeys() throws {
        let themes = try service("theme: Dracula\neditor-theme: Nord\npreview-theme: Full White\n")
        XCTAssertEqual(themes.editorTheme()?.name, "Dracula")
        XCTAssertEqual(themes.previewTheme()?.name, "Dracula")
    }

    func testUnsyncedPanesHaveTheirOwnThemes() throws {
        let themes = try service("theme: Dracula\nsync-themes: false\neditor-theme: Nord\npreview-theme: GitHub Light\n")
        XCTAssertEqual(themes.editorTheme()?.name, "Nord")
        XCTAssertEqual(themes.previewTheme()?.name, "GitHub Light")
        let css = try String(contentsOf: try XCTUnwrap(themes.previewStylesheetURL(isDark: false)), encoding: .utf8)
        XCTAssertTrue(css.contains("color-scheme: light"), "The preview takes its own theme")
    }

    func testAPaneWithoutAThemeUsesTheDefaultLook() throws {
        let themes = try service("theme: Dracula\nsync-themes: false\neditor-theme: Nord\n")
        XCTAssertNil(themes.previewTheme())
        XCTAssertNil(themes.previewStylesheetURL(isDark: false))
    }

    func testPreviewAppearanceFollowsItsOwnTheme() throws {
        let themes = try service("sync-themes: false\neditor-theme: Dracula\npreview-theme: GitHub Light\n")
        let dark = themes.editorTheme(), light = themes.previewTheme()
        let system = NSAppearance(named: .aqua)
        XCTAssertEqual(PreviewController.appearance(preview: light, editor: dark, system: system)?.name, .aqua)
        XCTAssertEqual(PreviewController.appearance(preview: dark, editor: light, system: system)?.name, .darkAqua)
        XCTAssertEqual(PreviewController.appearance(preview: nil, editor: dark, system: system)?.name, .aqua,
                       "A dark editor must not darken the default preview")
        XCTAssertNil(PreviewController.appearance(preview: nil, editor: nil, system: system))
    }
}
