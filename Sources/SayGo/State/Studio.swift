import SayGoCore
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case home, tasks, history, services, lab, preferences
    var id: Self { self }
    var title: String {
        switch self {
        case .home: "语音监听"
        case .tasks: "电脑任务"
        case .history: "最近记录"
        case .services: "模型与服务"
        case .lab: "指令测试"
        case .preferences: "偏好设置"
        }
    }
    /// 侧栏用系统符号，粗细跟随字重，和原生应用的侧栏一致。
    var symbol: String {
        switch self {
        case .home: "waveform"
        case .tasks: "display"
        case .history: "clock.arrow.circlepath"
        case .services: "square.stack.3d.up"
        case .lab: "checkmark.bubble"
        case .preferences: "gearshape"
        }
    }
    var shortcut: KeyEquivalent {
        switch self {
        case .home: "1"
        case .tasks: "2"
        case .history: "3"
        case .services: "4"
        case .lab: "5"
        case .preferences: ","
        }
    }
}

enum Board: CaseIterable { case speech, intent }

enum Phase: String {
    case off, starting, waiting, speech, thinking, delivering, paused
    var label: String {
        switch self {
        case .off: "监听已关闭"
        case .starting: "正在连接"
        case .waiting: "语音监听中"
        case .speech: "正在转写"
        case .thinking: "正在判断"
        case .delivering: "正在交接"
        case .paused: "麦克风占用中"
        }
    }
}

enum Outcome: String, CaseIterable, Sendable {
    case skip, command, draft, unsent, sent, uncertain, error
    static let unsentDetail = "已填入，未发送。请在 Skydive 核对文字后按回车。"
    var title: String {
        switch self {
        case .skip: "已忽略"
        case .command: "识别到指令"
        case .draft: "已填入"
        case .unsent: "已填入，未发送"
        case .sent: "已提交"
        case .uncertain: "请核对"
        case .error: "未完成"
        }
    }
}

struct Entry: Identifiable, Equatable {
    var id = UUID()
    var time = Date()
    var text: String
    var outcome: Outcome
    var detail = ""
    var model = ""
    var score: Double?
    var elapsed: Int?
    var timing: VoiceTiming?
    var ticket: UUID?
    var retryCommand: String?
    var retryMode: Delivery?
}

enum Check: Equatable {
    case idle, running
    case ok(Int)
    case failed(String)
    var busy: Bool { self == .running }
}

@MainActor @Observable
final class Meter {
    var levels = [Double](repeating: 0, count: 48)
    func push(_ sample: Double) {
        levels.removeFirst()
        levels.append(max(0, min(1, sample)))
    }
    func reset() { levels = Array(repeating: 0, count: 48) }
}

@MainActor @Observable
final class Studio {
    var page = Page.home
    var pane = SettingsPane.general
    var showInDock: Bool {
        didSet {
            storage?.set(showInDock, forKey: "SayGo.dock")
            updateDock?(showInDock)
        }
    }
    @ObservationIgnored var updateDock: ((Bool) -> Void)?
    @ObservationIgnored var updateMenu: (() -> Void)?
    var preferences: Preferences {
        didSet {
            if preferences.english != oldValue.english { updateMenu?() }
            if initComplete && storage != nil && preferences.voice == .offlineSpeech && oldValue.voice != .offlineSpeech {
                Task(priority: .utility) { await OfflineSpeech.shared.prepareRuntime() }
            }
            if !preferences.keepRecents { tasks.clearVoice() }
            if let storage, preferences != oldValue {
                do { storage.set(try JSONEncoder().encode(preferences), forKey: Self.storageKey) } catch {
                    banner = "设置保存失败，请重试。"
                }
            }
        }
    }
    static let storageKey = "SayGo.settings.v1"
    @ObservationIgnored let storage: UserDefaults?
    var t: Words { Words(english: preferences.english) }
    var linked = Set<Service>()
    var checks: [Service: Check] = [:]
    var microphone = false
    var devices = [InputDevice]()
    var loginEnabled = false
    var loginReview = false
    var hasSkydive = false
    var initComplete = false
    var taskDraft: String = ""
    var draftDelivery: Delivery = .send
    var composingTask = false
    var confirmClear = false
    var historySearch = ""
    var taskFilter = TaskFilter.all
    var taskSearch = ""
    var filter: Outcome?
    var chosenRecord: UUID?
    var board = Board.speech
    var copied: UUID?
    let updates = Updates()
    let tasks: TaskCenter
    var lab = Lab()
    @ObservationIgnored var updateStatus: (() -> Void)?
    @ObservationIgnored var listener: Task<Void, Never>?
    @ObservationIgnored var worker: Task<Void, Never>?
    @ObservationIgnored var mic: Microphone?
    @ObservationIgnored var stream: RealTimeASR.Audio.Continuation?
    @ObservationIgnored var policy = Policy()
    @ObservationIgnored var generation = UUID()
    @ObservationIgnored var segmentID = UUID()
    @ObservationIgnored var eventsDuringSpeech = 0
    @ObservationIgnored var early: EarlyJudge?
    @ObservationIgnored var speechEnded: ContinuousClock.Instant?
    var accessibility = false
    @ObservationIgnored private var guide: AccessGuide?
    @ObservationIgnored var returnToApp: (() -> Void)?
    var phase = Phase.off { didSet { updateStatus?() } }
    var listening: Bool { phase != .off }
    var transcript = ""
    var banner: String?
    var records: [Entry] = []
    var meter = Meter()
    var searchModels = ""
    var models = ModelManager()
    var editor: ServiceEditor?
    @ObservationIgnored var checking = [Service: Task<Void, Never>]()
    var initializing = false
    var anyCheck: Bool { models.busy || checks.values.contains(where: { $0.busy }) }
    var canListen: Bool { linked.contains(preferences.voice) && linked.contains(preferences.judge) }
    var selectedModel: Profile { preferences[preferences.judge] }

    init(storage: UserDefaults? = nil) {
        self.storage = storage
        self.showInDock = storage?.object(forKey: "SayGo.dock") as? Bool ?? true
        self.tasks = TaskCenter(storage: storage)
        if let data = storage?.data(forKey: Self.storageKey) {
            do { preferences = try JSONDecoder().decode(Preferences.self, from: data) } catch {
                preferences = Preferences()
                banner = "设置读取失败，已载入默认值。"
            }
        } else {
            preferences = Preferences()
        }
    }

    func selectModel(_ service: Service, _ model: String) {
        guard !listening, !lab.busy, !anyCheck, linked.contains(service),
            choices(service).contains(model)
        else { return }
        if preferences[service].model != model { checks[service] = .idle }
        var next = preferences
        if service.isSpeech { next.voice = service } else { next.judge = service }
        next[service].model = model
        preferences = next
    }

    var processingSummary: String {
        let voice = preferences.voice
        let judge = preferences.judge
        if voice.local && judge.local { return t("在本机处理语音和指令") }
        let audio = voice.local ? t("本机转写") : t("音频发送至") + " " + voice.display(t)
        let text = judge.local ? t("本机判断") : t("文本发送至") + " " + judge.display(t)
        return audio + "\n" + text
    }

    func choices(_ service: Service) -> [String] {
        if service == .offlineSpeech { return SpeechPack.catalog.filter(\.present).map(\.id) }
        return preferences[service].models
    }

    func useOffline() {
        guard !listening, !lab.busy, !anyCheck, SpeechPack.bundled.present else { return }
        var next = preferences
        next.voice = .offlineSpeech
        next.judge = .localIntent
        if !choices(.offlineSpeech).contains(next.voiceProfile.model) { next[.offlineSpeech].model = SpeechPack.bundled.id }
        preferences = next
        linked.formUnion([.offlineSpeech, .localIntent])
        banner = nil
    }

    @discardableResult
    func stageDraft(_ instruction: String, mode: Delivery) -> Bool {
        guard taskDraft.isEmpty || (instruction == taskDraft && mode == draftDelivery) else { return false }
        taskDraft = instruction
        draftDelivery = mode
        composingTask = true
        go(.tasks)
        return true
    }

    func go(_ target: Page, service: Service? = nil) {
        if let service {
            board = service.isSpeech ? .speech : .intent
            searchModels = ""
        }
        page = target
    }

    /// 当前用法必需的授权。仅记录时不需要辅助功能，实时画面打开后才需要屏幕录制。
    var requiredAccess: [AccessKind] {
        var kinds = [AccessKind.microphone]
        if preferences.delivery != .preview { kinds.append(.accessibility) }
        return kinds
    }

    var missingAccess: [AccessKind] { requiredAccess.filter { !granted($0) } }

    func granted(_ kind: AccessKind) -> Bool {
        switch kind {
        case .microphone: microphone
        case .accessibility: accessibility
        case .screen: tasks.screenAllowed
        }
    }

    func openAccess(_ kind: AccessKind) {
        if kind == .screen, !tasks.liveScreen { tasks.setLiveScreen(true) }
        guard !granted(kind) else { return }
        openAccess([kind])
    }

    func openAccess(_ kinds: [AccessKind]) {
        guide?.stop()
        guide = AccessGuide(
            kinds, t: t,
            changed: { [weak self] in
                self?.permissions()
                self?.tasks.refreshScreenAccess()
            },
            closed: { [weak self] in
                self?.guide = nil
                self?.permissions()
                self?.returnToApp?()
            })
        guide?.start()
    }
}
