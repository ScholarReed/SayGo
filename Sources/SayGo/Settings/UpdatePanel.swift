import SayGoLink
import SwiftUI

struct UpdatePanel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @Bindable var updates: Updates
    let t: Words
    private var c: Palette { Palette(scheme) }

    init(updates: Updates, t: Words) {
        self.updates = updates
        self.t = t
    }

    private func setting(_ label: String, selection: Binding<Bool>) -> some View {
        HStack(spacing: Grid.compact) {
            Text(t(label)).font(type.label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Grid.small)
            Toggle(t(label), isOn: selection).labelsHidden().toggleStyle(.switch)
        }
        .padding(.horizontal, Grid.row).frame(minHeight: 54)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Logo(size: 64)
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("SayGo")).font(type.section)
                    Text("v\(MCP.version)" + (updates.installedBuild.isEmpty ? "" : " (\(updates.installedBuild))"))
                        .font(type.detail).foregroundStyle(c.hint)
                }
                Spacer()
                if updates.checking { ProgressView().controlSize(.small) }
                Button(t(updates.checking ? "正在检查更新…" : "检查更新…")) {
                    updates.check()
                }.buttonStyle(BrandButton(.primary)).disabled(updates.checking || updates.source == nil)
            }
            GroupSurface {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("更新来源")).font(type.label)
                        Text(updates.sourceName ?? t("此构建没有内嵌更新地址。"))
                            .font(type.detail).foregroundStyle(c.hint).lineLimit(1).textSelection(.enabled)
                            .help(updates.source?.absoluteString ?? "")
                    }
                    if let message = updates.feedback { Text(t(message)).font(type.detail).foregroundStyle(c.accent) }
                    if let version = updates.available { Text(t("发现新版本") + " " + version).font(type.button) }
                    if let stamp = updates.lastCheck {
                        Text(t("上次检查") + " " + stamp.formatted(date: .abbreviated, time: .shortened))
                            .font(type.caption).foregroundStyle(c.hint)
                    }
                }.padding(16)
                Line()
                setting("每天自动检查更新", selection: Binding(get: { updates.automatic }, set: { updates.setAutomatic($0) }))
                Line()
                setting("自动下载并在退出时安装", selection: Binding(get: { updates.download }, set: { updates.setDownload($0) }))
                    .disabled(!updates.automatic)
            }
            Text(t("从 GitHub 发布页获取新版本，安装前会验证发布签名。"))
                .font(type.detail).foregroundStyle(c.hint).fixedSize(horizontal: false, vertical: true)
            CiyoCard(t: t).padding(.top, 8)
        }
    }
}

/// 作者的另一款应用。只在关于页出现一次，点了才打开网页。
struct CiyoCard: View {
    let t: Words
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @Environment(\.openURL) private var openURL
    static func site(english: Bool) -> URL {
        URL(string: "https://ciyo.dewpage.com/" + (english ? "en/" : "") + "?utm_source=saygo&utm_medium=app")!
    }
    var body: some View {
        let c = Palette(scheme)
        GroupSurface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Artwork(name: "ciyo").frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.ink.opacity(0.08)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("词悠 Ciyo")).font(type.label).lineLimit(1)
                        Text(t("作者的另一款应用")).font(type.caption).foregroundStyle(c.hint).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Button(t("了解词悠")) { openURL(Self.site(english: t.english)) }
                        .buttonStyle(BrandButton()).fixedSize().help("ciyo.dewpage.com")
                }
                Text(t("背单词、精读、看视频学英语，还有 AI 口语陪练。想把英语也说出口，可以试试。"))
                    .font(type.detail).foregroundStyle(c.hint).fixedSize(horizontal: false, vertical: true)
            }.padding(16)
        }
        .accessibilityElement(children: .contain)
    }
}
