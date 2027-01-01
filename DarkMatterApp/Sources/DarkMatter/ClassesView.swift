import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - New Class Sheet

struct NewClassSheetView: View {
    @ObservedObject var store: AgentStore
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var code: String = ""
    @State private var colorHex: UInt32 = 0xFF8A3D

    private let palette: [UInt32] = [0xFF8A3D, 0x38BDF8, 0x34D399, 0xA78BFA, 0xF472B6, 0xFBBF24]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L10n.newClass)
                    .font(DMFont.bold(17))
                    .foregroundStyle(DMTheme.textPrimary)
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DMTheme.textMuted)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.classNameLabel)
                    .font(DMFont.medium(12))
                    .foregroundStyle(DMTheme.textSecondary)
                TextField(L10n.t("e.g. Biology 101, Macroeconomics", "ej. Biología 101, Macroeconomía"), text: $name)
                    .textFieldStyle(.plain)
                    .font(DMFont.regular(13.5))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.borderStrong))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.classCodeLabel)
                    .font(DMFont.medium(12))
                    .foregroundStyle(DMTheme.textSecondary)
                TextField("BIO-101", text: $code)
                    .textFieldStyle(.plain)
                    .font(DMFont.mono(13))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.border))
            }

            HStack(spacing: 10) {
                ForEach(palette, id: \.self) { hex in
                    Button(action: { colorHex = hex }) {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .strokeBorder(colorHex == hex ? DMTheme.textPrimary : Color.clear, lineWidth: 2)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            HStack {
                Spacer()
                Button(L10n.cancel) { dismiss() }
                    .buttonStyle(.bordered)
                Button(L10n.createClass) {
                    if store.createClass(name: name, code: code, colorHex: colorHex) != nil {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(DMTheme.actionBlue)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 400)
        .background(DMTheme.canvas)
    }
}

// MARK: - Dedicated Class Folder View

struct ClassWorkspaceView: View {
    @ObservedObject var store: AgentStore
    @State private var isDropTargeted = false
    @State private var previewMaterial: ClassMaterial? = nil
    @State private var showNewFolderField = false
    @State private var newFolderName = ""

    private var currentClass: ClassFolder? {
        store.selectedClass
    }

    private var currentSubfolder: String {
        store.selectedClassSubfolder
    }

    private var breadcrumbs: [(label: String, path: String)] {
        guard let cls = currentClass else { return [] }
        var crumbs: [(String, String)] = [(cls.name, "")]
        if !currentSubfolder.isEmpty {
            let parts = currentSubfolder.split(separator: "/").map(String.init)
            var acc = ""
            for p in parts {
                acc = acc.isEmpty ? p : "\(acc)/\(p)"
                crumbs.append((p, acc))
            }
        }
        return crumbs
    }

    private func directSubfolders(of cls: ClassFolder) -> [String] {
        let cur = currentSubfolder
        let prefix = cur.isEmpty ? "" : cur + "/"
        var out: [String] = []
        for sf in cls.subfolders {
            if cur.isEmpty {
                if !sf.contains("/") { out.append(sf) }
            } else if sf.hasPrefix(prefix) {
                let rest = String(sf.dropFirst(prefix.count))
                if !rest.contains("/") && !rest.isEmpty { out.append(sf) }
            }
        }
        return out.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func directMaterials(of cls: ClassFolder) -> [ClassMaterial] {
        cls.materials.filter { $0.subfolder == currentSubfolder }
    }

    private func itemCount(inside subfolder: String, in cls: ClassFolder) -> Int {
        let prefix = subfolder + "/"
        let matCount = cls.materials.filter { $0.subfolder == subfolder || $0.subfolder.hasPrefix(prefix) }.count
        let dirCount = cls.subfolders.filter { $0.hasPrefix(prefix) }.count
        return matCount + dirCount
    }

    var body: some View {
        if let cls = currentClass {
            let childFolders = directSubfolders(of: cls)
            let childFiles = directMaterials(of: cls)

            VStack(spacing: 0) {
                // Header
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(DMTheme.classColor(cls.colorHex).opacity(0.16))
                            .frame(width: 40, height: 40)
                        Image(systemName: currentSubfolder.isEmpty ? "book.closed.fill" : "folder.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(DMTheme.classColor(cls.colorHex))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                                if idx > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(DMTheme.textMuted)
                                }
                                Button(action: { store.selectedClassSubfolder = crumb.path }) {
                                    Text(crumb.label)
                                        .font(idx == breadcrumbs.count - 1 ? DMFont.bold(19) : DMFont.medium(15))
                                        .foregroundStyle(idx == breadcrumbs.count - 1 ? DMTheme.textPrimary : DMTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                            }
                            if !cls.code.isEmpty && currentSubfolder.isEmpty {
                                Text(cls.code)
                                    .font(DMFont.mono(10.5, weight: .semibold))
                                    .foregroundStyle(DMTheme.classColor(cls.colorHex))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(DMTheme.classColor(cls.colorHex).opacity(0.12), in: Capsule())
                            }
                        }
                        Text("\(childFolders.count) \(L10n.subfoldersTitle.lowercased()) · \(L10n.items(cls.materials.count)) · \(L10n.indexedReady)")
                            .font(DMFont.regular(11.5))
                            .foregroundStyle(DMTheme.textMuted)
                    }

                    Spacer(minLength: 10)

                    Button(action: {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showNewFolderField.toggle()
                        }
                    }) {
                        Label(L10n.newFolder, systemImage: "folder.badge.plus")
                            .font(DMFont.medium(12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: { store.revealClassFolder(cls, subfolder: currentSubfolder) }) {
                        Label(L10n.openInFinder, systemImage: "folder")
                            .font(DMFont.medium(12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: { store.pickFilesForClass(cls.id, subfolder: currentSubfolder) }) {
                        Label(L10n.addClassFiles, systemImage: "doc.badge.plus")
                            .font(DMFont.medium(12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: { store.startChatWithClass(cls, subfolder: currentSubfolder) }) {
                        Label(L10n.chatWithClass, systemImage: "sparkles")
                            .font(DMFont.demi(12))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.actionBlue)
                    .controlSize(.small)
                }
                .padding(.horizontal, 32)
                .padding(.top, 26)
                .padding(.bottom, 16)

                if showNewFolderField {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(DMTheme.classColor(cls.colorHex))
                        TextField(L10n.folderNameLabel, text: $newFolderName)
                            .textFieldStyle(.plain)
                            .font(DMFont.regular(13))
                            .onSubmit { submitNewFolder(in: cls.id) }
                        Button(L10n.createFolder) {
                            submitNewFolder(in: cls.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DMTheme.actionBlue)
                        .controlSize(.small)
                        .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button(L10n.cancel) {
                            newFolderName = ""
                            showNewFolderField = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DMTheme.classColor(cls.colorHex).opacity(0.45)))
                    .padding(.horizontal, 32)
                    .padding(.bottom, 12)
                }

                Rectangle().fill(DMTheme.divider).frame(height: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        StudySection(store: store, study: store.study, cls: cls)

                        // Subfolders section
                        if !childFolders.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.subfoldersTitle)
                                    .font(DMFont.demi(13))
                                    .foregroundStyle(DMTheme.textPrimary)

                                LazyVGrid(columns: [
                                    GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 12)
                                ], spacing: 12) {
                                    ForEach(childFolders, id: \.self) { sf in
                                        let label = URL(fileURLWithPath: sf).lastPathComponent
                                        let count = itemCount(inside: sf, in: cls)
                                        Button(action: { store.selectedClassSubfolder = sf }) {
                                            HStack(spacing: 10) {
                                                Image(systemName: "folder.fill")
                                                    .font(.system(size: 16))
                                                    .foregroundStyle(DMTheme.classColor(cls.colorHex))
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(label)
                                                        .font(DMFont.demi(13))
                                                        .foregroundStyle(DMTheme.textPrimary)
                                                        .lineLimit(1)
                                                    Text(L10n.items(count))
                                                        .font(DMFont.mono(10))
                                                        .foregroundStyle(DMTheme.textMuted)
                                                }
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(DMTheme.textMuted)
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 12)
                                            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DMTheme.border))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button(L10n.revealInFinder) { store.revealClassFolder(cls, subfolder: sf) }
                                            Button(L10n.deleteFolder, role: .destructive) { store.deleteSubfolder(sf, in: cls.id) }
                                        }
                                    }
                                }
                            }
                        }

                        // Drag-and-drop upload strip (targets current subfolder!)
                        Button { store.pickFilesForClass(cls.id, subfolder: currentSubfolder) } label: { VStack(spacing: 8) {
                            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "square.and.arrow.down")
                                .font(.system(size: 22))
                                .foregroundStyle(isDropTargeted ? DMTheme.classColor(cls.colorHex) : DMTheme.textMuted)
                            Text(L10n.dropClassFiles)
                                .font(DMFont.medium(12.5))
                                .foregroundStyle(isDropTargeted ? DMTheme.textPrimary : DMTheme.textSecondary)
                            Text("PDF · PPTX · PPT · DOCX · DOC · RTF · MD · TXT · CSV")
                                .font(DMFont.mono(10))
                                .foregroundStyle(DMTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, (childFiles.isEmpty && childFolders.isEmpty) ? 44 : 18)
                        .background(
                            isDropTargeted ? DMTheme.classColor(cls.colorHex).opacity(0.08) : DMTheme.surface,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    isDropTargeted ? DMTheme.classColor(cls.colorHex) : DMTheme.borderStrong,
                                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [6, 4])
                                )
                        )
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                            handleDrop(providers, classId: cls.id, subfolder: currentSubfolder)
                        }

                        // Uploaded materials in current folder
                        if !childFiles.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.classMaterialsTitle)
                                    .font(DMFont.demi(13))
                                    .foregroundStyle(DMTheme.textPrimary)

                                VStack(spacing: 0) {
                                    ForEach(childFiles) { mat in
                                        ClassMaterialRow(
                                            mat: mat,
                                            onOpen: { NSWorkspace.shared.open(URL(fileURLWithPath: mat.storedPath)) },
                                            onPreviewText: { previewMaterial = mat },
                                            onReveal: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: mat.storedPath)]) },
                                            onDelete: { store.removeMaterial(mat, from: cls.id) }
                                        )
                                        Rectangle().fill(DMTheme.divider).frame(height: 1)
                                    }
                                }
                                .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
                            }
                        }

                        HStack {
                            Text(currentSubfolder.isEmpty ? cls.folderPath : "\(cls.folderPath)/materials/\(currentSubfolder)")
                                .font(DMFont.mono(10))
                                .foregroundStyle(DMTheme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if currentSubfolder.isEmpty {
                                Button(L10n.deleteClass, role: .destructive) {
                                    store.requestDeleteClass(cls)
                                }
                                .font(DMFont.regular(11.5))
                                .buttonStyle(.plain)
                                .foregroundStyle(DMTheme.danger)
                            } else {
                                Button(L10n.deleteFolder, role: .destructive) {
                                    store.deleteSubfolder(currentSubfolder, in: cls.id)
                                }
                                .font(DMFont.regular(11.5))
                                .buttonStyle(.plain)
                                .foregroundStyle(DMTheme.danger)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 20)
                }
            }
            .background(DMTheme.canvas)
            .sheet(item: $previewMaterial) { mat in
                ExtractedTextSheet(material: mat)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 32))
                    .foregroundStyle(DMTheme.textMuted.opacity(0.6))
                Text(L10n.noClassesYet)
                    .font(DMFont.medium(14))
                    .foregroundStyle(DMTheme.textSecondary)
                Button(L10n.newClass) { store.showNewClassSheet = true }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.actionBlue)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DMTheme.canvas)
        }
    }

    private func submitNewFolder(in classId: String) {
        if let created = store.createSubfolder(name: newFolderName, parent: currentSubfolder, in: classId) {
            newFolderName = ""
            showNewFolderField = false
            store.selectedClassSubfolder = created
        }
    }

    private func handleDrop(_ providers: [NSItemProvider], classId: String, subfolder: String) -> Bool {
        var matched = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                matched = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var fileURL: URL?
                    if let data = item as? Data {
                        fileURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        fileURL = url
                    }
                    if let u = fileURL {
                        Task { @MainActor in
                            store.addFilesToClass([u], classId: classId, subfolder: subfolder)
                        }
                    }
                }
            }
        }
        return matched
    }
}

private struct ClassMaterialRow: View {
    let mat: ClassMaterial
    let onOpen: () -> Void
    let onPreviewText: () -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    private var badgeInfo: (String, Color) {
        switch mat.kind {
        case "pdf": return ("PDF", DMTheme.danger)
        case "pptx": return ("PPT", DMTheme.accentOrange)
        case "docx": return ("DOC", DMTheme.accentBlue)
        default: return ("TXT", DMTheme.textSecondary)
        }
    }

    private var unitLabel: String {
        switch mat.kind {
        case "pdf": return L10n.t("\(mat.unitCount) pages", "\(mat.unitCount) págs.")
        case "pptx": return L10n.t("\(mat.unitCount) slides", "\(mat.unitCount) diapositivas")
        default: return L10n.t("\(mat.unitCount) lines", "\(mat.unitCount) líneas")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(badgeInfo.0)
                .font(DMFont.mono(10, weight: .bold))
                .foregroundStyle(badgeInfo.1)
                .frame(width: 40, height: 28)
                .background(badgeInfo.1.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(mat.filename)
                    .font(DMFont.medium(13))
                    .foregroundStyle(DMTheme.textPrimary)
                    .lineLimit(1)
                Text("\(unitLabel) · \(EngineManager.humanBytes(mat.sizeBytes)) · \(mat.charCount.formatted()) \(L10n.t("chars", "caracteres"))")
                    .font(DMFont.mono(10.5))
                    .foregroundStyle(DMTheme.textMuted)
            }

            Spacer(minLength: 10)

            HStack(spacing: 6) {
                Button(L10n.previewText, action: onPreviewText)
                    .font(DMFont.medium(11))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(L10n.open, action: onOpen)
                    .font(DMFont.medium(11))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(action: onReveal) {
                    Image(systemName: "folder").font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L10n.revealInFinder)
                .accessibilityLabel(L10n.revealInFinder)
                Button(action: onDelete) {
                    Image(systemName: "trash").font(.system(size: 11))
                        .foregroundStyle(DMTheme.danger)
                }
                .buttonStyle(.plain)
                .frame(width: 24, height: 24)
                .help(L10n.t("Move to Trash", "Mover a la Papelera"))
                .accessibilityLabel(L10n.t("Move \(mat.filename) to the Trash", "Mover \(mat.filename) a la Papelera"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hovering ? DMTheme.overlayTint : Color.clear)
        .onHover { hovering = $0 }
    }
}

private struct ExtractedTextSheet: View {
    let material: ClassMaterial
    @Environment(\.dismiss) private var dismiss

    private var text: String {
        (try? String(contentsOfFile: material.indexPath, encoding: .utf8)) ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(material.filename)
                        .font(DMFont.bold(14))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text("\(material.charCount.formatted()) \(L10n.t("chars", "caracteres")) · \(L10n.indexedReady)")
                        .font(DMFont.regular(11))
                        .foregroundStyle(DMTheme.textMuted)
                }
                Spacer()
                Button(L10n.done) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(DMTheme.actionBlue)
                    .controlSize(.small)
            }
            .padding(16)
            .background(DMTheme.sidebar)
            Rectangle().fill(DMTheme.divider).frame(height: 1)
            ScrollView {
                Text(text.isEmpty ? "(Empty)" : String(text.prefix(40_000)))
                    .font(DMFont.mono(11.5))
                    .foregroundStyle(DMTheme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(18)
            }
            .background(DMTheme.canvas)
        }
        .frame(width: 620, height: 500)
    }
}
