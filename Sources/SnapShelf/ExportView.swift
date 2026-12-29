import SnapShelfCore
import SwiftUI

struct ExportView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("exportDestination") private var destination = ""
    @AppStorage("exportCaptions") private var captions = true
    @AppStorage("exportAlbums") private var albums = true
    @State private var progress: Progress?
    @State private var report: Exporter.Report?
    @State private var task: Task<Void, Never>?

    var body: some View {
        let kept = model.catalog.items.filter { $0.status != .trashed }.count
        let trashed = model.catalog.items.count - kept
        Form {
            Section("Clean copy") {
                Text("\(kept) items will be written. \(trashed) in Trash are left out. Your export is not changed.")
                LabeledContent("Destination") {
                    HStack {
                        Text(destination.isEmpty ? "Not chosen" : destination).lineLimit(1).truncationMode(.middle)
                        Button("Choose…") { choose() }
                    }
                }
                Toggle("Captions and stickers: captioned file, plus the original under _originals", isOn: $captions)
                Toggle("Also list albums under Albums/", isOn: $albums)
                Text("Events go to Year/Event name, everything else to Year/Month. Exporting again only writes what changed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if let progress {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    HStack {
                        Text("\(progress.done) of \(progress.total)").monospacedDigit()
                        Spacer()
                        Button("Stop") { task?.cancel() }
                    }
                } else {
                    Button("Export") { start() }
                        .buttonStyle(.borderedProminent)
                        .disabled(destination.isEmpty || kept == 0)
                }
                if let report {
                    Text("Wrote \(report.written), unchanged \(report.skipped), removed \(report.removed), failed \(report.failures.count).")
                    ForEach(report.failures.prefix(20), id: \.self) { Text($0).font(.caption).foregroundStyle(.red) }
                    Button("Show in Finder") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: destination))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Export")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { destination = url.path }
    }

    private func start() {
        var options = Exporter.Options(destination: URL(fileURLWithPath: destination))
        options.captions = captions
        options.albumFolders = albums
        let catalog = model.catalog
        let cities = model.cities
        report = nil
        progress = Progress(title: "Exporting", done: 0, total: 0)
        task = Task {
            let work = Task.detached(priority: .userInitiated) {
                try await Exporter(cities: cities).export(catalog, options: options) { done, total in
                    Task { @MainActor in
                        if progress != nil { progress = Progress(title: "Exporting", done: done, total: total) }
                    }
                }
            }
            do {
                report = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            } catch {
                model.errorMessage = "Export failed: \(error.localizedDescription)"
            }
            progress = nil
        }
    }
}
