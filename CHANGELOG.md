# Changelog

## 2026-12-31
### Fixed
- Adapted `Engine & Models` and `Gemini and hybrid mode` surfaces in `ContentView.swift` for Light Mode using `DMTheme` and AppKit system colors (`textBackgroundColor`, `controlBackgroundColor`).
- Softened borders and subtitles on the welcome help cards (`Explore files`, `Search the web`, `Create a file`, `Plan a project`).
- Synced the release binary into `build/DarkMatter.app` and `/Applications/DarkMatter.app`, cleared extended attributes (`xattr -cr`), and re-signed ad-hoc.

### Changed
- Included dynamic step grace and stall recovery updates in `AgentStore.swift` and `Models.swift`.
- Moved backup files (`*.bak`) out of `DarkMatterApp` and `Sources/DarkMatter`.

### Verified
- `swift build -c release` passing cleanly without `ContentView.swift.bak` warnings.
- `swift test` passing 25/25 tests.
