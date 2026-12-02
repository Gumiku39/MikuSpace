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
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                heading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                action().fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                heading
                action()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
    }

    private var heading: some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

struct HomeActionLabel: View {
    let title: String
    let symbol: String
    var rotation = Angle.zero

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Image(systemName: symbol)
                .imageScale(.small)
                .rotationEffect(rotation)
                .accessibilityHidden(true)
        }
    }
}

struct HomeActionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(prominent ? Color.black : Color.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(prominent ? SpaceStyle.homeAccent : SpaceStyle.homeSurface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(prominent ? 0 : 0.13))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.76 : 1) : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .frame(minWidth: 44, minHeight: 44)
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
            HomeActionLabel(title: title, symbol: "chevron.right")
        }
        .buttonStyle(HomeActionButtonStyle())
        .frame(maxWidth: .infinity, alignment: .trailing)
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
