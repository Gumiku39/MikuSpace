import SwiftUI

struct CategoryList: View {
    @Environment(SpaceStore.self) private var store
    @State private var editing: SpendingCategory?
    @State private var addsCategory = false

    var body: some View {
        List {
            ForEach(TransactionKind.allCases) { kind in
                Section(kind.title) {
                    let categories = store.data.categories.filter { $0.kind == kind }
                    if categories.isEmpty { Text("暂无分类").foregroundStyle(.secondary) }
                    ForEach(categories) { category in
                        SectionLink(title: category.name) { editing = category }
                    }
                }
            }
        }
        .navigationTitle("消费分类")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新增分类", systemImage: "plus") { addsCategory = true }
            }
        }
        .sheet(item: $editing) { category in
            NavigationStack { CategoryEditor(category: category) }
        }
        .sheet(isPresented: $addsCategory) {
            NavigationStack { CategoryEditor() }
        }
        .modifier(SpaceSheet())
    }
}

struct CategoryEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SpendingCategory
    @State private var deletes = false
    let original: SpendingCategory?

    init(category: SpendingCategory? = nil) {
        original = category
        _draft = State(initialValue: category ?? SpendingCategory(name: "", kind: .expense))
    }

    var body: some View {
        Form {
            TextField("分类名称", text: $draft.name)
            if original == nil {
                Picker("类型", selection: $draft.kind) {
                    ForEach(TransactionKind.allCases) { kind in Text(kind.title).tag(kind) }
                }
            }
            if original != nil {
                Button("删除分类", role: .destructive) { deletes = true }
                    .disabled(store.isWriting)
            }
        }
        .navigationTitle(original == nil ? "新建分类" : "编辑分类")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: SpaceData.validTitle(draft.name) && !store.isWriting) {
                Task {
                    var category = draft
                    category.name = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if await store.change({ $0.categories.upsert(category) }) { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(ConfirmDelete(isPresented: $deletes, title: "删除这个分类？") {
            Task {
                if await store.change({ try $0.removeCategory(draft.id) }) { dismiss() }
            }
        })
        .modifier(EditFeedback())
    }
}
