import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private enum HomeBackgroundError: LocalizedError {
    case invalidImage

    var errorDescription: String? { "无法读取这张照片，请换一张试试。" }
}

private actor HomeBackgroundFile {
    let url: URL

    init(url: URL) { self.url = url }

    func read() -> Data? { try? Data(contentsOf: url) }

    func prepare(_ original: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2_400
        ]
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw HomeBackgroundError.invalidImage
        }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw HomeBackgroundError.invalidImage
        }
        CGImageDestinationAddImage(destination, thumbnail, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw HomeBackgroundError.invalidImage }
        return bytes as Data
    }

    func save(_ photo: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try photo.write(to: url, options: .atomic)
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

@MainActor
@Observable
final class HomeBackgroundStore {
    static let dimmingKey = "home-background-dimming"
    static let defaultDimming = 0.62

    private(set) var image: UIImage?
    private(set) var imageID = UUID()
    private(set) var isChanging = false
    @ObservationIgnored private let file: HomeBackgroundFile
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var revision = 0

    init(directory: URL) {
        file = HomeBackgroundFile(url: directory.appendingPathComponent("home-background.jpg"))
    }

    func load() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        let currentRevision = revision
        let data = await file.read()
        guard currentRevision == revision else { return }
        if let data { updateImage(UIImage(data: data)) }
    }

    func prepare(_ data: Data) async throws -> Data {
        try await file.prepare(data)
    }

    func select(_ data: Data) async throws {
        guard !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        try await file.save(data)
        revision += 1
        updateImage(UIImage(data: data))
    }

    func remove() async throws {
        guard !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        try await file.remove()
        revision += 1
        updateImage(nil)
    }

    private func updateImage(_ image: UIImage?) {
        self.image = image
        imageID = UUID()
    }
}

private struct WallpaperCrop: View {
    let image: UIImage
    let zoom: Double
    let x: Double
    let y: Double
    let dim: Double
    var move: ((Double, Double) -> Void)?
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = max(size.width / image.size.width, size.height / image.size.height) * CGFloat(zoom)
            let width = image.size.width * scale
            let height = image.size.height * scale
            let dx = max(0, (width - size.width) / 2)
            let dy = max(0, (height - size.height) / 2)
            Image(uiImage: image)
                .resizable()
                .frame(width: width, height: height)
                .offset(x: min(dx, max(-dx, CGFloat(x) * dx + drag.width)),
                        y: min(dy, max(-dy, CGFloat(y) * dy + drag.height)))
                .frame(width: size.width, height: size.height)
                .clipped()
                .overlay(Color.black.opacity(dim))
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { value, state, _ in
                    state = value.translation
                }.onEnded { value in
                    let a = dx > 0.01 ? x + Double(value.translation.width / dx) : 0
                    let b = dy > 0.01 ? y + Double(value.translation.height / dy) : 0
                    move?(min(1, max(-1, a)), min(1, max(-1, b)))
                })
        }
    }
}

struct HomeBackground: View {
    @Environment(HomeBackgroundStore.self) private var background
    @AppStorage("wallpaperZoom") private var zoom = 1.0
    @AppStorage("wallpaperX") private var x = 0.0
    @AppStorage("wallpaperY") private var y = 0.0
    @AppStorage(HomeBackgroundStore.dimmingKey) private var dimming = HomeBackgroundStore.defaultDimming

    var body: some View {
        ZStack {
            Color.black
            if let image = background.image {
                WallpaperCrop(image: image, zoom: zoom, x: x, y: y, dim: dimming)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HomeBackgroundSettings: View {
    @Environment(HomeBackgroundStore.self) private var background
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("wallpaperZoom") private var savedZoom = 1.0
    @AppStorage("wallpaperX") private var savedX = 0.0
    @AppStorage("wallpaperY") private var savedY = 0.0
    @AppStorage(HomeBackgroundStore.dimmingKey) private var savedDim = HomeBackgroundStore.defaultDimming
    @State private var zoom = 1.0
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var dim = HomeBackgroundStore.defaultDimming
    @State private var selected: PhotosPickerItem?
    @State private var pending: Data?
    @State private var preview: UIImage?
    @State private var loaded = false
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ZStack {
                    Color.black
                    if let preview {
                        WallpaperCrop(image: preview, zoom: zoom, x: x, y: y, dim: dim) { a, b in
                            x = a
                            y = b
                        }
                    }
                    HomeView(isPreview: true)
                        .frame(width: 393, height: 852, alignment: .top)
                        .scaleEffect(0.46)
                        .frame(width: 181, height: 392)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .frame(width: 181, height: 392)
                .clipShape(.rect(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.35)).allowsHitTesting(false) }
                PhotosPicker(selection: $selected, matching: .images, preferredItemEncoding: .current) {
                    Label(isLoading ? "正在读取照片" : (preview == nil ? "选择照片" : "更换照片"), systemImage: "photo")
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(SpaceStyle.homeSurface, in: .rect(cornerRadius: 14))
                }
                if preview != nil {
                    Text("拖动预览调整位置").font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Text("缩放")
                        Slider(value: $zoom, in: 1...4).accessibilityLabel("缩放")
                    }
                    HStack {
                        Text("压暗")
                        Slider(value: $dim, in: 0.25...0.90, step: 0.05).accessibilityLabel("压暗程度")
                    }
                    Button("恢复纯黑背景", role: .destructive) {
                        pending = nil
                        preview = nil
                        resetCrop()
                    }
                }
            }
            .padding(20)
        }
        .background(Color.black)
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await save() }
            } label: {
                Text("保存").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(SpaceStyle.accent, in: .rect(cornerRadius: 15))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.regularMaterial)
        }
        .disabled(isLoading || background.isChanging)
        .interactiveDismissDisabled(background.isChanging)
        .navigationTitle("首页背景")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            preview = background.image
            zoom = savedZoom
            x = savedX
            y = savedY
            dim = savedDim
        }
        .task(id: selected) {
            guard let selected else { return }
            isLoading = true
            defer { isLoading = false; self.selected = nil }
            do {
                guard let bytes = try await selected.loadTransferable(type: Data.self) else {
                    throw HomeBackgroundError.invalidImage
                }
                let data = try await background.prepare(bytes)
                try Task.checkCancellation()
                guard let image = UIImage(data: data) else { throw HomeBackgroundError.invalidImage }
                pending = data
                preview = image
                resetCrop()
            } catch {
                if !Task.isCancelled { store.report(error) }
            }
        }
        .modifier(EditFeedback())
    }

    private func resetCrop() {
        zoom = 1
        x = 0
        y = 0
    }

    private func save() async {
        do {
            if let pending { try await background.select(pending) }
            else if preview == nil { try await background.remove() }
            savedZoom = zoom
            savedX = x
            savedY = y
            savedDim = dim
            dismiss()
        } catch { store.report(error) }
    }
}
