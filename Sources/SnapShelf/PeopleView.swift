@preconcurrency import AppKit
import SnapShelfCore
import SwiftUI

struct PeopleView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showAll = false

    var body: some View {
        let counts = Dictionary(grouping: model.faces.faces.filter { $0.personID != nil }, by: { $0.personID! })
        let people = model.faces.people
            .filter { !$0.hidden && (showAll || !$0.name.isEmpty || (counts[$0.id]?.count ?? 0) >= 3) }
            .sorted { (counts[$0.id]?.count ?? 0) > (counts[$1.id]?.count ?? 0) }
        let unscanned = model.catalog.items.filter { !$0.facesScanned && $0.status != .trashed }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let progress = model.faceProgress {
                    HStack {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Text("\(progress.done) of \(progress.total)").monospacedDigit()
                        Button("Stop") { model.stopFaces() }
                    }
                } else if unscanned > 0 {
                    HStack {
                        Button("Find faces in \(unscanned) items") { model.scanFaces() }
                            .buttonStyle(.borderedProminent)
                        Text("Runs on this Mac and can take a while.").foregroundStyle(.secondary)
                    }
                }
                Toggle("Show people seen only once or twice", isOn: $showAll)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 150))], spacing: 16) {
                    ForEach(people) { person in
                        let faces = counts[person.id] ?? []
                        VStack {
                            if let best = faces.max(by: { $0.quality < $1.quality }) {
                                FaceThumbnail(face: best).frame(width: 110, height: 110)
                            }
                            Text(person.name.isEmpty ? "Unnamed" : person.name).lineLimit(1)
                            Text("\(Set(faces.map(\.itemID)).count) items").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { model.sidebar = .person(person.id) }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("People")
    }
}

struct FaceThumbnail: View {
    @EnvironmentObject private var model: AppModel
    let face: FaceRecord
    @State private var image: NSImage?

    var body: some View {
        Circle().fill(.quaternary)
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
            .clipShape(Circle())
            .task(id: face.id) {
                guard let item = model.item(face.itemID) else { return }
                let face = face
                image = await Task.detached { () -> NSImage? in
                    let frame = item.kind == .photo
                        ? Imaging.image(at: item.url, maxPixel: 1200)
                        : Imaging.frame(Imaging.generator(for: item.url, maxPixel: 1200), at: face.time)
                    guard let frame else { return nil }
                    let w = CGFloat(frame.width), h = CGFloat(frame.height), r = face.rect
                    let side = max(r.width * w, r.height * h) * 1.4
                    let crop = CGRect(x: r.midX * w - side / 2, y: (1 - r.midY) * h - side / 2, width: side, height: side)
                    guard let cut = frame.cropping(to: crop) else { return nil }
                    return NSImage(cgImage: cut, size: NSSize(width: cut.width, height: cut.height))
                }.value
            }
    }
}

struct PersonHeader: View {
    @EnvironmentObject private var model: AppModel
    let personID: UUID
    @State private var name = ""

    var body: some View {
        HStack {
            Button { model.sidebar = .people } label: { Label("People", systemImage: "chevron.left") }
            TextField("Name this person", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                .onSubmit { model.rename(person: personID, to: name) }
            Button("Save name") { model.rename(person: personID, to: name) }
            Menu("Same person as…") {
                ForEach(model.faces.people.filter { $0.id != personID && !$0.name.isEmpty }) { other in
                    Button(other.name) { model.merge(person: personID, into: other.id) }
                }
            }
            .fixedSize()
            Button("Hide") { model.hide(person: personID) }
            Spacer()
        }
        .padding([.horizontal, .top], 12)
        .task(id: personID) { name = model.faces.people.first { $0.id == personID }?.name ?? "" }
    }
}
