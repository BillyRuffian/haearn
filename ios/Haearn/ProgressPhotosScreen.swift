import ImageIO
import PhotosUI
import SwiftUI
import UIKit

struct ProgressPhotoEntry: Decodable, Identifiable, Hashable {
    let id: Int
    let takenAt: Date
    let category: String?
    let notes: String?

    var label: String {
        ProgressPhotoCategory(rawValue: category ?? "")?.label ?? "Uncategorized"
    }

    var title: String {
        "\(takenAt.formatted(date: .abbreviated, time: .omitted)) · \(label)"
    }
}

struct ProgressPhotoPage: Decodable {
    let photos: [ProgressPhotoEntry]
    let nextBeforeId: Int?
}

struct ProgressPhotoDraft: Encodable {
    let takenAt: String
    let category: String
    let notes: String
    let imageBase64: Data
}

enum ProgressPhotoCategory: String, CaseIterable, Identifiable {
    case front, back, sideLeft = "side_left", sideRight = "side_right", other

    var id: String { rawValue }
    var label: String {
        switch self {
        case .front: "Front"
        case .back: "Back"
        case .sideLeft: "Left side"
        case .sideRight: "Right side"
        case .other: "Other"
        }
    }
}

struct ProgressPhotosScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var photos: [ProgressPhotoEntry] = []
    @State private var nextBeforeId: Int?
    @State private var category: ProgressPhotoCategory?
    @State private var loaded = false
    @State private var showingUpload = false

    var body: some View {
        List {
            Picker("Category", selection: $category) {
                Text("All photos").tag(ProgressPhotoCategory?.none)
                ForEach(ProgressPhotoCategory.allCases) { item in
                    Text(item.label).tag(Optional(item))
                }
            }
            .disabled(model.busy)
            if !loaded && model.busy {
                ProgressView()
            } else if !loaded {
                Button("Load photos") { Task { await load() } }
            } else if photos.isEmpty {
                ContentUnavailableView("No progress photos", systemImage: "photo.on.rectangle")
            } else {
                if photos.count > 1 {
                    NavigationLink("Compare photos") {
                        ProgressPhotoComparison(model: model, photos: photos)
                    }
                }
                ForEach(photos) { photo in
                    NavigationLink {
                        ProgressPhotoDetail(model: model, photo: photo, refresh: load)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(photo.title)
                            if let notes = photo.notes, !notes.isEmpty {
                                Text(notes).lineLimit(1).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let nextBeforeId {
                    Button("Load older photos") { Task { await loadPage(before: nextBeforeId) } }
                        .disabled(model.busy)
                }
            }
        }
        .navigationTitle("Progress photos")
        .toolbar {
            Button("Add photo", systemImage: "plus") { showingUpload = true }
                .disabled(model.busy)
        }
        .sheet(isPresented: $showingUpload) {
            NavigationStack {
                ProgressPhotoUpload(model: model, category: category ?? .front, refresh: load)
            }
        }
        .task(id: category) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        await loadPage(before: nil)
    }

    private func loadPage(before: Int?) async {
        let filter = category
        if let page = await model.performPlanning({ try await $0.progressPhotos(category: filter?.rawValue, before: before) }),
           category == filter {
            if before == nil {
                photos = page.photos
            } else {
                photos.append(contentsOf: page.photos)
            }
            nextBeforeId = page.nextBeforeId
            loaded = true
        }
    }
}

private struct ProgressPhotoDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let photo: ProgressPhotoEntry
    let refresh: () async -> Void
    @State private var image: UIImage?
    @State private var confirmingDeletion = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel(photo.title)
                        .accessibilityIdentifier("progress-photo-image")
                } else if model.busy {
                    ProgressView()
                } else {
                    Button("Load photo") { Task { await load() } }
                }
                LabeledContent("Taken", value: photo.takenAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Category", value: photo.label)
                if let notes = photo.notes, !notes.isEmpty { Text(notes) }
            }
            .padding()
        }
        .navigationTitle("Progress photo")
        .toolbar {
            Button("Delete photo", systemImage: "trash", role: .destructive) { confirmingDeletion = true }
                .disabled(model.busy)
        }
        .alert("Delete this progress photo?", isPresented: $confirmingDeletion) {
            Button("Delete", role: .destructive) {
                Task {
                    if await model.performPlanning({ try await $0.deleteProgressPhoto(photo.id); return true }) == true {
                        dismiss()
                        await refresh()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task { if image == nil { await load() } }
    }

    private func load() async {
        image = await model.performPlanning { try await $0.progressPhotoImage(photo.id) }
    }
}

private struct ProgressPhotoComparison: View {
    @ObservedObject var model: HaearnModel
    let photos: [ProgressPhotoEntry]
    @State private var first: Int
    @State private var second: Int
    @State private var images: (UIImage, UIImage)?

    init(model: HaearnModel, photos: [ProgressPhotoEntry]) {
        self.model = model
        self.photos = photos
        _first = State(initialValue: photos[1].id)
        _second = State(initialValue: photos[0].id)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                photoPicker("Left photo", selection: $first)
                photoPicker("Right photo", selection: $second)
                Button("Show comparison") { Task { await load() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(first == second || model.busy)
                if let images {
                    HStack(alignment: .top) {
                        column(images.0, id: first)
                        column(images.1, id: second)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Compare photos")
        .onChange(of: first) { _, _ in images = nil }
        .onChange(of: second) { _, _ in images = nil }
        .task { await load() }
    }

    private func photoPicker(_ name: String, selection: Binding<Int>) -> some View {
        Picker(name, selection: selection) {
            ForEach(photos) { photo in Text(photo.title).tag(photo.id) }
        }
        .disabled(model.busy)
    }

    private func column(_ image: UIImage, id: Int) -> some View {
        let title = photos.first { $0.id == id }?.title ?? "Progress photo"
        return VStack {
            Image(uiImage: image).resizable().scaledToFit()
                .accessibilityLabel(title)
                .accessibilityIdentifier("comparison-photo")
            Text(title).font(.caption)
        }
        .frame(maxWidth: .infinity)
    }

    private func load() async {
        let left = first
        let right = second
        images = await model.performPlanning { api in
            let firstImage = try await api.progressPhotoImage(left)
            let secondImage = try await api.progressPhotoImage(right)
            return (firstImage, secondImage)
        }
    }
}

private struct ProgressPhotoUpload: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let refresh: () async -> Void
    @State private var category: ProgressPhotoCategory
    @State private var takenAt = Date.now
    @State private var notes = ""
    @State private var jpeg: Data?
    @State private var processing = false

    init(model: HaearnModel, category: ProgressPhotoCategory, refresh: @escaping () async -> Void) {
        self.model = model
        self.refresh = refresh
        _category = State(initialValue: category)
    }

    var body: some View {
        Form {
            PrivatePhotoSource(jpeg: $jpeg, processing: $processing, label: "Selected progress photo")
                .disabled(model.busy)
            DatePicker("Taken at", selection: $takenAt)
            Picker("Category", selection: $category) {
                ForEach(ProgressPhotoCategory.allCases) { item in Text(item.label).tag(item) }
            }
            TextField("Notes", text: $notes, axis: .vertical)
            if notes.count > 2_000 { Text("Notes must be 2,000 characters or fewer.") }
        }
        .navigationTitle("Add progress photo")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(model.busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(jpeg == nil || processing || model.busy || notes.count > 2_000)
            }
        }
        .interactiveDismissDisabled(model.busy)
    }

    private func save() async {
        guard let jpeg else { return }
        let draft = ProgressPhotoDraft(takenAt: takenAt.formatted(.iso8601), category: category.rawValue,
            notes: notes, imageBase64: jpeg)
        if await model.performPlanning({ try await $0.uploadProgressPhoto(draft) }) != nil {
            dismiss()
            await refresh()
        }
    }
}

struct PrivatePhotoSource: View {
    @Binding var jpeg: Data?
    @Binding var processing: Bool
    let label: String
    @State private var selection: PhotosPickerItem?
    @State private var invalidImage = false
    @State private var takingPhoto = false

    var body: some View {
        Group {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take photo", systemImage: "camera") { takingPhoto = true }
                    .disabled(processing)
            }
            PhotosPicker(selection: $selection, matching: .images) {
                Label("Choose from Photos", systemImage: "photo")
            }
            if processing {
                ProgressView()
            } else if let jpeg, let image = UIImage(data: jpeg) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxHeight: 200)
                    .accessibilityLabel(label)
            } else if invalidImage {
                Text("Couldn’t prepare that image. Choose another photo.")
            }
        }
        .task(id: selection) {
            if let selection { await prepare(selection) }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            PrivatePhotoCamera { image in
                if let image {
                    selection = nil
                    jpeg = Self.normalizeJPEG(image)
                    invalidImage = jpeg == nil
                    processing = false
                }
                takingPhoto = false
            }
            .ignoresSafeArea()
        }
    }

    private func prepare(_ item: PhotosPickerItem) async {
        jpeg = nil
        invalidImage = false
        processing = true
        let data = try? await item.loadTransferable(type: Data.self)
        guard !Task.isCancelled else { return }
        jpeg = data.flatMap { Self.makeJPEG($0) }
        invalidImage = jpeg == nil
        processing = false
    }

    static func makeJPEG(_ data: Data) -> Data? {
        guard data.count <= 30_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_600
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.82).flatMap {
            $0.count <= 2_500_000 ? $0 : nil
        }
    }

    static func normalizeJPEG(_ image: UIImage) -> Data? {
        let edge = max(image.size.width, image.size.height)
        guard edge > 0 else { return nil }
        let factor = min(1, 1_600 / edge)
        let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.82) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return jpeg.count <= 2_500_000 ? jpeg : nil
    }

}

private struct PrivatePhotoCamera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image"]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void

        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
    }
}
