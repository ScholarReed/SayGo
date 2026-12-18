import Foundation

public enum Interface: Sendable {
    case whisper, appleSpeech, volcStream, volcFlash, upload, openaiLive, qwenLive, qwenSpeech, geminiSpeech, deepgram,
        eleven
    case classifier, appleIntelligence, openAI, anthropic, gemini, ollama
    public var handlesAudio: Bool {
        switch self {
        case .classifier, .appleIntelligence, .openAI, .anthropic, .gemini, .ollama: false
        default: true
        }
    }
}

private struct Definition {
    let name: String
    let icon: String
    let api: Interface
    let address: String
    let defaults: [String]
    init(_ name: String, _ icon: String, _ api: Interface, _ address: String, _ presets: String) {
        self.name = name
        self.icon = icon
        self.api = api
        self.address = address
        self.defaults = presets.split(separator: " ").map(String.init)
    }
}

public enum Service: String, CaseIterable, Identifiable, Codable, Sendable {
    case offlineSpeech, appleSpeech, speech, volcFast, openaiVoice, openaiLive, qwenVoice, qwenLive, geminiVoice
    case mistralVoice, groqVoice, siliconVoice, deepgram, elevenVoice, localASR, customASR, customLive
    case localIntent, appleIntelligence, deepSeek, gpt, ark, qwen, zhipu, kimi, miniMax, hunyuan
    case claude, gemini, mistral, groq, openRouter, silicon, xai, cerebras, together, nvidia, cohere, perplexity
    case ollama, lmStudio, localChat, custom

    private var spec: Definition {
        switch self {
        case .offlineSpeech: .init("Whisper", "cpu", .whisper, "builtin", "base-q5_1")
        case .appleSpeech: .init("Apple 语音", "vendor-apple", .appleSpeech, "system", "on-device")
        case .speech:
            .init(
                "豆包实时语音", "vendor-doubao", .volcStream,
                "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async",
                "volc.bigasr.sauc.duration volc.bigasr.sauc.concurrent volc.seedasr.sauc.duration volc.seedasr.sauc.concurrent"
            )
        case .volcFast:
            .init(
                "豆包极速语音", "vendor-volcengine", .volcFlash,
                "https://openspeech.bytedance.com/api/v3/auc/bigmodel/recognize/flash", "volc.bigasr.auc_turbo")
        case .openaiVoice:
            .init(
                "OpenAI", "vendor-openai", .upload, "https://api.openai.com/v1",
                "gpt-transcribe whisper-1 gpt-4o-mini-transcribe")
        case .openaiLive:
            .init("OpenAI 实时", "vendor-openai", .openaiLive, "https://api.openai.com/v1", "gpt-live-transcribe")
        case .qwenVoice:
            .init("百炼语音", "vendor-qwen", .qwenSpeech, "https://dashscope.aliyuncs.com/compatible-mode/v1", "qwen3-asr-flash")
        case .qwenLive:
            .init(
                "Qwen 实时", "vendor-qwen", .qwenLive, "wss://dashscope.aliyuncs.com/api-ws/v1/realtime",
                "qwen3-asr-flash-realtime")
        case .geminiVoice:
            .init(
                "Gemini", "vendor-gemini", .geminiSpeech, "https://generativelanguage.googleapis.com/v1beta",
                "gemini-2.5-flash gemini-2.5-flash-lite")
        case .mistralVoice:
            .init(
                "Mistral Voxtral", "vendor-mistral", .upload, "https://api.mistral.ai/v1",
                "voxtral-mini-transcribe-latest voxtral-mini-2602")
        case .groqVoice:
            .init(
                "Groq", "vendor-groq", .upload, "https://api.groq.com/openai/v1", "whisper-large-v3-turbo whisper-large-v3")
        case .siliconVoice:
            .init("硅基流动", "vendor-siliconcloud", .upload, "https://api.siliconflow.cn/v1", "FunAudioLLM/SenseVoiceSmall")
        case .deepgram: .init("Deepgram", "audio-lines", .deepgram, "https://api.deepgram.com/v1", "nova-3 nova-2")
        case .elevenVoice:
            .init("ElevenLabs", "vendor-elevenlabs", .eleven, "https://api.elevenlabs.io/v1", "scribe_v2 scribe_v1")
        case .localASR: .init("本机转写服务", "server", .upload, "http://127.0.0.1:8000/v1", "whisper-1")
        case .customASR: .init("兼容转写服务", "plug", .upload, "https://api.openai.com/v1", "whisper-1")
        case .customLive: .init("兼容实时服务", "plug", .openaiLive, "https://api.openai.com/v1", "gpt-live-transcribe")
        case .localIntent: .init("本机指令模型", "cpu", .classifier, "builtin", "saygo-intent-1")
        case .appleIntelligence: .init("Apple 智能", "vendor-apple", .appleIntelligence, "system", "system-language-model")
        case .deepSeek:
            .init("DeepSeek", "vendor-deepseek", .openAI, "https://api.deepseek.com/v1", "deepseek-flash deepseek-v4-pro")
        case .gpt: .init("GPT", "vendor-openai", .openAI, "https://api.openai.com/v1", "gpt-6 gpt-5.4-mini")
        case .ark:
            .init("火山方舟", "vendor-volcengine", .openAI, "https://ark.cn-beijing.volces.com/api/v3", "doubao-seed-1-6-251015")
        case .qwen:
            .init(
                "通义千问", "vendor-qwen", .openAI, "https://dashscope.aliyuncs.com/compatible-mode/v1", "qwen-flash qwen-plus")
        case .zhipu: .init("智谱 GLM", "vendor-zhipu", .openAI, "https://open.bigmodel.cn/api/paas/v4", "glm-4.5-flash")
        case .kimi: .init("Kimi", "vendor-kimi", .openAI, "https://api.moonshot.cn/v1", "kimi-k2.5")
        case .miniMax: .init("MiniMax", "vendor-minimax", .openAI, "https://api.minimaxi.com/v1", "MiniMax-M2.5")
        case .hunyuan: .init("腾讯混元", "vendor-hunyuan", .openAI, "https://api.hunyuan.cloud.tencent.com/v1", "hunyuan-lite")
        case .claude: .init("Claude", "vendor-claude", .anthropic, "https://api.anthropic.com/v1", "claude-haiku-4-5")
        case .gemini:
            .init("Gemini", "vendor-gemini", .gemini, "https://generativelanguage.googleapis.com/v1beta", "gemini-2.5-flash")
        case .mistral: .init("Mistral", "vendor-mistral", .openAI, "https://api.mistral.ai/v1", "mistral-small-latest")
        case .groq: .init("Groq", "vendor-groq", .openAI, "https://api.groq.com/openai/v1", "llama-3.1-8b-instant")
        case .openRouter:
            .init("OpenRouter", "vendor-openrouter", .openAI, "https://openrouter.ai/api/v1", "openrouter/auto")
        case .silicon: .init("硅基流动", "vendor-siliconcloud", .openAI, "https://api.siliconflow.cn/v1", "Qwen/Qwen3-8B")
        case .xai: .init("xAI", "vendor-xai", .openAI, "https://api.x.ai/v1", "grok-4-fast-non-reasoning")
        case .cerebras: .init("Cerebras", "vendor-cerebras", .openAI, "https://api.cerebras.ai/v1", "gpt-oss-120b")
        case .together:
            .init(
                "Together AI", "vendor-together", .openAI, "https://api.together.xyz/v1",
                "meta-llama/Llama-3.3-70B-Instruct-Turbo")
        case .nvidia:
            .init(
                "NVIDIA NIM", "vendor-nvidia", .openAI, "https://integrate.api.nvidia.com/v1", "meta/llama-3.3-70b-instruct")
        case .cohere:
            .init("Cohere", "vendor-cohere", .openAI, "https://api.cohere.ai/compatibility/v1", "command-a-03-2025")
        case .perplexity: .init("Perplexity", "vendor-perplexity", .openAI, "https://api.perplexity.ai", "sonar sonar-pro")
        case .ollama:
            .init("Ollama", "vendor-ollama", .ollama, "http://127.0.0.1:11434/api", "qwen3.5:0.8b qwen3.5:2b gemma3:1b")
        case .lmStudio: .init("LM Studio", "vendor-lmstudio", .openAI, "http://127.0.0.1:1234/v1", "local-model")
        case .localChat: .init("本机兼容模型", "server", .openAI, "http://127.0.0.1:8080/v1", "local-model")
        case .custom: .init("兼容模型服务", "plug", .openAI, "https://api.openai.com/v1", "gpt-6")
        }
    }

    public var id: Self { self }
    public var name: String { spec.name }
    public var icon: String { spec.icon }
    public var environmentPrefix: String {
        switch self {
        case .speech, .volcFast: "volc"
        case .openaiVoice, .openaiLive, .gpt, .customASR, .customLive, .custom: "openai"
        case .gemini, .geminiVoice: "gemini"
        case .qwen, .qwenLive, .qwenVoice: "dashscope"
        case .mistral, .mistralVoice: "mistral"
        case .groq, .groqVoice: "groq"
        case .silicon, .siliconVoice: "siliconflow"
        case .claude: "anthropic"
        case .elevenVoice: "elevenlabs"
        case .kimi: "moonshot"
        default: rawValue.lowercased()
        }
    }
    public var base: String { spec.address }
    public var api: Interface { spec.api }
    public var defaults: [String] { spec.defaults }
    public var defaultModel: String { spec.defaults[0] }
    public var isSpeech: Bool { api.handlesAudio }
    public var builtIn: Bool { [.offlineSpeech, .localIntent, .appleSpeech, .appleIntelligence].contains(self) }
    public var loopback: Bool { [.localASR, .ollama, .lmStudio, .localChat].contains(self) }
    public var local: Bool { builtIn || loopback }
    public var configurableAddress: Bool { !(builtIn || [.speech, .volcFast, .qwenLive].contains(self)) }
    public var streamed: Bool { [.volcStream, .openaiLive, .qwenLive].contains(api) }
    public var canList: Bool {
        !builtIn && ![.speech, .volcFast, .qwenLive, .perplexity].contains(self)
    }
    public static let judges = allCases.filter { !$0.isSpeech }
    public static let voices = allCases.filter(\.isSpeech)
    public static let initialImports: [Self] = [.speech, .deepSeek, .gpt]
}
