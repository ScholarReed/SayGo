#if DEBUG
    import XCTest
    import SwiftUI
    import SayGoCore
    import SayGoLink
    @testable import SayGo

    private struct Scenario {
        let id: String
        let page: String
        let title: String
        let verify: String
        let localized: Bool
        init(_ id: String, _ page: String, _ title: String, _ verify: String, more: Bool = false) {
            self.id = id
            self.page = page
            self.title = title
            self.verify = verify
            localized = more
        }
        static let all = [
            Scenario("builtin", "监听台", "默认离线组合", "验证无密钥时的两项本机选择和仅记录模式。", more: true),
            Scenario("receipt", "监听台", "上次结果", "核对回执图标、状态与主按钮的层级。", more: true),
            Scenario("voiceChoices", "选择面板", "语音模型", "按服务名称或模型筛选，当前选项靠前。", more: true),
            Scenario("judgeChoices", "选择面板", "指令模型", "混合本机与云端服务，当前值有勾选。", more: true),
            Scenario("handoffChoices", "选择面板", "交接方式", "三种方式在同一层展示后果。", more: true),
            Scenario("policyChoices", "选择面板", "本机访问策略", "直接提交与逐项确认都有后果说明。", more: true),
            Scenario("deviceChoices", "选择面板", "选择输入设备", "保留断开设备的状态和切换入口。", more: true),
            Scenario("langChoices", "选择面板", "语音识别语言", "系统名称、原生名称和代码可搜索。", more: true),
            Scenario("appleChoices", "选择面板", "系统语言", "可用的系统语言包含地区。", more: true),
            Scenario("searchChoices", "选择面板", "搜索模型", "输入服务和模型关键词后只剩匹配项。", more: true),
            Scenario("noChoices", "选择面板", "暂无候选服务", "保留配置服务的入口。"),
            Scenario("resourceChoices", "选择面板", "实时识别资源", "计费方式与版本同时显示。", more: true),
            Scenario("discoveryChoices", "选择面板", "发现与检测", "三种服务管理操作。", more: true),
            Scenario("cancelChoices", "选择面板", "取消全部检测", "检测中保留取消操作，其余入口禁用。"),
            Scenario("otherChoices", "选择面板", "对比模型", "仅显示可作为对照的服务。", more: true),
            Scenario("reuseChoices", "选择面板", "复用密钥", "仅列出适用服务名称和模型。"),
            Scenario("blockedVoice", "监听台", "Skydive 正在执行", "保留监听与回执入口。", more: true),
            Scenario("voiceConflict", "监听台", "语音模式冲突", "切换到文字的恢复提示。"),
            Scenario("localQueue", "监听台", "本机排队超时", "单独显示队列提示。"),
            Scenario("inspect_draft", "偏好设置", "检查交接 · 已有草稿", "只读检查已有文字，保留原稿并给出处理提示。", more: true),
            Scenario("inspect_focus", "偏好设置", "检查交接 · 待聚焦", "区分文字框未聚焦和任务忙碌。", more: true),
            Scenario("inspect_ready", "偏好设置", "检查交接 · 可交接", "显示此次检查时间，任务开始后隐藏上次状态。", more: true),
            Scenario("inspect_busy", "偏好设置", "检查交接 · 正在执行", "给出真实占用状态。"),
            Scenario("inspect_voice", "偏好设置", "检查交接 · 语音会话", "提示切到文字输入。"),
            Scenario("inspect_onDemand", "偏好设置", "检查交接 · 按需唤醒", "检查时保持 Skydive 原状。"),
            Scenario("working", "监听台", "正在操作电脑", "首页直接显示当前步骤和停止入口。", more: true),
            Scenario("finished", "监听台", "任务完成", "首页显示答复，可进入任务查看过程。", more: true),
            Scenario("recent", "电脑任务", "任务列表", "语音、工具和手动任务在同一处查看。", more: true),
            Scenario("noTasks", "电脑任务", "还没有任务", "第一次使用时的引导。", more: true),
            Scenario("noMatch", "电脑任务", "没有匹配", "保留清除筛选入口。"),
            Scenario("history", "最近记录", "语音记录", "数量、筛选、置信度和用时都来自本次会话。", more: true),
            Scenario("talk", "最近记录", "被忽略的闲聊", "说明为什么没有执行，可带入测试。", more: true),
            Scenario("noHistory", "最近记录", "还没有记录", "说明从哪里开始。", more: true),
            Scenario("historyChoices", "选择面板", "记录过滤", "结果图标和记录保持一致。"),
            Scenario("retry", "最近记录", "可重试的失败", "尚未写入时给出编辑后重试。", more: true),
            Scenario("stepsOnly", "电脑任务", "未打开实时画面", "步骤照常记录，画面区给出打开入口。", more: true),
            Scenario("composer", "任务面板", "新建任务", "独立面板，不推动列表。", more: true),
            Scenario("composerError", "任务面板", "内容不合格", "错误占用预留位置。"),
            Scenario("guideDrag", "授权浮窗", "拖进列表", "贴在系统设置窗口上，直接拖动授权。", more: true),
            Scenario("guideSwitch", "授权浮窗", "打开开关", "麦克风列表不接收拖放，提示拨开关。", more: true),
            Scenario("link", "偏好设置", "AI 工具接入", "访问方式、实时画面、交接检查和客户端配置。", more: true),
            Scenario("linkFault", "偏好设置", "本机服务异常", "原位显示原因和重试。"),
            Scenario("emptyServices", "模型与服务", "只有内置模型", "其余服务收进添加区。"),
            Scenario("filtered", "模型与服务", "没有匹配的服务", "保留清除筛选入口。"),
            Scenario("lockedModels", "模型与服务", "监听时锁定", "在固定的说明行里给出原因和停止入口。"),
            Scenario("notSent", "监听台", "自动发送保留为草稿", "明确区分原文已写入与已经提交，提供核对提示。", more: true),
            Scenario("ready", "监听台", "权限已就绪", "主尺寸的待机布局、模型入口和开始按钮。", more: true),
            Scenario("home", "监听台", "待机与权限", "检查语音服务、切换模型和授权入口。", more: true),
            Scenario("live", "监听台", "转写与近期结果", "注入音量和转写片段，检查波形与停止按钮。", more: true),
            Scenario("cold", "监听台", "首次打开", "隔离服务映射，检查内置模型和授权入口。"),
            Scenario("pause", "监听台", "其他应用占用麦克风", "检查恢复条件和停止入口。"),
            Scenario("waiting", "监听台", "监听等待", "用静音帧检查监听状态。"),
            Scenario("thinking", "监听台", "判断中", "检查较长的语音原文与等待状态。"),
            Scenario("handoff", "监听台", "交接中", "检查自动发送状态。"),
            Scenario("offline", "监听台", "连接中断", "注入断网错误，保留重新开启入口。"),
            Scenario("recovered", "监听台", "服务缺失时恢复", "模拟凭据不可用，检查本机组合、提示及仅记录。", more: true),
            Scenario("starting", "监听台", "连接准备中", "检查准备状态的停止入口与音量线。"),
            Scenario("judges", "模型与服务", "指令模型库", "检查本机模型、服务标识与兼容服务。", more: true),
            Scenario("discovering", "模型与服务", "发现模型中", "检查真实计数与取消入口。"),
            Scenario("localSpeech", "服务编辑", "内置模型与下载", "核对内置模型、导入下载和语言菜单。", more: true),
            Scenario("localServer", "服务编辑", "本机服务配置", "检查 Ollama 地址和可选凭据。"),
            Scenario("apple", "服务编辑", "系统语音语言", "检查本机语言选择。"),
            Scenario("discard", "服务编辑", "放弃编辑", "保留返回入口。"),
            Scenario("modelSearch", "服务编辑", "模型列表", "检查大量模型的滚动搜索窗口。", more: true),
            Scenario("noModel", "服务编辑", "无匹配模型", "检查清除筛选入口。"),
            Scenario("services", "模型与服务", "连接结果", "显示三项检测延迟和模型切换入口。", more: true),
            Scenario("checking", "模型与服务", "检测中", "三项检测可分别取消，保留全部取消入口。"),
            Scenario("errors", "模型与服务", "无权限、限流与超时", "按服务显示三种不同的恢复提示。", more: true),
            Scenario("speech", "服务编辑", "火山语音", "选择已开通的按时长资源，查看密钥提示。", more: true),
            Scenario("deep", "服务编辑", "DeepSeek", "检查地址、密钥文件与模型选择。", more: true),
            Scenario("gpt", "服务编辑", "GPT 接入", "核对请求协议、地址和刷新入口。", more: true),
            Scenario("validation", "服务编辑", "地址校验", "保留输入，并在表单内列出地址要求。"),
            Scenario("saving", "服务编辑", "保存中", "保存时禁用重复提交。"),
            Scenario("fetch", "服务编辑", "刷新模型中", "显示进度及取消入口。"),
            Scenario("loaded", "服务编辑", "文件导入", "只展示读取状态，隐藏密钥。"),
            Scenario("tested", "服务编辑", "连接成功", "检查延迟与保存操作。"),
            Scenario("delete", "服务编辑", "移除密钥确认", "明确移除范围并保留返回操作。"),
            Scenario("lab", "指令测试", "输入或导入", "试用指令和闲聊两种输入方式。", more: true),
            Scenario("audio", "指令测试", "音频转写中", "保留取消入口，显示已识别部分。"),
            Scenario("labInvalid", "指令测试", "输入为空", "查看字数要求及重新输入路径。"),
            Scenario("compare", "指令测试", "双模型对比", "展示同一句话的不同判断和置信度。", more: true),
            Scenario("mixed", "指令测试", "部分失败", "核对单项失败时其他结果仍保留。"),
            Scenario("approve", "电脑任务", "本机请求待确认", "核对来源、文本、确认与拒绝。", more: true),
            Scenario("running", "电脑任务", "等待结果", "区分提交和执行阶段并显示取消。"),
            Scenario("watching", "电脑任务", "实时画面与步骤", "执行中显示最新画面，当前步骤高亮。", more: true),
            Scenario("watched", "电脑任务", "完成后的过程", "结束后保留步骤和当时画面。", more: true),
            Scenario("screenDenied", "电脑任务", "缺少屏幕录制权限", "画面区给出授权入口，步骤照常记录。", more: true),
            Scenario("verified", "电脑任务", "前台应用核验", "检查证据和复制回执。", more: true),
            Scenario("uncertain", "电脑任务", "结果待确认", "未收到操作凭证时提示人工核对。"),
            Scenario("cancelled", "电脑任务", "已撤回", "检查取消与未执行的区分。"),
            Scenario("reply", "电脑任务", "收到任务回复", "显示 Skydive 画在屏幕上的答复。", more: true),
            Scenario("refused", "电脑任务", "已有草稿", "保留已有内容并展示异步失败回执。"),
            Scenario("sound", "偏好设置", "声音与识别", "检查长设备名、阈值和交接模式。", more: true),
            Scenario("access", "偏好设置", "权限设置", "麦克风与辅助功能分别授权。", more: true),
            Scenario("settings", "偏好设置", "常驻与外观", "Dock 显示、开机与语音启动开关彼此独立。", more: true),
            Scenario("updates", "偏好设置", "关于与更新", "检查内嵌更新来源、自动更新偏好和推荐卡片。", more: true),
            Scenario("checkingUpdate", "偏好设置", "检查更新中", "显示真实检查状态和禁止重复点击。"),
            Scenario("updateError", "偏好设置", "更新失败", "明确检查签名和网络的恢复方式。"),
            Scenario("updateReady", "偏好设置", "发现新版本", "检查新版本提示和检查时间。"),
            Scenario("latest", "偏好设置", "无可用更新", "成功检测并显示时间。"),
            Scenario("packLoading", "服务编辑", "安装语音模型中", "检查进度和取消。"),
            Scenario("packError", "服务编辑", "本机模型校验失败", "检查重新下载和导入入口。"),
            Scenario("claude", "服务编辑", "原生 Claude 接口", "核对原生接口和刷新入口。"),
            Scenario("compatible", "服务编辑", "自定义语音地址", "检查可选语言和可手动输入的地址。"),
            Scenario("reuse", "服务编辑", "同一来源复用密钥", "仅显示可匹配地址的已配置服务。"),
            Scenario("offlineCompare", "指令测试", "单个可用模型", "对比时提供配置另一服务的入口。"),
            Scenario("permitted", "偏好设置", "已授权与开关", "核对已授权、唤醒词及高阈值状态。"),
            Scenario("taskPreview", "电脑任务", "仅预览回执", "检查本机预览和执行结果的区分。"),
            Scenario("taskDraft", "电脑任务", "草稿回读", "核对草稿写入证据及手动提交提示。"),
            Scenario("stopping", "电脑任务", "请求停止中", "停止请求等待核验时禁用重复点击。"),
            Scenario("longOrder", "电脑任务", "长任务待确认", "核对多段指令、来源提示及确认按钮位置。", more: true),
            Scenario("packRemove", "服务编辑", "移除下载的模型", "移除前核对内置模型回退说明。"),
            Scenario("listed", "服务编辑", "保留当前选择", "列表变化时仍显示已选模型及处理建议。"),
            Scenario("autoInstall", "偏好设置", "自动下载并退出安装", "检查两项开关同时打开时的说明。"),
        ]
    }

    private struct SampleDesktop: View {
        let value: String
        private let keys = [
            ["AC", "±", "%", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["", "0", ".", "="],
        ]
        var body: some View {
            ZStack {
                Artwork(name: "dusk").scaleEffect(1.4).frame(width: 1120, height: 700).clipped()
                VStack(alignment: .trailing, spacing: 9) {
                    Text(value).font(.system(size: 50, weight: .light)).foregroundStyle(.white).padding(.horizontal, 8)
                    ForEach(keys, id: \.self) { row in
                        HStack(spacing: 9) {
                            ForEach(row, id: \.self) { key in
                                Text(key).font(.system(size: 23)).foregroundStyle(.white).frame(width: 58, height: 58)
                                    .background(row.last == key ? Color.orange : Color.white.opacity(0.22), in: Circle())
                            }
                        }
                    }
                }.padding(18).padding(.top, 14).background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    final class VisualTests: XCTestCase {
        @MainActor func testScenes() throws {
            let env = ProcessInfo.processInfo.environment
            guard let root = env["SAYGO_SHOTS"] else { return }
            _ = NSApplication.shared
            let folder = URL(fileURLWithPath: root)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let focus = Set((env["SAYGO_SCENES"] ?? "").split(separator: ",").map(String.init))
            var manifest: [[String: Any]] = []
            for scene in Scenario.all where focus.isEmpty || focus.contains(scene.id) {
                var modes = scene.localized ? ["light", "dark", "en", "large"] : ["light", "dark"]
                if ["builtin", "link", "settings", "recent", "localSpeech", "lab"].contains(scene.id) {
                    modes.append("rtl")
                }
                for mode in modes {
                    try autoreleasepool {
                        let entry = try capture(scene, mode: mode, folder: folder)
                        manifest.append(entry)
                    }
                }
            }
            XCTAssertFalse(manifest.isEmpty)
            let file = folder.appending(path: "manifest.json")
            if !focus.isEmpty, FileManager.default.fileExists(atPath: file.path),
                let previous = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]]
            {
                manifest += previous.filter { !focus.contains($0["scene"] as? String ?? "") }
                let order = Scenario.all.map(\.id)
                manifest.sort {
                    (order.firstIndex(of: $0["scene"] as? String ?? "") ?? 0)
                        < (order.firstIndex(of: $1["scene"] as? String ?? "") ?? 0)
                }
            }
            try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: file)
        }

        @MainActor private static func perform(on item: Ticket, picture: Bool, dark: Bool, en: Bool) throws {
            let app = en ? "Calculator" : "计算器"
            let search = en ? "Spotlight" : "聚焦"
            let inputs: [(InputSample.Action, String, String, Int)] = [
                (.key("⌘Space"), search, "", 2400), (.text(app), search, "", 2900), (.key("Return"), search, "", 3300),
                (.down, app, en ? "All Clear" : "全部清除", 4500), (.down, app, "5", 5200), (.down, app, "6", 5700),
                (.down, app, en ? "Add" : "加", 6200),
                (.down, app, "7", 6900), (.down, app, "8", 7400), (.down, app, en ? "Equals" : "等于", 8100),
            ]
            for (index, input) in inputs.enumerated() {
                let step = item.recorder.record(.init(action: input.0, app: input.1, target: input.2, ms: input.3))
                if index == 2 { _ = item.recorder.opened(app, ms: 3600) }
                if picture, index >= 3 {
                    let desktop = NSHostingView(
                        rootView: SampleDesktop(value: ["0", "5", "56", "56", "7", "78", "134"][index - 3]))
                    desktop.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    desktop.frame = NSRect(x: 0, y: 0, width: 1120, height: 700)
                    desktop.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(desktop.bitmapImageRepForCachingDisplay(in: desktop.bounds))
                    desktop.cacheDisplay(in: desktop.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]))
                    item.recorder.attach(frame: item.add((data, 1120, 700)), to: step)
                }
            }
        }

        @MainActor private func capture(
            guide: AccessGuide, scene: Scenario, name: String, dark: Bool, en: Bool, folder: URL
        ) throws -> [String: Any] {
            let content = try XCTUnwrap(guide.contentView)
            // 毛玻璃无法离屏渲染，我垫一层接近系统浮窗的底色。
            let board = NSView(frame: content.frame)
            board.wantsLayer = true
            board.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            board.layer?.backgroundColor = NSColor(white: dark ? 0.17 : 0.95, alpha: 1).cgColor
            content.frame.origin = .zero
            board.addSubview(content)
            board.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(board.bitmapImageRepForCachingDisplay(in: board.bounds))
            board.cacheDisplay(in: board.bounds, to: image)
            let file = folder.appending(path: "\(name).jpg")
            try XCTUnwrap(image.representation(using: .jpeg, properties: [.compressionFactor: 0.91])).write(to: file)
            let size = board.bounds.size
            return [
                "scene": scene.id, "id": name, "page": scene.page, "state": scene.title, "theme": dark ? "深色" : "浅色",
                "locale": en ? "en-US" : "zh-CN", "evidence": "implementation",
                "viewport": "\(Int(size.width)) × \(Int(size.height)) pt / 2×", "after": file.path, "notes": [scene.verify],
                "regions": [
                    [
                        "title": scene.title, "note": scene.verify, "x": 0, "y": 0, "width": image.pixelsWide,
                        "height": image.pixelsHigh,
                    ]
                ],
            ]
        }

        @MainActor private func capture(_ scene: Scenario, mode: String, folder: URL) throws -> [String: Any] {
            let state = Studio()
            let dark = mode == "dark" || mode == "large"
            let en = mode == "en" || mode == "large" || mode == "rtl"
            let zoom = mode == "large"
            let name = scene.id + "-" + mode
            state.initComplete = true
            state.preferences.english = en
            state.preferences.largeText = zoom
            state.preferences.theme = dark ? .dark : .light
            state.preferences.gpt.base = "https://models.example.org/v1"
            state.preferences.gpt.models = ["gpt-6", "gpt-5.6"]
            state.linked = Set([.offlineSpeech, .localIntent, .appleSpeech, .gpt, .deepSeek, .speech])
            state.preferences.judge = .deepSeek
            state.preferences.delivery = .draft
            state.preferences.voice = .speech
            state.hasSkydive = true
            state.accessibility = true
            state.microphone = true
            let directive = en ? "Open the presentation in Downloads." : "打开下载目录里的演示文稿。"
            let social = en ? "Are we still meeting this afternoon?" : "今天下午几点开会？"
            let base = Date(timeIntervalSince1970: 1_797_531_030)
            let outcomes: [Outcome] = [.draft, .skip, .sent, .command, .uncertain, .error]
            for (index, outcome) in outcomes.enumerated() {
                let stamp = base.addingTimeInterval(-Double(index) * 93)
                let message = index == 1 ? social : directive
                let detail = index == 1 ? "判定为日常对话。" : "请在 Skydive 中确认并发送。"
                state.records.append(
                    Entry(
                        time: stamp, text: message, outcome: outcome,
                        detail: detail, model: "DeepSeek Flash", score: 0.96, elapsed: 823))
            }
            var width: CGFloat = mode == "en" || mode == "dark" ? 810 : 940
            var height: CGFloat = mode == "en" ? 618 : 710
            var custom: AnyView?
            let id = scene.id
            switch scene.page {
            case "选择面板":
                let (title, menu): (String, ChoiceList) =
                    switch id {
                    case "voiceChoices": ("语音识别", .engines(studio: state, speech: true))
                    case "handoffChoices": ("交接方式", .delivery(.send, t: state.t))
                    case "policyChoices": ("本机访问", .policy(.confirm, t: state.t))
                    case "historyChoices": ("结果", .history(.sent, t: state.t))
                    case "deviceChoices":
                        (
                            "输入设备",
                            .devices(
                                [
                                    InputDevice(id: "1", name: "MacBook Pro Microphone"),
                                    InputDevice(id: "2", name: "External USB Microphone"),
                                ], selected: "gone", t: state.t)
                        )
                    case "langChoices": ("语音语言", .languages(Profile(.offlineSpeech), t: state.t))
                    case "appleChoices": ("语音语言", .languages(Profile(.appleSpeech), t: state.t))
                    case "noChoices": ("语音识别", ChoiceList(rows: [], footer: "服务设置"))
                    case "resourceChoices": ("实时识别资源", .models(state.preferences.voiceProfile, t: state.t))
                    case "discoveryChoices", "cancelChoices":
                        ("发现与检测", .discovery(locked: id == "cancelChoices", testing: id == "cancelChoices", t: state.t))
                    case "otherChoices": ("对比服务", .services([.gpt, .localIntent], current: .gpt, studio: state))
                    case "reuseChoices": ("复用密钥", .services([.gpt], studio: state))
                    default: ("指令判断", .engines(studio: state, speech: false))
                    }
                custom = AnyView(
                    ChoicePanel(t: state.t, title: title, list: menu, query: id == "searchChoices" ? "GPT 5" : "") { _ in })
            case "监听台":
                switch id {
                case "notSent":
                    state.preferences.delivery = .send
                    state.records[0].outcome = .unsent
                    state.records[0].detail = Outcome.unsentDetail
                    state.banner = Outcome.unsentDetail
                    state.phase = .waiting
                    width = zoom ? 810 : Grid.width
                    height = zoom ? 618 : Grid.height
                case "working", "finished":
                    let request = try TaskInput(
                        .init(
                            name: "voice",
                            arguments: [
                                "instruction": .string(en ? "Work out 56 plus 78 in Calculator." : "用计算器算一下 56 加 78。"),
                                "mode": "send",
                            ],
                            client: "voice"))
                    let item = Ticket(request, created: base.addingTimeInterval(60))
                    item.note(.submitted, "Skydive 已接收文字，等待执行结果。")
                    try Self.perform(on: item, picture: false, dark: dark, en: en)
                    item.finish(.init(.delivered, "指令已提交，请到 Skydive 查看结果。", "submission_observed"))
                    item.live = id == "working"
                    if id == "finished" {
                        item.reply = en ? "The result is 134." : "结果是 134。"
                        item.ending = .init(.completed, "Skydive 报告任务已完成。", "skydive_completed")
                    }
                    state.records.insert(
                        Entry(
                            time: item.created, text: request.instruction, outcome: .sent, model: "DeepSeek Flash",
                            ticket: item.id),
                        at: 0)
                    state.tasks.fixture(id: id, tickets: [item])
                    state.preferences.delivery = .send
                    state.phase = .waiting
                    width = zoom ? 810 : Grid.width
                    height = zoom ? 618 : Grid.height
                case "receipt":
                    state.records[0].outcome = .sent
                    state.preferences.delivery = .send
                    width = zoom ? 810 : 1140
                    height = zoom ? 618 : 720
                case "ready", "builtin":
                    if id == "builtin" {
                        state.useOffline()
                        state.preferences.delivery = .preview
                    }
                    width = zoom ? 860 : Grid.width
                    height = zoom ? 650 : Grid.height
                    state.records.removeAll()
                case "home", "cold":
                    state.microphone = false
                    state.accessibility = false
                    state.records.removeAll()
                    if id == "cold" {
                        state.linked = [.offlineSpeech, .localIntent, .appleSpeech]
                        state.preferences = Preferences()
                        state.preferences.theme = dark ? .dark : .light
                    }
                case "recovered":
                    state.linked.remove(.deepSeek)
                    state.recoverUnavailableSelection()
                    state.records.removeAll()
                case "blockedVoice", "voiceConflict", "localQueue":
                    state.phase = .waiting
                    let fault: HandoffFault = id == "blockedVoice" ? .busy : id == "localQueue" ? .queue : .voice
                    state.banner = fault.rawValue
                    state.records[0].outcome = .error
                    state.records[0].detail = fault.rawValue
                    state.records[0].retryMode = .send
                    state.records[0].retryCommand = directive
                case "starting": state.phase = .starting
                case "pause": state.phase = .paused
                case "waiting": state.phase = .waiting
                case "offline": state.banner = ConnectionError.offline.rawValue
                case "thinking":
                    state.phase = .thinking
                    state.transcript = String(repeating: directive, count: 30)
                case "handoff":
                    state.phase = .delivering
                    state.preferences.delivery = .send
                default:
                    state.phase = .speech
                    state.transcript = directive
                    for i in 0..<48 { state.meter.push(abs(sin(Double(i) * 0.48) * sin(Double(i) * 0.11))) }
                }
            case "模型与服务":
                state.page = .services
                state.checks = [.speech: .ok(860), .deepSeek: .ok(516), .gpt: .ok(1322)]
                if id == "emptyServices" {
                    state.linked = [.offlineSpeech, .localIntent]
                    state.checks = [:]
                    state.useOffline()
                }
                if id == "judges" {
                    state.board = .intent
                    height = zoom ? 1500 : 1010
                }
                if id == "services" { height = zoom ? 1400 : 900 }
                if id == "lockedModels" { state.phase = .waiting }
                if id == "filtered" { state.searchModels = "999999" }
                if id == "discovering" {
                    state.models.busy = true
                    state.models.total = 3
                    state.models.completed = 2
                }
                if ["checking", "errors"].contains(id) {
                    state.board = .intent
                }
                if id == "checking" { state.checks = [.speech: .running, .deepSeek: .running, .gpt: .running] }
                if id == "errors" {
                    state.checks = [
                        .speech: .failed(ConnectionError.denied.rawValue),
                        .deepSeek: .failed(ConnectionError.limit.rawValue), .gpt: .failed(ConnectionError.timeout.rawValue),
                    ]
                }
            case "最近记录":
                state.page = .history
                height = zoom ? 900 : Grid.height
                width = zoom ? 1060 : en || dark ? 900 : Grid.width
                for index in state.records.indices {
                    state.records[index].timing = .init(
                        pause: 800, speech: 110 + index * 20, intent: index == 1 ? 480 : 0, handoff: index == 1 ? nil : 640)
                    state.records[index].score = [0.96, 0.98, 0.94, 0.91, 0.88, 0.93][index]
                }
                if id == "retry" {
                    state.records[0].outcome = .error
                    state.records[0].detail = HandoffFault.draft.rawValue
                    state.records[0].retryCommand = directive
                    state.records[0].retryMode = .send
                }
                if id == "noHistory" { state.records = [] }
                if id == "talk" { state.chosenRecord = state.records[1].id }
            case "指令测试":
                state.page = .lab
                height = zoom ? 960 : 760
                width = zoom ? 1060 : en || dark ? 900 : Grid.width
                state.lab.alternate = .gpt
                if id == "offlineCompare" {
                    state.useOffline()
                    state.linked = [.offlineSpeech, .localIntent]
                    state.lab.compare = true
                }
                if id == "labInvalid" { state.lab.error = ConnectionError.input.rawValue }
                if id == "audio" {
                    state.lab.partial = directive
                    state.lab.work = .transcribing
                }
                if id == "compare" || id == "mixed" {
                    state.lab.compare = true
                    state.lab.text = directive
                    state.lab.trials = [
                        Trial(
                            service: .deepSeek, model: "DeepSeek Flash", verdict: .init(command: true, confidence: 0.96),
                            elapsed: 516, accepted: true),
                        Trial(
                            service: .gpt, model: "GPT-6",
                            verdict: id == "mixed" ? nil : .init(command: true, confidence: 0.93),
                            error: id == "mixed" ? ConnectionError.limit.rawValue : nil, elapsed: 1310,
                            accepted: id != "mixed"),
                    ]
                }
            case "服务编辑":
                let service: Service =
                    switch id {
                    case "localSpeech", "packLoading", "packError", "packRemove": .offlineSpeech
                    case "claude": .claude
                    case "compatible": .customASR
                    case "reuse": .openaiVoice
                    case "localServer": .ollama
                    case "apple": .appleSpeech
                    case "deep": .deepSeek
                    case "speech": .speech
                    default: .gpt
                    }
                let panel = ServiceEditor(state.preferences[service], hasKey: id != "validation")
                switch id {
                case "packLoading":
                    state.models.busy = true
                    state.models.pack = SpeechPack.catalog[1]
                case "packRemove": state.models.removing = SpeechPack.catalog.first(where: { !$0.included })
                case "listed": try panel.refreshCatalog(["model-available"], studio: state)
                case "packError": panel.error = ConnectionError.pack.rawValue
                case "reuse": state.preferences.gpt = Profile(.gpt)
                case "validation":
                    panel.profile.base = "http://example.org"
                    panel.error = ConnectionError.address.rawValue
                case "saving": panel.work = .saving
                case "fetch": panel.work = .loading
                case "loaded": panel.success = "已读取密钥，保存后生效。"
                case "tested": panel.measured = 424
                case "delete": panel.askRemoval = true
                case "discard": panel.confirmDiscard = true
                case "modelSearch", "noModel":
                    panel.profile.models = (1...155).map { "open-weights/model-family-long-name-variant-" + String($0) }
                    panel.profile.model = panel.profile.models[1]
                default: break
                }
                custom =
                    ["modelSearch", "noModel"].contains(id)
                    ? AnyView(
                        ChoicePanel(
                            t: state.t, title: "选择模型", list: .models(panel.profile, t: state.t),
                            query: id == "noModel" ? "00000" : ""
                        ) { _ in }) : AnyView(ProfileEditor(studio: state, panel: panel))
            case "电脑任务":
                state.page = .tasks
                width = zoom ? 1000 : en || dark ? 860 : Grid.width
                height = zoom ? 860 : Grid.height
                state.tasks.fixture(id: id)
                if id == "noTasks" { state.records = [] }
                if id == "recent" {
                    func make(_ client: String, _ text: String, _ offset: Double, _ result: TaskResult?, steps: Bool = false)
                        throws
                        -> Ticket
                    {
                        let item = Ticket(
                            try TaskInput(
                                .init(name: "x", arguments: ["instruction": .string(text), "mode": "send"], client: client)),
                            created: base.addingTimeInterval(offset))
                        if result == nil {
                            item.note(.approval, "请在 SayGo 的电脑任务中确认。")
                            return item
                        }
                        item.note(.submitted, "Skydive 已接收文字，等待执行结果。")
                        if steps { try Self.perform(on: item, picture: true, dark: dark, en: en) }
                        if let result { item.finish(result) }
                        return item
                    }
                    let main = try make(
                        "voice", en ? "Work out 56 plus 78 in Calculator." : "用计算器算一下 56 加 78。", 40,
                        .init(.completed, "Skydive 报告任务已完成。", "skydive_completed"), steps: true)
                    main.reply = en ? "The result is 134." : "结果是 134。"
                    let others = [
                        try make("codex", en ? "Empty the Trash." : "清空废纸篓。", 60, nil),
                        try make(
                            "claude-code", en ? "Check the display settings." : "看一下显示器的分辨率和刷新率。", 20,
                            .init(.completed, "", "skydive_ended")),
                        try make(
                            "app", en ? "Open the report in Pages." : "用 Pages 打开季度报告。", -200,
                            .init(.unverified, "等待结果超时，请先核对 Skydive 的执行状态。", "observation_timeout")),
                        try make(
                            "codex", en ? "Open Notes." : "打开备忘录。", -400, .init(.verified, "", "foreground_transition")),
                    ]
                    state.tasks.fixture(id: "watched", tickets: [main] + others)
                    state.tasks.selected = main.id
                }
                if id == "noMatch" { state.taskSearch = "季度报告" }
                if !["noTasks", "recent"].contains(id) {
                    var args: [String: JSON] = ["instruction": .string(en ? "Open Calculator." : "打开计算器。")]
                    if id == "taskDraft" {
                        args["mode"] = "draft"
                    } else if id == "taskPreview" {
                        args["mode"] = "preview"
                    } else if id == "longOrder" {
                        args["instruction"] = .string(Array(repeating: directive, count: 15).joined(separator: " "))
                    } else {
                        args["expectedApp"] = "com.apple.calculator"
                    }
                    let request = try TaskInput(.init(name: "skydive_submit", arguments: args, client: "codex"))
                    let item = Ticket(request, created: base.addingTimeInterval(30))
                    if id == "taskPreview" {
                        item.finish(.init(.preview, "格式校验通过，指令留在 SayGo。", "validation_only"))
                    } else if id == "taskDraft" {
                        item.finish(.init(.draft, "已核对输入框原文，请在 Skydive 中确认并发送。", "exact_draft_readback"))
                    } else if id == "approve" || id == "longOrder" {
                        item.note(.approval, "请在 SayGo 的电脑任务中确认。")
                    } else if id == "cancelled" {
                        item.finish(.init(.cancelled, "已在交接前撤回。", "withdrawn"))
                    } else {
                        item.note(.queued, "等待交接。")
                        item.note(.preparing, "正在核对 Skydive 身份和输入框。")
                        if id == "refused" { item.finish(.init(.failed, HandoffFault.draft.rawValue, "handoff_draft")) }
                        item.note(.submitted, "Skydive 已接收文字，等待执行结果。")
                        item.note(.running, "已观察到 Skydive 正在处理任务。")
                        if ["watching", "watched", "stepsOnly", "screenDenied"].contains(id) {
                            try Self.perform(on: item, picture: ["watching", "watched"].contains(id), dark: dark, en: en)
                            item.live = id != "watched"
                            if id == "watched" { item.finish(.init(.completed, "Skydive 报告任务已完成。", "skydive_completed")) }
                        }
                        if id == "stopping" { item.note(.stopping, "正在核对可停止的任务。") }
                        if id == "reply" {
                            item.reply = en ? "The result is 134." : "计算结果是 134。"
                            item.finish(.init(.completed, "Skydive 报告任务已完成。", "skydive_completed"))
                        }
                        if id == "verified" { item.finish(.init(.verified, "已核验目标应用切换到前台。", "foreground_transition")) }
                        if id == "uncertain" {
                            item.finish(.init(.unverified, "等待结果超时，请先核对 Skydive 的执行状态。", "observation_timeout"))
                        }
                    }
                    state.tasks.fixture(id: id, tickets: [item])
                }
            case "任务面板":
                state.taskDraft = id == "composer" ? directive : ""
                custom = AnyView(TaskComposer(studio: state, problem: id == "composer" ? "" : "请填写 1 到 1800 字的任务，去掉控制字符。"))
            case "授权浮窗":
                let guide = try XCTUnwrap(
                    AccessGuide(
                        [id == "guideDrag" ? .accessibility : .microphone], t: state.t,
                        app: URL(fileURLWithPath: "/Applications/SayGo.app"), changed: {}, closed: {}))
                return try capture(guide: guide, scene: scene, name: name, dark: dark, en: en, folder: folder)
            case "偏好设置":
                state.page = .preferences
                if id.hasPrefix("inspect_") || id.hasPrefix("link") {
                    state.pane = .link
                    state.tasks.fixture(id: id == "linkFault" ? "socketConflict" : id)
                }
                if id == "sound" { state.pane = .audio }
                if ["access", "permitted"].contains(id) { state.pane = .access }
                state.microphone = id == "permitted"
                state.accessibility = state.microphone
                state.preferences.wakeWord = state.microphone ? "SayGo" : ""
                state.preferences.deviceID = "live-audio"
                state.devices = [.init(id: "live-audio", name: "Studio Desk USB Microphone · External Audio Interface 01")]
                if state.microphone { state.preferences.sensitivity = 0.95 }
                height = id == "sound" ? (zoom ? 1130 : 900) : zoom ? 960 : 760
                if [
                    "updates", "checkingUpdate", "updateError", "updateReady", "latest",
                    "autoInstall",
                ]
                .contains(id) {
                    state.pane = .updates
                    height = zoom ? 875 : 792
                    if id == "autoInstall" { state.updates.download = true }
                    state.updates.source = URL(
                        string: "https://github.com/ScholarReed/SayGo/releases/latest/download/appcast.xml")
                    if id != "updates" {
                        state.updates.lastCheck = base
                        state.updates.checking = id == "checkingUpdate"
                        if id == "updateReady" { state.updates.available = "2.0.1" }
                        if id == "latest" { state.updates.feedback = "已是最新版本。" }
                        if id == "updateError" { state.updates.feedback = "更新未完成，请检查网络、发布源和签名。" }
                    }
                }
            default:
                state.tasks.fixture(id: id)
            }
            let standalone = custom != nil
            let view = (custom ?? AnyView(Workspace(studio: state)))
                .environment(\.locale, Locale(identifier: en ? "en_US" : "zh_CN"))
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.typography, TypeScale(factor: zoom ? 1.3 : 1))
                .environment(\.layoutDirection, mode == "rtl" ? .rightToLeft : .leftToRight)
                .environment(\.displayScale, 2)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            if standalone {
                let size = host.fittingSize
                width = ceil(size.width)
                height = ceil(size.height)
                XCTAssertLessThan(width, 750, name)
            }
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .jpeg, properties: [.compressionFactor: 0.91]))
            XCTAssertGreaterThan(data.count, 3400, name)
            XCTAssertEqual(host.bounds.width, width, accuracy: 1, name)
            XCTAssertGreaterThan(height, 100)
            let file = folder.appending(path: "\(name).jpg")
            try data.write(to: file)
            let regionX: CGFloat = standalone ? 0 : (width >= 900 ? 207 : 182)
            let factor = CGFloat(image.pixelsWide) / width
            let region: [String: Any] = [
                "title": scene.page + " · " + scene.title, "note": scene.verify,
                "x": Int(regionX * factor), "y": Int((standalone ? 0 : 75) * factor),
                "width": Int((width - regionX - (standalone ? 0 : 18)) * factor),
                "height": Int((standalone ? height : min(300, height - 80)) * factor),
            ]
            return [
                "scene": id, "id": name, "page": scene.page,
                "state": scene.title + (zoom ? " · 130%" : mode == "rtl" ? " · 从右到左布局" : ""),
                "theme": dark ? "深色" : "浅色", "locale": en ? "en-US" : "zh-CN", "evidence": "implementation",
                "viewport": "\(Int(width)) × \(Int(height)) pt / \(Int(factor))×", "after": file.path,
                "notes": [scene.verify],
                "regions": [region],
            ]
        }
    }
#endif
