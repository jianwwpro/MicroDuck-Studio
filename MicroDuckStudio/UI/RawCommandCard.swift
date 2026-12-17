import SwiftUI

/// 折叠的「原始 JSON 指令」入口：页面默认不展开，避免调试控件占用视觉空间。
struct RawCommandCard: View {
    @EnvironmentObject var client: StudioClient
    let title: String
    let hint: String
    let buttonTitle: String
    @Binding var text: String
    let run: (JSONValue) async -> CommandResult

    @State private var expanded = false
    @State private var busy = false
    @State private var result: CommandResult?

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 88)
                    .padding(6)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                ActionButton(title: buttonTitle, systemImage: "paperplane.fill", tint: .indigo,
                             prominent: true, busy: busy) {
                    guard !busy else { return }
                    let parsed = JSONValue.parse(text)
                    guard parsed.objectValue != nil else {
                        result = .failure(L("请输入有效的 JSON 对象"))
                        return
                    }
                    busy = true
                    Task {
                        let res = await run(parsed)
                        busy = false
                        result = res
                        client.notifyResult(res)
                    }
                }
                if let result {
                    if result.ok {
                        Banner(kind: .ok, text: L("已发送"))
                    } else {
                        Banner(kind: .error, text: result.message)
                    }
                    RawJSONDisclosure(title: L("回执"), value: result.raw)
                }
            }
            .padding(.top, 8)
        } label: {
            Label(title, systemImage: "curlybraces")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
