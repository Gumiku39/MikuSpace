import ImageIO
import MapKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct FootprintMapScreen: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var locator = FootprintLocator()
    @State private var locationRequest: UUID?
    @State private var focusedID: UUID?
    @State private var undoID: UUID?
    @State private var selection: Footprint?
    @State private var locationError: FootprintLocationError?

    var body: some View {
        VStack(spacing: 0) {
            header
            FootprintMap(points: store.data.footprints ?? [], focusedID: focusedID, selectedID: selection?.id,
                         reduceMotion: reduceMotion) { id in
                selection = store.data.footprints?.first { $0.id == id }
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                if let undoID {
                    HStack(spacing: 8) {
                        Label("位置已保存", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(SpaceStyle.homeAccent)
                        Button("撤销") {
                            Task { await undo(undoID) }
                        }
                        .buttonStyle(HomeActionButtonStyle())
                        .disabled(store.isWriting)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 28)
                    .transition(.opacity)
                }
            }
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: undoID)
        .task(id: locationRequest) {
            if locationRequest != nil { await addCurrentPosition() }
        }
        .task(id: undoID) {
            guard let undoID else { return }
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            if self.undoID == undoID { self.undoID = nil }
        }
        .sheet(item: $selection) { point in
            FootprintDetail(id: point.id, hasContent: point.photoID != nil || !point.note.isEmpty)
        }
        .alert("定位失败", isPresented: Binding(
            get: { locationError != nil },
            set: { if !$0 { locationError = nil } }
        )) {
            if locationError == .permission {
                Button("打开设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Task { await UIApplication.shared.open(url) }
                    }
                }
            }
            Button("知道了", role: .cancel) {}
        } message: {
            Text(locationError?.localizedDescription ?? "")
        }
        .alert("Miku Space", isPresented: Binding(
            get: { selection == nil && store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }

    private var header: some View {
        HomeSectionHeader(title: "足迹地图") {
            Button {
                locationRequest = UUID()
            } label: {
                if locationRequest != nil {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(.black).accessibilityHidden(true)
                        Text("定位中…")
                    }
                } else {
                    Label("添加位置", systemImage: "plus")
                }
            }
            .buttonStyle(HomeActionButtonStyle(prominent: true))
            .disabled(locationRequest != nil || store.isWriting)
            .accessibilityIdentifier("footprint-add")
        }
        .padding(.leading, 50)
        .overlay(alignment: .topLeading) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回首页")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func addCurrentPosition() async {
        defer { locationRequest = nil }
        do {
            let coordinate = try await locator.currentPosition()
            try Task.checkCancellation()
            let point = Footprint(latitude: coordinate.latitude, longitude: coordinate.longitude)
            if await store.change({ $0.addFootprint(point) }) {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                focusedID = point.id
                undoID = point.id
            }
        } catch is CancellationError {
            return
        } catch let error as FootprintLocationError {
            locationError = error
        } catch {
            store.report(error)
        }
    }

    private func undo(_ id: UUID) async {
        if await store.change({ $0.footprints?.removeAll { $0.id == id } }) {
            if undoID == id { undoID = nil }
            if focusedID == id { focusedID = nil }
        }
    }
}

private struct FootprintDetail: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var noteFocused: Bool
    @State private var detent: PresentationDetent
    @State private var editing = false
    @State private var note = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var isLoading = false
    @State private var confirmsDelete = false
    let id: UUID

    init(id: UUID, hasContent: Bool) {
        self.id = id
        _detent = State(initialValue: hasContent ? .medium : .height(220))
    }

    private var point: Footprint? { store.data.footprints?.first { $0.id == id } }

    var body: some View {
        ScrollView {
            if let point {
                VStack(alignment: .leading, spacing: 14) {
                    header(for: point)
                    if editing {
                        noteEditor
                    } else {
                        if let photo {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 340)
                                .clipShape(.rect(cornerRadius: 12))
                                .accessibilityLabel("足迹照片")
                        }
                        if !point.note.isEmpty {
                            Text(point.note)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        actions(for: point)
                    }
                }
                .padding(20)
                .padding(.top, 8)
            }
        }
        .background(SpaceStyle.homeSurface)
        .presentationDetents([.height(220), .medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(SpaceStyle.homeSurface)
        .interactiveDismissDisabled(store.isWriting || isLoading || editing)
        .task(id: point?.photoID) { await loadPhoto() }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            isLoading = true
            Task {
                defer {
                    isLoading = false
                    selectedPhoto = nil
                }
                await savePhoto(item)
            }
        }
        .modifier(ConfirmDelete(isPresented: $confirmsDelete, title: "删除这条足迹？") {
            Task {
                if await store.change({ $0.footprints?.removeAll { $0.id == id } }) { dismiss() }
            }
        })
        .modifier(EditFeedback())
    }

    private func header(for point: Footprint) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text("已保存的位置")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(point.savedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                if point.photoID != nil {
                    Button("移除照片", systemImage: "photo.badge.minus") {
                        Task { await store.change { try $0.editFootprint(id) { $0.photoID = nil } } }
                    }
                }
                Button(role: .destructive) {
                    confirmsDelete = true
                } label: {
                    Label("删除足迹", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多操作")
            .disabled(store.isWriting || isLoading || editing)
        }
    }

    private func actions(for point: Footprint) -> some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                Label(isLoading ? "读取照片…" : (point.photoID == nil ? "添加照片" : "更换照片"),
                      systemImage: "photo")
            }
            .buttonStyle(HomeActionButtonStyle())
            .disabled(isLoading || store.isWriting)
            Button {
                note = point.note
                editing = true
                detent = .large
                noteFocused = true
            } label: {
                Label(point.note.isEmpty ? "添加文字" : "编辑文字", systemImage: "pencil")
            }
            .buttonStyle(HomeActionButtonStyle())
            .disabled(isLoading || store.isWriting)
        }
    }

    private var noteEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("写点什么", text: $note, axis: .vertical)
                .lineLimit(4...12)
                .padding(12)
                .background(Color.black.opacity(0.35), in: .rect(cornerRadius: 10))
                .focused($noteFocused)
            HStack {
                Button("取消") { finishEditing() }
                    .buttonStyle(HomeActionButtonStyle())
                Button("保存") {
                    let updated = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        if await store.change({ try $0.editFootprint(id) { $0.note = updated } }) {
                            finishEditing()
                        }
                    }
                }
                .buttonStyle(HomeActionButtonStyle(prominent: true))
                .disabled(note.count > 2_000 || store.isWriting)
            }
        }
    }

    private func finishEditing() {
        noteFocused = false
        editing = false
        detent = point.map { $0.note.isEmpty && $0.photoID == nil ? .height(220) : .medium } ?? .height(220)
    }

    private func loadPhoto() async {
        photo = nil
        guard let photoID = point?.photoID else { return }
        do {
            let data = try await store.readFootprintPhoto(photoID)
            try Task.checkCancellation()
            guard point?.photoID == photoID else { return }
            guard let decoded = UIImage(data: data) else { throw FootprintImageError.unreadable }
            photo = decoded
        } catch is CancellationError {
            return
        } catch {
            if point?.photoID == photoID { store.report(error) }
        }
    }

    private func savePhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw FootprintImageError.unreadable
            }
            let jpeg = try await Task.detached(priority: .userInitiated) { try FootprintPhotoJPEG.make(from: data) }.value
            let media = FootprintPhoto(data: jpeg)
            if await store.change(footprintPhoto: media, { try $0.editFootprint(id) { $0.photoID = media.id } }) {
                detent = .medium
            }
        } catch {
            store.report(error)
        }
    }
}

private enum FootprintImageError: LocalizedError {
    case unreadable

    var errorDescription: String? { "无法读取这张照片，请换一张再试。" }
}

private enum FootprintPhotoJPEG {
    static func make(from bytes: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else {
            throw FootprintImageError.unreadable
        }
        for (size, quality) in [(1400, 0.86), (1000, 0.77), (720, 0.68)] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { break }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
            ) else { break }
            CGImageDestinationAddImage(destination, image,
                [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), FootprintPhoto.isValid(data as Data) {
                return data as Data
            }
        }
        throw FootprintImageError.unreadable
    }
}
