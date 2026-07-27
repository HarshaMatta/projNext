import SwiftUI
import UniformTypeIdentifiers
#if canImport(QuickLook)
import QuickLook
#endif
#if canImport(QuickLookUI)
import QuickLookUI
#endif

/// A transferable document wrapper that enables Share Sheet and
/// file export for task lists as Markdown files.
struct TaskExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    var markdownContent: String

    init(markdownContent: String) {
        self.markdownContent = markdownContent
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let string = String(data: data, encoding: .utf8)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.markdownContent = string
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard let data = markdownContent.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return FileWrapper(regularFileWithContents: data)
    }
}

/// Builds a markdown string from an array of task items suitable for export.
struct TaskExportBuilder {
    static func markdown(from tasks: [TaskItem], projectTitle: String) -> String {
        var lines: [String] = []
        lines.append("# \(projectTitle) — Task Export")
        lines.append("")
        lines.append("Exported on \(Self.exportDateFormatter.string(from: Date()))")
        lines.append("")

        for task in tasks {
            let checkbox = task.isCompletedCheckbox ? "- [x]" : "- [ ]"
            var line = "\(checkbox) \(task.displayDescription)"
            if let date = task.scheduledDate {
                line += " [date: \(date)]"
            }
            if let priority = task.priority {
                line += " [priority: \(priority.rawValue)]"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static let exportDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        return f
    }()

    static func temporaryMarkdownFile(from tasks: [TaskItem], projectTitle: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Next-Task-Preview-\(UUID().uuidString)")
            .appendingPathExtension("md")
        try markdown(from: tasks, projectTitle: projectTitle).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

#if os(macOS)
struct MacQuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let preview = QLPreviewView(frame: .zero, style: .normal)!
        preview.previewItem = url as NSURL
        return preview
    }

    func updateNSView(_ preview: QLPreviewView, context: Context) {
        preview.previewItem = url as NSURL
    }
}
#endif

/// View modifier that presents a Quick Look preview for a vault file.
struct QuickLookPreviewModifier: ViewModifier {
    @Binding var previewURL: URL?

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .quickLookPreview($previewURL)
            #endif
    }
}
