# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

MacDown is an open-source Markdown editor for macOS, written in Objective-C with a growing Swift part (Cocoa, AppKit, WebKit). It has a split view: an `NSTextView` editor on the left and a `WKWebView` HTML preview on the right.

## Setup & Build

Always open `MacDown.xcworkspace` (not the `.xcodeproj`), since dependencies come from CocoaPods.

```
git submodule update --init
pod install                      # system CocoaPods; the pinned Bundler gems do not install on current Ruby
make -C Dependency/peg-markdown-highlight   # builds the editor syntax-highlighting parser
```

After pulling, re-run `git submodule update` and `pod install` if builds break. Requires Xcode 27; deployment target is macOS 13.

New Swift code lives in `MacDown/Code/Swift/` (tests in `MacDownTests/Swift/`). After adding or removing Swift files, or a bundled resource folder, run `ruby Tools/sync_xcodeproj.rb` to update the Xcode project. Swift packages (currently Yams) are declared in that script.

Run the app: `Tools/run.sh docs/demo.md` (builds Debug into `./build` and opens it; `docs/demo.md` shows math, Mermaid, Vega-Lite, alerts and more).

Run tests (same as CI, see `.github/workflows/ci.yml`):

```
xcodebuild -workspace MacDown.xcworkspace -scheme MacDown -destination 'platform=macOS' test CODE_SIGNING_ALLOWED=NO
# single test class / method:
xcodebuild -workspace MacDown.xcworkspace -scheme MacDown test -only-testing:MacDownTests/MPUtilityTests
xcodebuild -workspace MacDown.xcworkspace -scheme MacDown test -only-testing:MacDownTests/MPUtilityTests/testMethodName
```

Targets: `MacDown` (app), `MacDownTests` (XCTest, `MacDownTests/MP*Tests.m`), `macdown-cmd` (command-line launcher `macdown`, uses GBCli).

The GitHub-2020 preview stylesheet is generated from Sass: `Tools/GitHub-style-generator` (`make` there, requires node-sass via npm) writes `MacDown/Resources/Styles/GitHub-2020.css`. Don't hand-edit that file.

## Architecture

Source lives in `MacDown/Code/`, with the `MP` class prefix throughout:

- **Application/** – `MPMainController` (app delegate, menus, prefs windows, plug-in loading), `MPToolbarController`, `MPPlugInController`, export panel accessory.
- **Document/** – the core. `MPDocument` is an `NSDocument` subclass owning the editor, preview, split view, export (HTML/PDF), and file I/O. `MPRenderer` converts Markdown to HTML (through the `MPMarkdownEngine` protocol; the engine is `MPCMarkEngine`, Swift, in `Swift/Markdown/`) and feeds it back to the document through a data-source/delegate protocol; it wraps the result in Handlebars templates from `Resources/Templates`. `MPAsset` models the CSS/JS assets (styles, Prism, MathJax, etc.) injected into the rendered HTML.
- **Preferences/** – `MPPreferences` wraps `NSUserDefaults` (via PAPreferences) and is the single source of settings; one view controller per MASPreferences pane.
- **View/** – `MPEditorView` (editor text view) and `MPDocumentSplitView`.
- **Extension/** – Objective-C categories and helpers (autocomplete, HTML tabularize, color parsing, pasteboard types, private WebView headers, etc.).
- **Utility/** – globals, shared helpers, the plug-in protocol (`MPPlugIn`), MathJax listener, and Homebrew subprocess helper (for installing Jekyll/Graphviz-type dependencies).

Rendering flow: editor text change → `MPDocument` → `MPRenderer` (cmark-gfm → HTML, wrapped in a template with selected style/highlighting/MathJax assets) → loaded into the preview `WKWebView` (`Swift/Preview/PreviewController`). Editor syntax highlighting is separate: it uses `Dependency/peg-markdown-highlight` (a git submodule that must be built with `make`).

Other directories: `MacDown/Resources` (styles, themes, templates, JS/CSS, Prism), `MacDown/Localization` and `MacDownTests/*.lproj` (translations managed via Transifex; `Tools/import_translations.py`), `Tools/` (release/version scripts; `generate_version_header.sh` and `update_build_number.sh` run during the Xcode build), `Dependency/` (submodules: peg-markdown-highlight, version).

## Markdown engine

`Swift/Markdown/CMarkEngine.swift`: front matter → `MarkdownExtensionMasker` (finds math, `==x==`, `^x`, `_x_`, `"x"` outside code, swaps in private-use placeholders) → cmark-gfm parse → rewrite headings, code blocks and alerts in the AST → cmark HTML → fill in TOC, task lists and placeholders. Options are semantic (`MPMarkdownRenderOptions`), built from preferences in `MPPreferences+Markdown`. Golden tests: `MacDownTests/Snapshots/{corpus,golden}`; after an intended output change re-record with `TEST_RUNNER_MACDOWN_RECORD_SNAPSHOTS=<abs path to Snapshots/golden>` and review the diff. Benchmarks: `docs/benchmarks.md`.

## New Swift modules (`MacDown/Code/Swift/`)

Headless and unit tested; several are not wired into the UI yet (see the Status table in `docs/MODERNIZATION_PLAN.md`).
- `Config/` – `AppConfig` (typed `config.yaml`).
- `Theme/` – `Theme`, `ThemeManager`, `ThemeCSS`, `ThemeService` (live: adds the generated stylesheet in `MPRenderer.baseStylesheets`).
- `Diagrams` (resources, not Swift): `Resources/Diagrams` loaders for Mermaid and Vega-Lite (lazy, offline in the app, pinned CDN in exported HTML).
- `Preview/` – `PreviewController`, `PreviewSchemeHandler`, `PreviewURL`.
- `Markdown/` – `CMarkEngine`, `MarkdownExtensionMasker`, `TableOfContents`, `AlertBox`, `DocumentOutline`.
- `Editor/MarkdownStyler` – the "Studio" editor theme (live, default): a native `NSTextStorage` styler used instead of `peg-markdown-highlight`. Its preview twin is `Resources/Styles/Studio.css` plus `Extensions/code-blocks.js`; `copyFiles` overwrites the user's copy of `Studio.css` on launch, and `ThemeCSS` must set every `:root` colour variable it declares. `MPPreferences applyStudioLook` moved existing installs over once (`MPStudioLookApplied`).
- `Editor/BlockCloser` – Return after an opening ```` ``` ````, `~~~`, `$$` or `<!--` line adds the closing one (part of the "complete matching characters" setting). `Editor/ViewScale` – View > Zoom In/Out (⌘+, ⌘-), stored as `editorViewScale`, scales both panes; print ignores it. Smart Dashes is always off in the editor, and `MarkdownExtensionMasker` keeps `--`/`---` as typed when SmartyPants is on.
- `Editor/Vim/` – Vim mode (Settings > Features, `editor.vim` in `config.yaml`, off by default). `VimEngine` is headless (modes, motions, operators, text objects, `.`, `/`, `:w` `:q`) and works on a `VimBuffer`; `VimController` adapts the text view (`MPEditorView keyDown`), draws the cursor (block on the character in normal and visual mode with the thin caret hidden, the thin caret in insert mode) and the status bar (`VimStatusBar`, one colour per mode, full width under the editor; it raises the views pinned to the bottom of `editorContainer`). While a command edits text, `isEditing` keeps the typing aids out. Not done: registers, marks, macros, `:s`.
- `Workspace/ExternalChangeWatcher` – each document watches its file (FSEvents on the folder, matched by file name). `MPDocument reloadFromDiskIfChanged` takes over a change made elsewhere through `revertToContentsOfURL`, keeping selection and scroll; it does nothing while the document has unsaved edits or when the disk text equals the editor (its own saves).
- `Lint/` – `Linter` (8 rules, UTF-16 ranges).
- `Git/` – `GitRunner`/`GitRepository` (system git; async).
- `Workspace/` – `WorkspaceTree`, `FuzzyMatcher`, `DirectoryWatcher`.
- `Editor/` – `MultiSelection` (pure multi-cursor logic, not wired) and `EditorStatusController` (live: lint marks, git branch in the window subtitle, ligature font features).
- `Workspace/SidebarController` + `QuickOpenController` (live: per-window sidebar, Quick Open panel; menu items are added in code in `MPMainController.addWorkspaceMenuItems`). Sidebar and tabs exist only for the opened folder (`SidebarController.workspaceRoot`, kept in user defaults): `MPFeatureSettings.applyTabbing` puts files inside it in one tab group and every other window alone. The editor and the preview scroll independently (there is no scroll sync; after a re-render the preview returns to its own last position, `MPDocument` `lastPreviewScrollTop`).
- Look: the app opts out of Liquid Glass with `UIDesignRequiresCompatibility`; keep controls classic and backgrounds solid (no `NSVisualEffectView`, no SF Symbols in chrome).
- `Config/AppConfigStore` writes single keys back to `config.yaml`; `MPFeatureSettings` is its Objective-C face, used by the Settings > Features pane (`MPFeaturesPreferencesViewController`).

Gotcha: directory listings can return `/private/var/...` for `/var/...`. Never compare URLs or strip path prefixes; compare file names or build relative paths while walking.

## Preview (WKWebView)

`MPPreviewController` (Swift) creates the web view in code: the nib only holds a placeholder view, because a `WKURLSchemeHandler` must be set before a `WKWebView` exists. Local files are served through the custom scheme `macdown-file://` (same paths as `file://`; `PreviewSchemeHandler`); `PreviewURL.rewrite` converts `src/href="file://..."` in the page. The page reports its scroll position and size (`PreviewScripts.metrics`); the math-done signal (`MathJaxListener.invokeCallbackForKey_('End')`, a shim kept from the MathJax days) comes from `Resources/KaTeX/katex-init.js`, which loads the bundled KaTeX only if the page has math. Exported HTML uses pinned jsDelivr links instead. Tests: `PreviewTests.swift` (real `WKWebView`), `DocumentPreviewIntegrationTests.swift` (real document window from the nib).

**Typing does not reload the page** (a reload flashed fonts and colours). When only the body changed, `loadHTML` runs `PreviewScripts.update`, which keeps unchanged top-level blocks and highlights, typesets and draws only new ones (`window.MacDownDecorate`, `MacDownMath`, `MacDownDrawDiagrams`). `<!--macdown-scripts-->` in `Default.handlebars` splits body from scripts. A change of styles, scripts, base URL or settings, or a `<script>` in the text, still reloads. A new page script that changes blocks must be run from `update` too.

**Print and PDF** are always light. `Resources/Extensions/print.css` (added last, to every preview style) holds the paper layout; page margins are in `MPDocument printInfo`. Before printing, `PreviewController.prepareForPrinting` waits for the page, keeps titles with what follows (`PreviewScripts.keepTogether`, because WebKit ignores `break-after`) and draws light copies of dark diagrams; `finishPrinting` undoes it. `ThemeCSS` puts dark themes inside `@media screen`.

## iPhone/iPad viewer, fonts and themes

`Viewer/` is a separate universal iOS app (read-only Obsidian vault viewer) on the `ViewerCore` Swift package; see `Viewer/README.md`. Build with `Tools/ipad/build-ipa.sh`; regenerate the Xcode project with `ruby Tools/ipad/make_project.rb`. Themes (`MacDown/Resources/BuiltinThemes`, 19 YAML files) and `Theme/FontCatalog.swift` are shared by the macOS app and the viewer (symlinked into `Viewer/Sources/ViewerCore/Shared`). Colours are chosen only in Settings > Features: `theme` in `config.yaml` for both panes, or with `sync-themes: false`, `editor-theme` and `preview-theme` (no key means the default look). There are no per-pane style menus; the preview style and editor theme are always `Studio`. The `Studio` editor takes its colours from its theme (`StudioPalette`); a light-only or dark-only editor theme sets the window's appearance, and `PreviewController.applyAppearance` keeps the preview on its own. MacDown's own code highlighting themes are in `Resources/CodeThemes`. macOS preview, print and export fonts are set in Settings > Rendering, stored in `config.yaml` (`fonts: {body: ..., code: ..., size: ...}`) and turned into CSS by `ThemeService`.

**Never commit `MacDown/Resources/Fonts/Cartograph*`.** It is a commercial font and the repository is public; `.gitignore` excludes it and `Tools/fonts/import-local-fonts.sh` copies it in from the owner's font folder. JetBrains Mono Nerd Font (OFL) is committed with its license.

## Modernization in progress

`docs/MODERNIZATION_PLAN.md` is the roadmap; follow it phase by phase. Swift pieces already in place: `Config/AppConfig` (typed `~/.config/macdown/config.yaml`, feature toggles with defaults) and `Theme/` (YAML themes; built-ins in `MacDown/Resources/BuiltinThemes`, user themes in `~/.config/macdown/themes`). Set `MACDOWN_CONFIG_DIR` to point the app at another config directory (tests do this).

## Notes

- Deployment target is macOS 13. The preview is a `WKWebView`; the old `WebView` and its private headers are gone.
- Podfile uses a patched spec repo (`MacDownApp/cocoapods-specs`) for some libraries.
- See `CONTRIBUTING.md` for contribution guidelines.
