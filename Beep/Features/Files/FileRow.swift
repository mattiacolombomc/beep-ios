import SwiftUI

/// A remote/local file. Tap opens it (downloading first if needed).
struct FileRow: View {
    let file: FileItem
    var isNew = false
    var title: String? = nil
    var showsLocation = false
    @Environment(FileOpener.self) private var opener
    /// Present only on screens that support multi-select.
    @Environment(FileSelection.self) private var selection: FileSelection?

    private var selecting: Bool { selection?.isActive ?? false }
    private var isSelected: Bool { selection?.isSelected(file) ?? false }

    private var subtitle: String {
        var parts: [String] = []
        if file.isRemoved { parts.append(String(localized: "No longer on WeBeep")) }
        if file.filesize > 0 { parts.append(ByteCountFormatter.string(fromByteCount: Int64(file.filesize), countStyle: .file)) }
        parts.append(file.timemodified.formatted(date: .abbreviated, time: .omitted))
        return parts.joined(separator: " · ")
    }

    private var location: String? {
        guard showsLocation else { return nil }
        var parts: [String] = []
        if let s = file.module?.section?.name, !s.isEmpty { parts.append(s) }
        if let m = file.module?.name, file.module?.kind == .folder { parts.append(m) }
        let sub = file.filepath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !sub.isEmpty { parts.append(sub) }
        return parts.isEmpty ? nil : parts.joined(separator: " › ")
    }

    var body: some View {
        Button {
            if let selection, selection.isActive {
                withAnimation(.snappy) { selection.toggle(file) }
            } else {
                opener.open(file)
            }
        } label: {
            HStack(spacing: Theme.Spacing.m - 4) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityLabel(isSelected ? "Selected" : "Not selected")
                }
                FileTypeIcon(extension: file.fileExtension)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title ?? file.filename)
                        .font(.body)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if let location {
                        Text(location).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Theme.Spacing.s)
                FileStateBadge(file: file, isNew: isNew)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : nil)
        .modifier(RowActions(file: file, enabled: !selecting))
    }
}

/// Drag, context menu and swipe actions of a file row; switched off while selecting.
private struct RowActions: ViewModifier {
    let file: FileItem
    let enabled: Bool
    @Environment(FileOpener.self) private var opener

    func body(content: Content) -> some View {
        if enabled {
            content
                // Drag the real file into another app or window (iPad split view, Stage Manager).
                .onDrag { opener.itemProvider(for: file) }
                .contextMenu { FileContextMenu(file: file) }
                .swipeActions(edge: .trailing) {
                    if file.isDownloaded {
                        Button(role: .destructive) { opener.removeLocal(file) } label: { Label("Remove download", systemImage: "trash") }
                    } else {
                        Button { opener.download(file) } label: { Label("Download", systemImage: "arrow.down.circle") }.tint(.accentColor)
                    }
                }
        } else {
            #if os(iOS)
            // Selecting: dragging a row carries the whole selection (iPadOS 27+).
            content.modifier(SelectionDragItem(key: file.key))
            #else
            content
            #endif
        }
    }
}

struct FileStateBadge: View {
    let file: FileItem
    let isNew: Bool
    @Environment(FileOpener.self) private var opener
    @State private var showsError = false

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            if isNew {
                Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                    .accessibilityLabel("New")
            }
            Group {
                switch file.state {
                case .downloading, .queued:
                    let p = opener.progress(for: file)
                    ProgressView(value: p)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                case .downloaded:
                    Image(systemName: file.hasUpdate ? "arrow.triangle.2.circlepath.circle" : "checkmark.circle.fill")
                        .foregroundStyle(file.hasUpdate ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                case .failed:
                    // The row itself retries; the badge says what went wrong.
                    Button { showsError = true } label: {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Download failed")
                    .popover(isPresented: $showsError, arrowEdge: .trailing) {
                        DownloadErrorPopover(file: file) { showsError = false }
                            .presentationCompactAdaptation(.popover)
                    }
                case .notDownloaded:
                    Image(systemName: "icloud.and.arrow.down").foregroundStyle(.tertiary)
                }
            }
            .font(.body)
            .frame(width: 24, height: 24)
        }
    }
}

/// Why a download failed, in the system's words plus a plain-language hint for the cases we
/// know, and a button to try again.
private struct DownloadErrorPopover: View {
    let file: FileItem
    let dismiss: () -> Void
    @Environment(FileOpener.self) private var opener

    /// A hint for the errors whose system message says nothing useful to a student.
    private var hint: LocalizedStringKey? {
        let message = (file.lastError ?? "").lowercased()
        if message.contains("background") || message.contains("in background") {
            return "The system dropped the background download service, which happens when two copies of Beep run at once. Trying again opens a new connection."
        }
        if message.hasPrefix("http 4") {
            return "WeBeep refused the file: the access key may have expired. Sign out and in again if it keeps happening."
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Label("Download failed", systemImage: "exclamationmark.triangle")
                .font(.headline)
                .foregroundStyle(.red)
            Text(file.lastError ?? String(localized: "Unknown error"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let hint {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Try again") {
                dismiss()
                opener.download(file)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.m)
        .frame(minWidth: 260, maxWidth: 320, alignment: .leading)
    }
}

struct FileTypeIcon: View {
    let `extension`: String

    private var descriptor: (symbol: String, color: Color) {
        switch `extension` {
        case "pdf": ("doc.richtext.fill", .red)
        case "ppt", "pptx", "key", "odp": ("rectangle.on.rectangle.angled", .orange)
        case "doc", "docx", "odt", "rtf", "txt", "md": ("doc.text.fill", .blue)
        case "xls", "xlsx", "csv", "ods": ("tablecells.fill", .green)
        case "zip", "rar", "7z", "tar", "gz", "tgz": ("doc.zipper", .secondary)
        case "mp4", "mov", "m4v", "mkv", "avi", "webm": ("film.fill", .purple)
        case "mp3", "m4a", "wav": ("waveform", .purple)
        case "png", "jpg", "jpeg", "gif", "heic", "svg": ("photo.fill", .teal)
        case "py", "java", "c", "cpp", "h", "swift", "js", "ts", "ipynb", "m", "r", "sql", "tex": ("chevron.left.forwardslash.chevron.right", .indigo)
        case "html", "htm": ("globe", .blue)
        default: ("doc.fill", .secondary)
        }
    }

    var body: some View {
        Image(systemName: descriptor.symbol)
            .font(.title3)
            .foregroundStyle(descriptor.color)
            .accessibilityHidden(true)
    }
}

struct FileContextMenu: View {
    let file: FileItem
    @Environment(FileOpener.self) private var opener
    @Environment(\.openURL) private var openURL
    @Environment(FileSelection.self) private var selection: FileSelection?

    var body: some View {
        Group { items }.menuIcons()
    }

    @ViewBuilder private var items: some View {
        if let selection {
            // Long press → Select starts multi-select with this file, as in Files and Mail.
            Button { withAnimation(.snappy) { selection.select([file]) } } label: { Label("Select", systemImage: "checkmark.circle") }
            Divider()
        }
        Button { opener.open(file) } label: { Label("Open", systemImage: "eye") }
        Button { opener.share(file) } label: { Label("Open in…", systemImage: "square.and.arrow.up") }
        if file.isDownloaded {
            #if os(macOS)
            Button { opener.showInFiles(file) } label: { Label("Show in Finder", systemImage: "folder") }
            Button { opener.copyPath(of: file) } label: { Label("Copy Path", systemImage: "document.on.document") }
            #else
            Button { opener.showInFiles(file) } label: { Label("Show in Files", systemImage: "folder") }
            #endif
            Divider()
            Button(role: .destructive) { opener.removeLocal(file) } label: { Label("Remove download", systemImage: "trash") }
        } else {
            Button { opener.download(file) } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
        Divider()
        if let url = file.module?.url.flatMap(URL.init(string:)) {
            Button { openURL(url) } label: { Label("Open on WeBeep", systemImage: "safari") }
        }
    }
}
