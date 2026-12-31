# DarkMatter Handoff (2026-12-31)

- **Build & Tests:** `swift build -c release` green; `swift test` passed 25/25.
- **UI & Light Mode (`ContentView.swift`):** Adaptive `DMTheme` and AppKit surfaces in `Engine & Models` / `Gemini and hybrid mode`, plus softer borders on starter help cards.
- **Agent & Handoff (`AgentStore.swift`, `Models.swift`):** Dynamic step grace and stall recovery edits included in working tree.
- **Packaging:** Synced binary into `build/DarkMatter.app` and `/Applications/DarkMatter.app` after `xattr -cr` and ad-hoc signing.
- **Remaining hygiene:** Move `Sources/DarkMatter/ContentView.swift.bak` out of the target if still present; clear `defaults delete com.darkmatter.studio dm.handoffThreshold` after GBA benchmark runs.
