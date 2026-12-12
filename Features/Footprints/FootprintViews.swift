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
    @State private var viewport = FootprintViewport()
    @State private var isPicking = false
    @State private var isSearching = false
    @State private var locationRequest: UUID?
    @State private var focusedID: UUID?
    @State private var undoID: UUID?
    @State private var moveConfirmation: UUID?
    @State private var selection: Footprint?
    @State private var locationError: FootprintLocationError?

    var body: some View {
        ZStack(alignment: .top) {
            FootprintMap(points: store.data.footprints ?? [], viewport: viewport, isPicking: isPicking,
                         focusedID: focusedID, selectedID: selection?.id, reduceMotion: reduceMotion,
                         canMove: !store.isWriting && selection == nil, move: moveFootprint) { id in
                selection = store.data.footprints?.first { $0.id == id }
            }
            .overlay {
                if isPicking { crosshair }
            }
            .ignoresSafeArea()
            .overlay(alignment: .bottomTrailing) {
                VStack(alignment: .trailing, spacing: 12) {
                    if !isPicking {
                        Button {
                            locationRequest = UUID()
                        } label: {
                            Image(systemName: "location.fill")
                                .frame(width: 46, height: 46)
                                .background(.regularMaterial, in: Circle())
                        }
                        .accessibilityLabel("定位到我")
                        .disabled(locationRequest != nil || store.isWriting)
                    }
                    locationAction
                }
                .padding(.trailing, 16)
                .padding(.bottom, isPicking ? 150 : 36)
            }
            .overlay(alignment: .bottom) {
                if isPicking {
                    pickerActions
                } else if moveConfirmation != nil {
                    Label("位置已更新", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(SpaceStyle.homeAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 158)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                } else if let undoID {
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
                    .padding(.bottom, 158)
                    .transition(.opacity)
                }
            }
            header
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: undoID)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: moveConfirmation)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isPicking)
        .task(id: locationRequest) {
            if let locationRequest { await centerOnCurrentPosition(for: locationRequest) }
        }
        .task(id: moveConfirmation) {
            guard let moveConfirmation else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if self.moveConfirmation == moveConfirmation { self.moveConfirmation = nil }
        }
        .task(id: undoID) {
            guard let undoID else { return }
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            if self.undoID == undoID { self.undoID = nil }
        }
        .sheet(isPresented: $isSearching) {
            FootprintSearchSheet(region: viewport.searchRegion) { item in
                viewport.showSearchResult(item, isPicking: isPicking, animated: !reduceMotion)
                isSearching = false
            }
        }
        .sheet(item: $selection) { point in
            FootprintDetail(id: point.id, hasContent: !point.photoIDs.isEmpty || !point.note.isEmpty)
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
        HStack(spacing: 10) {
            Button {
                if isPicking { cancelPicking() }
                else { dismiss() }
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel(isPicking ? "返回足迹地图" : "返回首页")
            Spacer(minLength: 0)
            Text(isPicking ? "选择位置" : "足迹地图")
                .font(.headline)
                .shadow(color: .black, radius: 3)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                locationRequest = nil
                isSearching = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel("搜索地址")
            .accessibilityIdentifier("footprint-search")
        }
        .buttonStyle(.plain)
        .disabled(store.isWriting)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var locationAction: some View {
        if isPicking {
            Button {
                locationRequest = UUID()
            } label: {
                if locationRequest != nil {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        Text("定位中…")
                    }
                } else {
                    Label("定位到我", systemImage: "location")
                }
            }
            .buttonStyle(HomeActionButtonStyle())
            .disabled(locationRequest != nil || store.isWriting)
            .accessibilityIdentifier("footprint-locate")
        } else {
            Button {
                locationRequest = nil
                viewport.clearSearchPin()
                isPicking = true
            } label: {
                Label("添加位置", systemImage: "plus").padding(8)
            }
            .buttonStyle(HomeActionButtonStyle(prominent: true))
            .disabled(store.isWriting)
            .accessibilityIdentifier("footprint-add")
        }
    }

    private var crosshair: some View {
        Image(systemName: "scope")
            .font(.system(size: 40, weight: .medium))
            .foregroundStyle(SpaceStyle.homeAccent)
            .shadow(color: .black.opacity(0.9), radius: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.opacity)
    }

    private var pickerActions: some View {
        VStack(spacing: 12) {
            Text("拖动或缩放地图，让准星对准要保存的位置")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 14) {
                Button(action: cancelPicking) { Text("取消").frame(maxWidth: .infinity).padding(.vertical, 5) }
                    .buttonStyle(HomeActionButtonStyle())
                    .accessibilityIdentifier("footprint-cancel-pick")
                Button {
                    Task { await saveSelectedPosition() }
                } label: {
                    Text("保存位置").frame(maxWidth: .infinity).padding(.vertical, 5)
                }
                .buttonStyle(HomeActionButtonStyle(prominent: true))
                .disabled(locationRequest != nil || store.isWriting)
                .accessibilityIdentifier("footprint-save-pick")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 9)
        .padding(.bottom, 12)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.bottom, 32)
        .transition(.opacity)
    }

    private func cancelPicking() {
        guard !store.isWriting else { return }
        locationRequest = nil
        isPicking = false
    }

    private func centerOnCurrentPosition(for request: UUID) async {
        defer {
            if locationRequest == request { locationRequest = nil }
        }
        do {
            let coordinate = try await locator.currentPosition()
            try Task.checkCancellation()
            guard locationRequest == request else { return }
            viewport.center(on: coordinate)
        } catch is CancellationError {
            return
        } catch let error as FootprintLocationError {
            if locationRequest == request { locationError = error }
        } catch {
            if locationRequest == request { store.report(error) }
        }
    }

    private func saveSelectedPosition() async {
        guard isPicking, !store.isWriting, let coordinate = viewport.crosshairCoordinate else { return }
        let point = Footprint(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if await store.change({ $0.addFootprint(point) }) {
            isPicking = false
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            focusedID = point.id
            undoID = point.id
        }
    }

    private func moveFootprint(_ id: UUID, to coordinate: CLLocationCoordinate2D) async -> Bool {
        let saved = await store.change {
            try $0.moveFootprint(id, latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        if saved {
            moveConfirmation = UUID()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        return saved
    }

    private func undo(_ id: UUID) async {
        if await store.change({ $0.footprints?.removeAll { $0.id == id } }) {
            if undoID == id { undoID = nil }
            if focusedID == id { focusedID = nil }
        }
    }
}

private struct FootprintSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isEditing: Bool
    @State private var query = ""
    @State private var request: Request?
    @State private var phase = Phase.idle

    let region: MKCoordinateRegion?
    let select: (MKMapItem) -> Void

    private struct Request: Equatable {
        let id = UUID()
        let query: String
    }

    private enum Phase {
        case idle, searching, failed
        case results([MKMapItem])
    }

    var body: some View {
        NavigationStack {
            List {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("输入地址或地点名称", text: $query)
                        .focused($isEditing)
                        .submitLabel(.search)
                        .onSubmit(startSearch)
                        .accessibilityIdentifier("footprint-search-query")
                    Button("搜索", action: startSearch)
                        .buttonStyle(.borderless)
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("footprint-search-submit")
                }
                switch phase {
                case .idle:
                    EmptyView()
                case .searching:
                    ProgressView("正在搜索…")
                case .failed:
                    Text("搜索失败，请检查网络后重试。")
                        .foregroundStyle(.secondary)
                case .results(let items) where items.isEmpty:
                    Text("没有找到匹配地点。可以加上城市名再试。")
                        .foregroundStyle(.secondary)
                case .results(let items):
                    ForEach(items.indices, id: \.self) { index in
                        resultRow(items[index])
                    }
                }
            }
            .spaceList()
            .navigationTitle("搜索地址")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear { isEditing = true }
            .onChange(of: query) {
                request = nil
                phase = .idle
            }
            .task(id: request) {
                if let request { await search(request) }
            }
        }
    }

    private func startSearch() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        isEditing = false
        phase = .searching
        request = Request(query: term)
    }

    private func search(_ request: Request) async {
        let criteria = MKLocalSearch.Request()
        criteria.naturalLanguageQuery = request.query
        if let region { criteria.region = region }
        do {
            let response = try await MKLocalSearch(request: criteria).start()
            guard !Task.isCancelled, self.request == request else { return }
            phase = .results(response.mapItems.filter { CLLocationCoordinate2DIsValid($0.placemark.coordinate) })
        } catch {
            guard !Task.isCancelled, self.request == request else { return }
            phase = (error as? MKError)?.code == .placemarkNotFound ? .results([]) : .failed
        }
    }

    private func resultRow(_ item: MKMapItem) -> some View {
        let address = item.placemark.title
        let name = item.name ?? address ?? "地图位置"
        return Button {
            select(item)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).foregroundStyle(.primary)
                if let address, address != name {
                    Text(address).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct FootprintDetail: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var noteFocused: Bool
    @State private var detent: PresentationDetent
    @State private var editing = false
    @State private var editingColor = false
    @State private var note = ""
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var displayedPhotoID: UUID?
    @State private var photos: [UUID: UIImage] = [:]
    @State private var isLoading = false
    @State private var confirmsDelete = false
    let id: UUID

    init(id: UUID, hasContent: Bool) {
        self.id = id
        _detent = State(initialValue: hasContent ? .large : .height(306))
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
                        if !point.photoIDs.isEmpty {
                            photoGallery(point.photoIDs)
                        }
                        if !point.note.isEmpty {
                            Text(point.note)
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        VStack(spacing: 0) {
                            actions(for: point)
                            Divider()
                            colorButton(for: point)
                        }
                        .padding(.horizontal, 14)
                        .background(.white.opacity(0.06), in: .rect(cornerRadius: 16))
                    }
                }
                .padding(20)
                .padding(.top, 8)
            }
        }
        .background(SpaceStyle.homeSurface)
        .presentationDetents([.height(306), .medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(SpaceStyle.homeSurface)
        .interactiveDismissDisabled(store.isWriting || isLoading || editing)
        .sheet(isPresented: $editingColor) {
            if let point {
                NavigationStack { FootprintColorEditor(id: point.id, color: point.color) }
            }
        }
        .task(id: point?.photoIDs) { await loadPhotos(point?.photoIDs ?? []) }
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty, !isLoading else { return }
            isLoading = true
            Task {
                defer {
                    isLoading = false
                    selectedPhotos = []
                }
                await savePhotos(items)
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
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(point.savedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                if let displayedPhotoID, point.photoIDs.contains(displayedPhotoID) {
                    Button("移除当前照片", systemImage: "photo.badge.minus") {
                        Task {
                            await store.change {
                                try $0.editFootprint(id) { $0.photoIDs.removeAll { $0 == displayedPhotoID } }
                            }
                        }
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

    private func photoGallery(_ ids: [UUID]) -> some View {
        TabView(selection: $displayedPhotoID) {
            ForEach(ids.indices, id: \.self) { index in
                let photoID = ids[index]
                Group {
                    if let photo = photos[photoID] {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFit()
                            .clipShape(.rect(cornerRadius: 12))
                    } else {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, ids.count > 1 ? 24 : 0)
                .accessibilityLabel("足迹照片，第 \(index + 1) 张，共 \(ids.count) 张")
                .tag(Optional(photoID))
            }
        }
        .tabViewStyle(.page(indexDisplayMode: ids.count > 1 ? .always : .never))
        .frame(height: 310)
    }

    private func actions(for point: Footprint) -> some View {
        let remaining = Footprint.maximumPhotoCount - point.photoIDs.count
        return VStack(spacing: 0) {
            if remaining > 0 {
                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: remaining,
                             selectionBehavior: .ordered, matching: .images) {
                    detailLabel(isLoading ? "读取照片…" : "添加照片", symbol: "photo")
                }
                .buttonStyle(.plain)
                .disabled(isLoading || store.isWriting)
                Divider()
            }
            Button {
                note = point.note
                editing = true
                detent = .large
                noteFocused = true
            } label: {
                detailLabel(point.note.isEmpty ? "添加文字" : "编辑文字", symbol: "textformat")
            }
            .buttonStyle(.plain)
            .disabled(isLoading || store.isWriting)
        }
    }

    private func colorButton(for point: Footprint) -> some View {
        Button {
            editingColor = true
        } label: {
            detailLabel("标记颜色", symbol: "tag", color: Color(uiColor: (point.color ?? .mint).uiColor))
        }
        .buttonStyle(.plain)
        .disabled(isLoading || store.isWriting)
    }

    private func detailLabel(_ title: String, symbol: String, color: Color? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 24)
            Text(title)
            Spacer()
            if let color {
                RoundedRectangle(cornerRadius: 6).fill(color).frame(width: 24, height: 24)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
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
        detent = point.map { $0.note.isEmpty && $0.photoIDs.isEmpty ? .height(306) : .large } ?? .height(306)
    }

    private func loadPhotos(_ ids: [UUID]) async {
        if !ids.contains(where: { $0 == displayedPhotoID }) {
            displayedPhotoID = ids.first
        }
        photos = photos.filter { ids.contains($0.key) }
        for photoID in ids where photos[photoID] == nil {
            do {
                let data = try await store.readFootprintPhoto(photoID)
                try Task.checkCancellation()
                guard let image = UIImage(data: data) else { throw FootprintImageError.unreadable }
                photos[photoID] = image
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { store.report(error) }
            }
        }
    }

    private func savePhotos(_ items: [PhotosPickerItem]) async {
        do {
            var batch: [FootprintPhoto] = []
            for item in items {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw FootprintImageError.unreadable
                }
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try FootprintPhotoJPEG.make(from: data)
                }.value
                batch.append(FootprintPhoto(data: jpeg))
            }
            if await store.change(footprintPhotos: batch, {
                try $0.editFootprint(id) { $0.photoIDs.append(contentsOf: batch.map(\.id)) }
            }) {
                displayedPhotoID = batch.first?.id
                detent = .large
            }
        } catch {
            store.report(error)
        }
    }
}

private struct FootprintColorEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let id: UUID
    let color: FootprintColor?

    private struct Swatch: Identifiable {
        let name: String
        let color: FootprintColor
        var id: String { name }

        init(_ name: String, color: FootprintColor) {
            self.name = name
            self.color = color
        }

        init(_ name: String, rgb: UInt32) {
            self.init(name, color: FootprintColor(
                red: UInt8(truncatingIfNeeded: rgb >> 16),
                green: UInt8(truncatingIfNeeded: rgb >> 8),
                blue: UInt8(truncatingIfNeeded: rgb)
            ))
        }
    }

    private static let palette: [Swatch] = {
        let neutrals: [Swatch] = [
            Swatch("薄荷绿", color: .mint),
            Swatch("白色", rgb: 0xFFFFFF),
            Swatch("浅灰", rgb: 0xD1D5DB),
            Swatch("灰色", rgb: 0x9CA3AF),
            Swatch("深灰", rgb: 0x6B7280),
            Swatch("炭灰", rgb: 0x374151),
            Swatch("黑色", rgb: 0x000000)
        ]
        let hues = ["红", "橙", "黄", "绿", "青", "蓝", "紫"]
        let shades: [(String, [UInt32])] = [
            ("浅", [0xFECACA, 0xFED7AA, 0xFEF08A, 0xBBF7D0, 0x99F6E4, 0xBFDBFE, 0xE9D5FF]),
            ("柔", [0xFDA4AF, 0xFDBA74, 0xFDE047, 0x86EFAC, 0x5EEAD4, 0x93C5FD, 0xD8B4FE]),
            ("亮", [0xFB7185, 0xFB923C, 0xFACC15, 0x4ADE80, 0x22D3EE, 0x60A5FA, 0xC084FC]),
            ("纯", [0xF43F5E, 0xF97316, 0xEAB308, 0x22C55E, 0x06B6D4, 0x3B82F6, 0xA855F7]),
            ("深", [0xBE123C, 0xC2410C, 0xA16207, 0x15803D, 0x0E7490, 0x1D4ED8, 0x7E22CE])
        ]
        return neutrals + shades.flatMap { shade, values in
            zip(hues, values).map { hue, rgb in Swatch(shade + hue, rgb: rgb) }
        }
    }()

    private var swatches: [Swatch] {
        guard let color, !Self.palette.contains(where: { $0.color == color }) else { return Self.palette }
        return Self.palette + [Swatch("当前颜色", color: color)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(swatches) { swatch in
                    colorButton(swatch)
                }
            }
            .padding(16)
        }
        .background(SpaceStyle.homeSurface)
        .navigationTitle("标记颜色")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
                    .disabled(store.isWriting)
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(EditFeedback())
    }

    private func colorButton(_ swatch: Swatch) -> some View {
        let isSelected = (color ?? .mint) == swatch.color
        return Button {
            if isSelected {
                dismiss()
            } else {
                Task {
                    if await store.change({
                        try $0.editFootprint(id) { $0.color = swatch.color == .mint ? nil : swatch.color }
                    }) {
                        dismiss()
                    }
                }
            }
        } label: {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(uiColor: swatch.color.uiColor))
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.22))
                }
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.75))
                            .font(.system(size: 20, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: 44)
        }
        .buttonStyle(.plain)
        .disabled(store.isWriting)
        .accessibilityLabel(swatch.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
