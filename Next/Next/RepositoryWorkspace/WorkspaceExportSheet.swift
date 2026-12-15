import SwiftUI
import UniformTypeIdentifiers
import NextDomain

struct WorkspaceExportSheet: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var document: ExportDocument?
    @State private var documentType: UTType = .json
    @State private var exporting = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export workspace").font(.title2.bold())
            Text("Save the projects, tickets and sessions currently available on this device, including offline drafts. The files may contain private notes.")
                .foregroundStyle(.secondary)
            if !ready { Text("Sync once before exporting so projects and sessions are included.").foregroundStyle(.orange) }
            if let result { Text(result).accessibilityIdentifier("workspace-export-result") }
            HStack {
                Button("JSON") { prepare(.json) }.disabled(!ready)
                Button("CSV") { prepare(.csv) }.disabled(!ready)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24)
        #if os(macOS)
        .frame(width: 440)
        #endif
        .fileExporter(isPresented: $exporting, document: document, contentType: documentType, defaultFilename: "Next workspace") { answer in
            document = nil
            switch answer {
            case .success: result = "Export saved."
            case .failure: result = "The export could not be saved. Try another location."
            }
        }
        .onChange(of: exporting) { _, shown in if !shown { document = nil } }
    }

    private var ready: Bool {
        guard !model.isRetired, let snapshot = model.snapshot else { return false }
        return !model.accountWorkspace || snapshot.syncCoverage == [.task, .project, .workSession]
    }

    private func prepare(_ format: WorkspaceExport.Format) {
        guard ready, let snapshot = model.snapshot else { return }
        do {
            document = try ExportDocument(data: WorkspaceExport(snapshot: snapshot, at: .now()).encoded(as: format))
            documentType = format == .json ? .json : .commaSeparatedText
            result = nil
            exporting = true
        } catch { result = "Could not prepare the export." }
    }
}

private struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
