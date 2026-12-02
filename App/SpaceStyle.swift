import SwiftUI

enum SpaceStyle {
    static let accent = Color(red: 0.51, green: 0.80, blue: 0.73)
    static let homeAccent = Color(red: 0.62, green: 0.89, blue: 0.83)
    static let homeSurface = Color(red: 0.067, green: 0.082, blue: 0.086)
    static let separator = Color.white.opacity(0.16)
    static let secondary = Color(uiColor: .secondaryLabel)
    static let contentWidth: CGFloat = 640
}

struct HomeSectionHeader<Action: View>: View {
    let title: String
    @ViewBuilder var action: () -> Action

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            action().fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 44)
    }
}

struct HomeActionLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Image(systemName: symbol)
                .imageScale(.small)
                .accessibilityHidden(true)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct SectionRule: View {
    var body: some View {
        Rectangle()
            .fill(SpaceStyle.separator)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

struct SectionLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct EditActions: ToolbarContent {
    @Environment(\.dismiss) private var dismiss

    let canSave: Bool
    let save: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("取消") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("保存", action: save)
                .fontWeight(.semibold)
                .disabled(!canSave)
        }
    }
}

struct ReminderFields: View {
    @Binding var date: Date?
    var suggested: Date

    var body: some View {
        Toggle("提醒我", isOn: Binding(
            get: { date != nil },
            set: { date = $0 ? max(suggested, .now.addingTimeInterval(120)) : nil }
        ))
        if date != nil {
            DatePicker("提醒时间", selection: Binding(
                get: { date ?? suggested },
                set: { date = $0 }
            ))
            if let date, date <= .now {
                Text("请为提醒选一个将来的时间。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ConfirmDelete: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let action: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: $isPresented, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: action)
            Button("取消", role: .cancel) {}
        }
    }
}
