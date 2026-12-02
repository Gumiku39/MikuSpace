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

    func save(_ original: Data) throws -> Data {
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
        let photo = bytes as Data
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try photo.write(to: url, options: .atomic)
        return photo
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

    func select(_ data: Data) async throws {
        guard !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        let photo = try await file.save(data)
        revision += 1
        updateImage(UIImage(data: photo))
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

struct HomeBackground: View {
    @Environment(HomeBackgroundStore.self) private var background
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HomeBackgroundStore.dimmingKey) private var dimming = HomeBackgroundStore.defaultDimming

    var body: some View {
        ZStack {
            Color.black
            if let image = background.image {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                .overlay { Color.black.opacity(dimming) }
                .id(background.imageID)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: background.imageID)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HomeBackgroundSettings: View {
    @Environment(HomeBackgroundStore.self) private var background
    @Environment(SpaceStore.self) private var store
    @AppStorage(HomeBackgroundStore.dimmingKey) private var dimming = HomeBackgroundStore.defaultDimming
    @State private var selected: PhotosPickerItem?
    @State private var isLoading = false

    var body: some View {
        Form {
            Section("预览") {
                HomeBackground()
                    .frame(height: 156)
                    .overlay(alignment: .bottomLeading) {
                        Text("Miku Space").font(.title2.bold()).padding(16)
                    }
                    .clipShape(.rect(cornerRadius: 12))
                    .listRowInsets(EdgeInsets())
            }
            Section {
                PhotosPicker(selection: $selected, matching: .images, preferredItemEncoding: .current) {
                    Label(isLoading ? "正在读取照片" : "选择照片", systemImage: "photo")
                }
                .disabled(isLoading || background.isChanging)
                if background.image != nil {
                    LabeledContent("压暗程度", value: dimming.formatted(.percent.precision(.fractionLength(0))))
                    Slider(value: $dimming, in: 0.25...0.90, step: 0.05)
                        .accessibilityLabel("压暗程度")
                    Button("恢复纯黑背景", role: .destructive) {
                        Task {
                            do { try await background.remove() }
                            catch { store.report(error) }
                        }
                    }
                    .disabled(isLoading || background.isChanging)
                }
            }
        }
        .navigationTitle("首页背景")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selected) { _, item in
            guard let item else { return }
            isLoading = true
            Task {
                defer { isLoading = false; selected = nil }
                do {
                    guard let bytes = try await item.loadTransferable(type: Data.self) else {
                        throw HomeBackgroundError.invalidImage
                    }
                    try await background.select(bytes)
                } catch { store.report(error) }
            }
        }
        .modifier(EditFeedback())
    }
}
