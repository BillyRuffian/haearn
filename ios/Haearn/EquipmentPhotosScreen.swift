import SwiftUI
import UIKit

struct EquipmentThumbnail: View {
    @ObservedObject var model: HaearnModel
    let machineId: Int
    let photoId: Int
    @State private var preview: UIImage?

    var body: some View {
        ZStack {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFill()
            } else {
                Image(systemName: "dumbbell").foregroundStyle(.secondary)
            }
        }
        .frame(width: 48, height: 48)
        .background(.quaternary, in: .rect(cornerRadius: 10))
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: photoId) {
            preview = nil
            // Skip rows that scroll past immediately.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let image = await model.equipmentThumbnail(machineId: machineId, photoId: photoId)
            if !Task.isCancelled { preview = image }
        }
    }
}

struct EquipmentPhoto: Decodable, Identifiable {
    let id: Int
    let createdAt: Date
}

struct EquipmentPhotoPage: Decodable {
    let photos: [EquipmentPhoto]
    let nextBeforeId: Int?
}

struct EquipmentPhotosScreen: View {
    @ObservedObject var model: HaearnModel
    let machineId: Int
    let machineName: String
    let canEdit: Bool
    var onPhotosChanged: () async -> Void = {}
    @State private var photos: [EquipmentPhoto] = []
    @State private var nextBeforeId: Int?
    @State private var current = 0
    @State private var loaded = false
    @State private var loading = false
    @State private var adding = false
    @State private var confirmingDeletion = false

    private var selected: EquipmentPhoto? {
        photos.indices.contains(current) ? photos[current] : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(machineName).font(.headline)
                if let selected {
                    EquipmentPhotoImage(model: model, machineId: machineId, photo: selected)
                        .id(selected.id)
                    LabeledContent("Added", value: selected.createdAt.formatted(date: .abbreviated, time: .omitted))
                    if photos.count > 1 || nextBeforeId != nil {
                        photoNavigation
                    }
                } else if loaded {
                    ContentUnavailableView("No equipment photos", systemImage: "photo.on.rectangle")
                } else if loading {
                    ProgressView("Loading equipment photos")
                } else {
                    Button("Load equipment photos") { Task { await load() } }
                }
            }
            .frame(maxWidth: 630)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Equipment photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canEdit {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if selected != nil {
                        Button("Delete photo", systemImage: "trash", role: .destructive) { confirmingDeletion = true }
                            .disabled(model.busy)
                    }
                    Button("Add photo", systemImage: "plus") { adding = true }
                        .disabled(model.busy)
                }
            }
        }
        .task { if !loaded { await load() } }
        .refreshable { await load(keeping: selected?.id) }
        .sheet(isPresented: $adding) {
            NavigationStack {
                EquipmentPhotoUpload(model: model, machineId: machineId) { newPhoto in
                    await load(keeping: newPhoto.id)
                    await onPhotosChanged()
                }
            }
        }
        .alert("Delete this equipment photo?", isPresented: $confirmingDeletion, presenting: selected) { photo in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await delete(photo) } }
        }
    }

    private var photoNavigation: some View {
        HStack {
            Button("Previous photo", systemImage: "chevron.left") { current -= 1 }
                .labelStyle(.iconOnly)
                .disabled(current == 0 || loading)
            Spacer()
            Text(nextBeforeId == nil ? "Photo \(current + 1) of \(photos.count)" : "Photo \(current + 1)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
            Button("Next photo", systemImage: "chevron.right") {
                if current + 1 < photos.count {
                    current += 1
                } else if let nextBeforeId {
                    Task { await loadOlder(before: nextBeforeId) }
                }
            }
            .labelStyle(.iconOnly)
            .disabled(loading || current + 1 == photos.count && nextBeforeId == nil)
        }
        .buttonStyle(.bordered)
    }

    private func load(keeping id: Int? = nil) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let page = await model.loadScreen({ try await $0.equipmentPhotos(machineId: machineId) }) else { return }
        photos = page.photos
        nextBeforeId = page.nextBeforeId
        current = photos.firstIndex { $0.id == id } ?? 0
        loaded = true
    }

    private func loadOlder(before cursor: Int) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let page = await model.loadScreen({
            try await $0.equipmentPhotos(machineId: machineId, before: cursor)
        }) else { return }
        let existing = Set(photos.map(\.id))
        let added = page.photos.filter { !existing.contains($0.id) }
        if !added.isEmpty {
            current = photos.count
            photos.append(contentsOf: added)
        }
        nextBeforeId = page.nextBeforeId
    }

    private func delete(_ photo: EquipmentPhoto) async {
        if await model.loadScreen({ try await $0.deleteEquipmentPhoto(machineId: machineId, photoId: photo.id); return true }) == true {
            model.equipmentPhotosChanged(machineId: machineId)
            photos.removeAll { $0.id == photo.id }
            current = max(0, min(current, photos.count - 1))
            if photos.isEmpty { await load() }
            await onPhotosChanged()
        }
    }
}

private struct EquipmentPhotoImage: View {
    @ObservedObject var model: HaearnModel
    let machineId: Int
    let photo: EquipmentPhoto
    @State private var image: UIImage?
    @State private var loading = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .accessibilityLabel("Equipment photo")
                    .accessibilityIdentifier("equipment-photo-image")
            } else if loading {
                ProgressView("Loading photo")
            } else {
                Button("Load photo") { Task { await load() } }
            }
        }
        .frame(maxWidth: .infinity)
        .task { if image == nil { await load() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        image = await model.loadScreen {
            try await $0.equipmentPhotoImage(machineId: machineId, photoId: photo.id)
        }
    }
}

struct EquipmentPhotoUpload: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let machineId: Int
    let onUploaded: (EquipmentPhoto) async -> Void
    @State private var jpeg: Data?
    @State private var processing = false

    var body: some View {
        Form {
            PrivatePhotoSource(jpeg: $jpeg, processing: $processing, label: "Selected equipment photo")
                .disabled(model.busy)
        }
        .navigationTitle("Add equipment photo")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(model.busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(jpeg == nil || processing || model.busy)
            }
        }
        .interactiveDismissDisabled(model.busy)
    }

    private func save() async {
        guard let jpeg, let photo = await model.performPlanning({
            try await $0.uploadEquipmentPhoto(machineId: machineId, jpeg: jpeg)
        }) else { return }
        model.equipmentPhotosChanged(machineId: machineId)
        dismiss()
        await onUploaded(photo)
    }
}
