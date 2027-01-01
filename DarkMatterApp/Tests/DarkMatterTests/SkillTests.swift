import XCTest
@testable import DarkMatter

@MainActor
final class SkillTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private let fm = FileManager.default

    override func setUp() async throws {
        root = fm.temporaryDirectory.appendingPathComponent("skills-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for k in [SkillManager.disabledKey, SkillManager.trustedKey] { UserDefaults.standard.removeObject(forKey: k) }
    }
    override func tearDown() async throws {
        try? fm.removeItem(at: root)
        for k in [SkillManager.disabledKey, SkillManager.trustedKey] { UserDefaults.standard.removeObject(forKey: k) }
    }

    @discardableResult
    private func add(_ name: String, in dir: String, _ text: String? = nil, files: [String: String] = [:]) throws -> URL {
        let url = root.appendingPathComponent(dir).appendingPathComponent(name)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try (text ?? "---\nname: \(name)\ndescription: Hace \(name)\n---\nPasos de \(name) en \(dir)").write(to: url.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        for (path, body) in files {
            let f = url.appendingPathComponent(path)
            try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: f, atomically: true, encoding: .utf8)
        }
        return url
    }
    private func manager() -> SkillManager { SkillManager(local: root.appendingPathComponent("local"), personal: [root.appendingPathComponent("home")]) }

    func testFrontmatter() {
        let p = SkillManager.parse("---\nname: pdf-tools\ndescription: >\n  Lee PDF: tablas\n  y texto.\nmetadata:\n  name: otro\ndisable-model-invocation: true\n---\n# Cuerpo\n---\nfin", folder: "x")
        XCTAssertEqual(p.name, "pdf-tools")
        XCTAssertEqual(p.description, "Lee PDF: tablas y texto.")
        XCTAssertEqual(p.body, "# Cuerpo\n---\nfin")
        XCTAssertTrue(p.onlyByUser)
        XCTAssertEqual(SkillManager.parse("---\r\ndescription: \"a: \\\"b\\\"\"\r\n---\r\nc", folder: "x").description, "a: \"b\"")
        XCTAssertEqual(SkillManager.parse("sin cabecera", folder: "x").name, "x")
    }

    func testProjectSkillsNeedTrustAndWin() throws {
        try add("informe", in: "home")
        try add("informe", in: "ws/.agents/skills")
        let m = manager()
        m.setWorkspace(root.appendingPathComponent("ws"))
        XCTAssertEqual(m.skill(named: "informe")?.origin, .personal)
        XCTAssertEqual(m.untrusted.map(\.name), ["informe"])
        XCTAssertFalse(m.catalog().contains("ws"))
        m.trustProject()
        XCTAssertEqual(m.skill(named: "informe")?.origin, .project)
        XCTAssertTrue(m.untrusted.isEmpty)
    }

    func testCatalogCommandAndDisable() throws {
        try add("buscar", in: "home", "---\nname: buscar\ndescription: Busca\n---\nBusca $ARGUMENTS ya")
        try add("solo-yo", in: "home", "---\nname: solo-yo\ndescription: d\ndisable-model-invocation: true\n---\nx")
        try add("rota", in: "home", "---\nname: rota\n---\nx")
        let m = manager()
        XCTAssertTrue(m.catalog().contains("- buscar: Busca"))
        XCTAssertFalse(m.catalog().contains("solo-yo") || m.catalog().contains("rota"))
        XCTAssertTrue(m.expanding("/buscar perros y gatos").contains("Busca perros y gatos ya"))
        XCTAssertTrue(m.expanding("/solo-yo hazlo").hasSuffix("Request: hazlo"))
        XCTAssertEqual(m.expanding("/Users/ana/x.txt ábrelo"), "/Users/ana/x.txt ábrelo")
        XCTAssertEqual(SkillSuggestions.matches("/bus", in: m.enabled).map(\.name), ["buscar"])
        XCTAssertTrue(SkillSuggestions.matches("/buscar a", in: m.enabled).isEmpty)
        m.setEnabled("buscar", false)
        XCTAssertNil(m.command(in: "/buscar x"))
        XCTAssertFalse(m.catalog().contains("buscar"))
    }

    func testReadsOnlyItsOwnFiles() async throws {
        let dir = try add("datos", in: "home", files: ["references/guia.md": "la guía", "scripts/run.sh": "echo hola"])
        try "secreto".write(to: root.appendingPathComponent("home/fuera.txt"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("enlace.txt"), withDestinationURL: root.appendingPathComponent("home/fuera.txt"))
        let s = try XCTUnwrap(manager().skill(named: "datos"))
        XCTAssertEqual(Array(SkillManager.files(of: s).prefix(2)), ["references/guia.md", "scripts/run.sh"])
        XCTAssertFalse(SkillManager.files(of: s).contains { $0.contains("enlace") || $0.contains("fuera") })
        XCTAssertEqual(try SkillManager.read("references/guia.md", of: s), "la guía")
        XCTAssertThrowsError(try SkillManager.read("../fuera.txt", of: s))
        XCTAssertThrowsError(try SkillManager.read("enlace.txt", of: s))
    }

    func testInstall() throws {
        let good = try add("nueva", in: "src", files: ["scripts/a.py": "print(1)"])
        let m = manager()
        XCTAssertEqual(try m.install(from: good), ["nueva"])
        XCTAssertEqual(m.skill(named: "nueva")?.origin, .darkMatter)
        XCTAssertThrowsError(try m.install(from: good)) { XCTAssertEqual($0 as? SkillManager.InstallError, .exists("nueva")) }
        // A ZIP, like the ones that are shared.
        let other = try add("en-zip", in: "src2")
        let zip = root.appendingPathComponent("en-zip.skill")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", other.path, zip.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(try m.install(from: zip), ["en-zip"])
        let bad = try add("mala", in: "src3")
        try fm.createSymbolicLink(at: bad.appendingPathComponent("x"), withDestinationURL: root)
        XCTAssertThrowsError(try m.install(from: bad)) { XCTAssertEqual($0 as? SkillManager.InstallError, .unsafe) }
        let escape = try add("z", in: "src4", "---\nname: ../../fuera\ndescription: d\n---\nx")
        XCTAssertThrowsError(try m.install(from: escape)) { XCTAssertEqual($0 as? SkillManager.InstallError, .badName("../../fuera")) }
        XCTAssertThrowsError(try m.install(from: root.appendingPathComponent("home"))) 
        XCTAssertNoThrow(try m.create(name: "mia", description: "Dice \"hola\": siempre"))
        XCTAssertEqual(m.skill(named: "mia")?.description, "Dice \"hola\": siempre")
    }
}
