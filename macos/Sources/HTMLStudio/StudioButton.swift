import SwiftUI

struct StudioDivider: View {
    var body: some View {
        Divider().frame(height: 18).padding(.horizontal, 4)
    }
}

struct StudioButton: View {
    let title: String
    let icon: String
    let iconOnly: Bool
    let selected: Bool
    let primary: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, icon: String, iconOnly: Bool = false, selected: Bool = false,
         primary: Bool = false, help: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.iconOnly = iconOnly
        self.selected = selected
        self.primary = primary
        self.help = help ?? title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).frame(width: 16)
                if !iconOnly { Text(title) }
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, iconOnly ? 7 : 9)
            .frame(height: 30)
            .fixedSize()
            .foregroundStyle(primary ? Color.white : (selected ? Color.accentColor : Color.primary))
            .background(background, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(help)
    }

    private var background: Color {
        if primary { return Color.accentColor.opacity(hovering ? 0.85 : 1) }
        if selected { return Color.accentColor.opacity(hovering ? 0.22 : 0.14) }
        return Color.primary.opacity(hovering && enabled ? 0.08 : 0)
    }
}

struct PreviewHeading: View {
    @ObservedObject var controller: DesignEditorController
    @Binding var isEditable: Bool

    var body: some View {
        HStack(spacing: 8) {
            Label(isEditable ? "可视化编辑" : "交互预览", systemImage: isEditable ? "square.and.pencil" : "eye")
                .fontWeight(.medium).fixedSize()
            Spacer(minLength: 0)
            if isEditable && controller.statusText != "可直接编辑页面内容" && controller.statusText != "荧光笔已关闭" {
                ViewThatFits(in: .horizontal) {
                    Text(controller.statusText).fixedSize()
                    Image(systemName: "info.circle")
                }
                .foregroundStyle(.secondary)
                .help(controller.statusText)
                .layoutPriority(-1)
            }
            Toggle("直接编辑", isOn: $isEditable)
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
                .help("关闭直接编辑后可预览链接和页面交互")
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
