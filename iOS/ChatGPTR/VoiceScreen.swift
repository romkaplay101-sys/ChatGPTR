import SwiftUI
import Speech
import AVFoundation

@MainActor
final class VoiceSession: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var transcript = ""
    @Published var reply = ""
    @Published var status = "Нажми на микрофон"
    @Published var listening = false
    @Published var waiting = false
    @Published var speaking = false
    @Published var authorizing = false
    @Published var level: CGFloat = 0
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private let speaker = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var network: Task<Void, Never>?
    private var tapInstalled = false
    private var generation = UUID()
    private var closed = false

    override init() {
        super.init()
        speaker.delegate = self
    }

    func begin() async {
        guard !closed, !listening, !waiting, !authorizing else { return }
        authorizing = true
        defer { authorizing = false }
        let token = UUID()
        generation = token
        if speaking { speaker.stopSpeaking(at: .immediate); speaking = false }
        let allowed = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard !closed, generation == token else { return }
        guard allowed else { status = "Разреши распознавание речи в настройках iPhone"; return }
        let microphone = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { c.resume(returning: $0) }
        }
        guard !closed, generation == token else { return }
        guard microphone else { status = "Разреши доступ к микрофону"; return }
        guard let recognizer, recognizer.isAvailable else { status = "Распознавание речи недоступно"; return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true)
            transcript = ""
            reply = ""
            let buffer = SFSpeechAudioBufferRecognitionRequest()
            buffer.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { buffer.requiresOnDeviceRecognition = true }
            request = buffer
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw URLError(.cannotDecodeContentData) }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] pcm, _ in
                buffer.append(pcm)
                guard let samples = pcm.floatChannelData?[0], pcm.frameLength > 0 else { return }
                let count = Int(pcm.frameLength)
                var power: Float = 0
                for i in 0..<count { power += samples[i] * samples[i] }
                let amplitude = CGFloat(min(1, sqrt(power / Float(count)) * 8))
                Task { @MainActor in
                    guard let self, self.generation == token, self.listening else { return }
                    self.level = self.level * 0.65 + amplitude * 0.35
                }
            }
            tapInstalled = true
            recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let finished = result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.generation == token, self.listening else { return }
                    if let text { self.transcript = text }
                    if error != nil || finished {
                        self.stopRecording()
                        self.status = self.transcript.isEmpty ? "Не удалось распознать речь. Попробуй снова." : "Проверь текст и отправь"
                    }
                }
            }
            engine.prepare()
            try engine.start()
            listening = true
            status = "Слушаю…"
        } catch {
            stopRecording()
            status = "Не удалось включить микрофон"
        }
    }

    func stopRecording() {
        generation = UUID()
        listening = false
        level = 0
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func mute() {
        stopRecording()
        status = "Микрофон выключен"
    }

    func submit(mode: String, history: [ChatMessage], memory: [String], onReply: @escaping (String, String) -> Void) {
        guard !closed, !waiting, !authorizing else { return }
        let prompt = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        stopRecording()
        speaker.stopSpeaking(at: .immediate)
        speaking = false
        waiting = true
        status = "Думаю…"
        let token = UUID()
        generation = token
        network = Task {
            defer { if generation == token { waiting = false } }
            do {
                var req = URLRequest(url: URL(string: "https://chatgptr-api.onrender.com/api/chat")!)
                req.httpMethod = "POST"
                req.timeoutInterval = 120
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONEncoder().encode(ChatRequest(message: prompt, history: Array(history.suffix(20)), mode: mode, memory: memory, attachment: nil))
                let (data, response) = try await URLSession.shared.data(for: req)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let answer = try JSONDecoder().decode(ChatResponse.self, from: data).reply
                guard !Task.isCancelled, !closed, generation == token else { return }
                reply = answer
                transcript = ""
                onReply(prompt, answer)
                speak(answer)
            } catch {
                if !closed, generation == token { status = "Не удалось получить ответ. Попробуй снова." }
            }
        }
    }

    func speak(_ text: String) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            speaking = true
            status = "Отвечаю…"
            speaker.speak(utterance)
        } catch { status = "Ответ готов. Озвучивание недоступно." }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard !closed, speaking, !listening else { return }
            speaking = false
            status = "Нажми на микрофон"
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func close() {
        closed = true
        stopRecording()
        network?.cancel()
        speaker.stopSpeaking(at: .immediate)
        speaking = false
        waiting = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct VoiceScreen: View {
    let mode: String
    let history: () -> [ChatMessage]
    let memory: () -> [String]
    let onReply: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var session = VoiceSession()

    var body: some View {
        VStack(spacing: 22) {
            Text(mode == "codex" ? "CodexR" : "ChatGPTR").font(.headline)
            Spacer()
            BrandOrb(codex: mode == "codex")
                .scaleEffect(1.35)
                .padding(30)
            HStack(spacing: 6) {
                ForEach(0..<9) { index in
                    Capsule().fill(.purple.opacity(0.75))
                        .frame(width: 5, height: 8 + (session.listening ? (reduceMotion ? 0 : session.level * CGFloat(18 + (4 - abs(index - 4)) * 8)) : 0))
                }
            }.animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: session.level)
            Text(session.status).foregroundStyle(.secondary).multilineTextAlignment(.center)
            ScrollView {
                if !session.transcript.isEmpty { Text(session.transcript).font(.title3).textSelection(.enabled) }
                if !session.reply.isEmpty { Text(session.reply).textSelection(.enabled).padding(.top, 8) }
            }.frame(maxHeight: 180)
            Spacer()
            HStack(spacing: 24) {
                Button {
                    if session.listening { session.mute() }
                    else { Task { await session.begin() } }
                } label: {
                    Image(systemName: session.listening ? "mic.slash.fill" : "mic.fill")
                        .font(.title2).frame(width: 58, height: 58)
                        .background(.regularMaterial, in: Circle())
                }.disabled(session.waiting || session.authorizing)
                .accessibilityLabel(session.listening ? "Выключить микрофон" : "Включить микрофон")
                Button {
                    session.submit(mode: mode, history: history(), memory: memory(), onReply: onReply)
                } label: {
                    Image(systemName: "arrow.up").font(.title2).foregroundStyle(.white)
                        .frame(width: 58, height: 58).background(.purple, in: Circle())
                }.disabled(session.waiting || session.authorizing || session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Отправить голосовой запрос")
                Button {
                    session.close(); dismiss()
                } label: {
                    Image(systemName: "xmark").font(.title2).foregroundStyle(.white)
                        .frame(width: 58, height: 58).background(.red, in: Circle())
                }.accessibilityLabel("Завершить разговор")
            }
            Text("Речь распознаётся средствами iOS; текст отправляется серверу ИИ.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .onDisappear { session.close() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { session.close(); dismiss() } }
    }
}
