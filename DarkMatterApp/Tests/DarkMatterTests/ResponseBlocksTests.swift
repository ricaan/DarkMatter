import SwiftUI
import XCTest
@testable import DarkMatter

final class ResponseBlocksTests: XCTestCase {
    func testStatusOnlyMatchesWholeCells() {
        XCTAssertEqual(StatusTone.of("**Aprobado**"), .success)
        XCTAssertEqual(StatusTone.of("✅ Aprobado"), .success)
        XCTAssertEqual(StatusTone.of("En evaluación"), .warning)
        XCTAssertEqual(StatusTone.of("No aprobado"), .danger)
        XCTAssertNil(StatusTone.of("Aprobado por el equipo legal"))
        XCTAssertNil(StatusTone.of(""))
        XCTAssertFalse(StatusTone.hasStatus(headers: ["Estado", "Total"], rows: [["Pendiente", "3"]]))
    }

    func testOptionsParseSelectAndReply() {
        var block = OptionsBlock.parse("# ¿Cómo seguimos?\nSiguiente paso:\n(x) Tests\n( ) CPU\nTambién:\n- [x] Correr todo\n[ ] Commit")
        XCTAssertEqual(block.title, "¿Cómo seguimos?")
        XCTAssertEqual(block.groups.map(\.multiple), [false, true])
        XCTAssertEqual(block.reply, "Siguiente paso: Tests\nTambién: Correr todo")
        block.toggle(group: 0, item: 1)
        block.toggle(group: 1, item: 1)
        XCTAssertEqual(block.reply, "Siguiente paso: CPU\nTambién: Correr todo; Commit")
    }

    func testOptionsWithoutMarksAndWithoutChoice() {
        let block = OptionsBlock.parse("- Uno\n- Dos")
        XCTAssertEqual(block.groups.first?.items.count, 2)
        XCTAssertEqual(block.reply, "")
    }

    func testFenceKeepsNestedCodeInsidePrompt() {
        let lines = "```prompt\nCorre:\n```bash\nswift test\n```\nFin\n```\ndespués".components(separatedBy: "\n")
        let fence = ResponseFormat.readFence(lines, at: 0)
        XCTAssertTrue(fence.closed)
        XCTAssertEqual(fence.body, "Corre:\n```bash\nswift test\n```\nFin")
        XCTAssertEqual(lines[fence.nextLine], "después")
        XCTAssertFalse(ResponseFormat.readFence(["```options", "( ) A"], at: 0).closed)
    }

    /// Writes PNGs of the real views when DM_RENDER_DIR is set.
    @MainActor
    private func firstBoot(step: Int) -> some View {
        let store = AgentStore()
        return FirstBootOnboardingView(store: store, engine: store.engine, downloads: store.downloads, step: step, shown: true, onFinish: {})
            .frame(width: 800, height: 610)
    }

    @MainActor func testRenderViews() throws {
        guard let dir = ProcessInfo.processInfo.environment["DM_RENDER_DIR"] else { throw XCTSkip("DM_RENDER_DIR not set") }
        let text = """
        ## Resultados

        | Área | Estado |
        |---|---|
        | Inicialización del proyecto | Aprobado |
        | Debugging autónomo | En evaluación |
        | CPU ARM7TDMI | Pendiente |
        | Tests sin fallos | No aprobado |

        ```prompt
        # SwiftGBA: continuar el debugging
        No reinicies el trabajo. Empieza por correr los tests:
        ```bash
        swift test
        ```
        ```

        ```options
        # ¿Cómo seguimos?
        Siguiente paso:
        (x) Corregir los tests que fallan
        ( ) Implementar la CPU ARM7TDMI
        También:
        [x] Correr todos los tests al final
        [ ] Hacer un commit por cambio
        ```
        """
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let views: [(String, AnyView)] = [
                ("answer", AnyView(MarkdownBlockView(text: text).environment(\.sendFollowUp, { _ in }))),
                ("settings", AnyView(CloudSettingsCard(consent: CloudConsent()))),
                ("firstboot", AnyView(firstBoot(step: 0))),
                ("firstboot-models", AnyView(firstBoot(step: 1)))
            ]
            for (kind, view) in views {
                let host = NSHostingView(rootView: view.padding(24).frame(width: 800).background(DMTheme.canvas))
                host.appearance = NSAppearance(named: appearance)
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = host.appearance
                window.contentView = host
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name).png"))
            }
        }
    }

    func testTableColumnsShareTheRoom() {
        XCTAssertEqual(TableLayout.widths(natural: [100, 50, 80], available: 400, growing: 2), [100, 50, 250])
        XCTAssertEqual(TableLayout.widths(natural: [100, 50, 900], available: 400, growing: 2), [100, 50, 250], "Only the long one gives up room")
        XCTAssertEqual(TableLayout.widths(natural: [900, 50, 900], available: 450, growing: 2), [200, 50, 200])
        XCTAssertEqual(TableLayout.widths(natural: [], available: 400, growing: -1), [])
    }
}
