import SwiftUI

// MARK: - 布局基元

struct StudioCard<Content: View>: View {
    var title: String? = nil
    var systemImage: String? = nil
    var trailing: AnyView? = nil
    @ViewBuilder var content: () -> Content

    init(_ title: String? = nil, systemImage: String? = nil, trailing: AnyView? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack(alignment: .center, spacing: 8) {
                    if let title {
                        if let systemImage {
                            Image(systemName: systemImage)
                                .foregroundStyle(.tint)
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Spacer(minLength: 4)
                    if let trailing { trailing }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.05)))
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 20, weight: .bold))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var systemImage: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.caption2.weight(.semibold)) }
            Text(text).font(.caption.weight(.semibold)).lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .foregroundStyle(color)
        .background(color.opacity(0.13), in: Capsule())
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 9
    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var systemImage: String? = nil
    var tint: Color = .secondary
    var monospaced: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 18)
            }
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .system(.subheadline, design: .monospaced) : .subheadline)
                .fontWeight(.medium)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
    }
}

struct TelemetryTile: View {
    let title: String
    let value: String
    var detail: String? = nil
    var systemImage: String = "circle"
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.caption.weight(.semibold)).foregroundStyle(tint)
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value).font(.system(size: 21, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            if let detail, !detail.isEmpty {
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct Banner: View {
    enum Kind { case info, ok, warn, error
        var color: Color {
            switch self {
            case .info: return .blue
            case .ok: return .green
            case .warn: return .orange
            case .error: return .red
            }
        }
        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .ok: return "checkmark.circle.fill"
            case .warn: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }
    }
    let kind: Kind
    let text: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: kind.symbol).foregroundStyle(kind.color).font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.subheadline.weight(.medium))
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct EmptyHint: View {
    let text: String
    var systemImage: String = "tray"
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage).font(.system(size: 26)).foregroundStyle(.tertiary)
            Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }
}

struct RawJSONDisclosure: View {
    let title: String
    let value: JSONValue?
    @State private var expanded = false

    var body: some View {
        if let value, !value.isNull {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    HStack {
                        Image(systemName: "curlybraces").font(.caption)
                        Text(title).font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded {
                    Text(value.prettyDescription)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
}

struct JSONFieldsView: View {
    let object: [String: JSONValue]
    var title: String? = nil

    private var sortedKeys: [String] { object.keys.sorted() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.subheadline.weight(.semibold)) }
            if object.isEmpty {
                Text(L("没有数据")).font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(sortedKeys, id: \.self) { key in
                    if let value = object[key] {
                        JSONValueRow(key: key, value: value)
                    }
                }
            }
        }
    }
}

struct JSONValueRow: View {
    let key: String
    let value: JSONValue

    private var display: String {
        switch value {
        case .null: return "—"
        case .bool(let b): return b ? L("是") : L("否")
        case .number(let n): return Format.number(n, digits: 2)
        case .string(let s): return s
        case .array, .object: return value.encodedString()
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key).font(.caption).foregroundStyle(.secondary).frame(minWidth: 88, alignment: .leading)
            Spacer(minLength: 4)
            Text(display)
                .font(.system(.caption, design: value.isComposite ? .monospaced : .default))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
        if value.isComposite {
            Divider()
        }
    }
}

private extension JSONValue {
    var isComposite: Bool {
        switch self {
        case .array, .object: return true
        default: return false
        }
    }
}

struct LoadingOverlay: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.thinMaterial, in: Capsule())
    }
}

// MARK: - 按钮样式

struct PrimaryActionButtonStyle: ButtonStyle {
    var color: Color = .accentColor
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 42)
            .foregroundStyle(.white)
            .background(color.opacity(configuration.isPressed ? 0.75 : 1),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SoftActionButtonStyle: ButtonStyle {
    var tint: Color = .accentColor
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .foregroundStyle(tint)
            .background(tint.opacity(configuration.isPressed ? 0.20 : 0.12),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - 通用动作按钮

struct ActionButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .accentColor
    var prominent: Bool = false
    var busy: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if busy { ProgressView().controlSize(.small).tint(prominent ? .white : tint) }
                else if let systemImage { Image(systemName: systemImage).font(.caption.weight(.semibold)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(prominent ? AnyButtonStyle(PrimaryActionButtonStyle(color: tint)) : AnyButtonStyle(SoftActionButtonStyle(tint: tint)))
        .disabled(disabled || busy)
        .opacity(disabled ? 0.45 : 1)
    }
}

/// 用于在两种 ButtonStyle 之间切换的类型擦除。
struct AnyButtonStyle: ButtonStyle {
    private let makeBodyClosure: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) {
        makeBodyClosure = { AnyView(style.makeBody(configuration: $0)) }
    }
    func makeBody(configuration: Configuration) -> some View {
        makeBodyClosure(configuration)
    }
}

// MARK: - 急停按钮（顶栏）

struct EStopToolbarButton: View {
    @EnvironmentObject var client: StudioClient
    @State private var busy = false

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            Task {
                let result = await client.relax()
                busy = false
                client.notifyResult(result, success: L("已发送卸力"))
            }
        } label: {
            HStack(spacing: 5) {
                if busy { ProgressView().controlSize(.mini).tint(.white) }
                else {
                    Image(systemName: client.state?.estopConfirmed == true ? "checkmark.shield.fill" : "bolt.slash.fill")
                        .font(.caption.weight(.bold))
                }
                Text(client.state?.estopConfirmed == true ? L("已卸力") : L("卸力"))
                    .font(.caption.weight(.bold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(color, in: Capsule())
        }
        .disabled(client.connection != .open || busy)
        .opacity(client.connection == .open ? 1 : 0.5)
        .accessibilityLabel(L("急停：让全部舵机卸力"))
    }

    private var color: Color {
        if client.connection != .open { return .gray }
        if client.state?.estopConfirmed == true { return .green }
        return .red
    }
}

// MARK: - 提示 / 错误

struct InlineMessage: View {
    let text: String?
    var isError: Bool = true
    var body: some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.footnote)
                .foregroundStyle(isError ? .red : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background((isError ? Color.red : Color.secondary).opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 10))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 简易表单

struct LabeledTextField: View {
    let label: String
    @Binding var text: String
    var placeholder: String = ""
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Group {
                if secure { SecureField(placeholder, text: $text) }
                else { TextField(placeholder, text: $text) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct ConfirmDeleteButton: View {
    let title: String
    let message: String
    let action: () -> Void
    @State private var asking = false

    var body: some View {
        Button(role: .destructive) { asking = true } label: { Text(title) }
            .confirmationDialog(title, isPresented: $asking, titleVisibility: .visible) {
                Button(title, role: .destructive) { action() }
                Button(L("取消"), role: .cancel) {}
            } message: {
                Text(message)
            }
    }
}

// MARK: - 顶栏 / 连接提示 / 导航行

struct ConnectionStrip: View {
    @EnvironmentObject var client: StudioClient

    var body: some View {
        if client.connection != .open {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(.white)
                    .opacity(client.connection == .checking || client.connection == .connecting ? 1 : 0)
                Image(systemName: "wifi.exclamationmark").font(.caption.weight(.bold))
                Text(client.lastError ?? client.connection.label)
                    .font(.caption.weight(.medium)).lineLimit(2)
                Spacer(minLength: 4)
                Button(L("重连")) {
                    Task { await client.connectToServer() }
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.white.opacity(0.18), in: Capsule())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.orange.opacity(0.92))
        }
    }
}

struct ConnectionBadge: View {
    @EnvironmentObject var client: StudioClient

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(client.connection.color).frame(width: 7, height: 7)
            Text(client.connection.isOpen ? L("在线") : client.connection.label)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel(L("连接状态：%@", String(describing: client.connection.label)))
    }
}

private struct StudioScreenModifier: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        ConnectionBadge()
                        EStopToolbarButton()
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                ConnectionStrip()
            }
    }
}

extension View {
    /// 官方 Studio 每个页面都有的顶栏：标题、连接状态、右上角「卸力」。
    func studioScreen(_ title: String) -> some View {
        modifier(StudioScreenModifier(title: title))
    }
}

struct NavRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = .accentColor
    var badge: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if let badge, !badge.isEmpty {
                Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct NavLinkRow<Destination: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = .accentColor
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            NavRow(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

struct ToastBanner: View {
    let text: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.subheadline)
            Text(text).font(.footnote.weight(.medium)).lineLimit(3).multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).padding(4)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .padding(.horizontal, 16)
    }
}

/// 空状态页面常用的居中进度。
struct CenteredProgress: View {
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}
