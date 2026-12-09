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
    @Published var muted = false
    private var silence: Task<Void, Never>?
    private var speechDecay: Task<Void, Never>?
    private var activeUtteranceID: ObjectIdentifier?
    private var lastSpeech = Date()
    var onTurn: (() -> Void)?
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
        guard !closed, !muted, !listening, !waiting, !authorizing else { return }
        authorizing = true
        defer { authorizing = false }
        let token = UUID()
        generation = token
        if speaking { stopSpeech() }
        let allowed = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard !closed, !muted, generation == token else { return }
        guard allowed else { status = "Разреши распознавание речи в настройках iPhone"; return }
        let microphone = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { c.resume(returning: $0) }
        }
        guard !closed, !muted, generation == token else { return }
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
                let amplitude = CGFloat(min(1, max(0, (sqrt(power / Float(count)) - 0.012) * 8)))
                Task { @MainActor in
                    guard let self, self.generation == token, self.listening else { return }
                    self.level += (amplitude - self.level) * (amplitude > self.level ? 0.32 : 0.12)
                    if amplitude > 0.12 { self.lastSpeech = Date() }
                }
            }
            tapInstalled = true
            recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let finished = result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.generation == token, self.listening else { return }
                    if let text, text != self.transcript { self.transcript = text; self.lastSpeech = Date() }
                    if error != nil || finished {
                        self.stopRecording()
                        if !self.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { self.onTurn?() }
                        else { self.muted = true; self.status = "Нажми на микрофон, чтобы продолжить" }
                    }
                }
            }
            engine.prepare()
            try engine.start()
            listening = true
            status = "Слушаю…"
            lastSpeech = Date()
            silence = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    guard !Task.isCancelled, let self, self.listening, self.generation == token else { return }
                    if !self.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Date().timeIntervalSince(self.lastSpeech) > 1.5 {
                        self.onTurn?()
                        return
                    }
                }
            }
        } catch {
            stopRecording()
            status = "Не удалось включить микрофон"
        }
    }

    func stopRecording() {
        silence?.cancel(); silence = nil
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
        muted = true
        stopRecording()
        status = "Микрофон выключен"
    }

    func submit(mode: String, history: [ChatMessage], memory: [String], onReply: @escaping (String, String) -> Void) {
        guard !closed, !muted, !waiting, !authorizing else { return }
        let prompt = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        stopRecording()
        stopSpeech()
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
                waiting = false
                speak(answer)
            } catch {
                if !closed, generation == token { muted = true; status = "Ошибка соединения. Нажми на микрофон." }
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
            activeUtteranceID = ObjectIdentifier(utterance)
            speaking = true
            status = "Отвечаю…"
            speaker.speak(utterance)
        } catch { stopSpeech(); muted = true; status = "Ответ готов. Озвучивание недоступно." }
    }

    func stopSpeech() {
        activeUtteranceID = nil
        speechDecay?.cancel()
        speechDecay = nil
        speaking = false
        level = 0
        speaker.stopSpeaking(at: .immediate)
    }

    private func pulseSpeech(_ id: ObjectIdentifier, strength: CGFloat) {
        guard !closed, speaking, activeUtteranceID == id else { return }
        speechDecay?.cancel()
        level = strength
        speechDecay = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled, let self, self.activeUtteranceID == id else { return }
            self.level = 0.05
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in pulseSpeech(id, strength: 0.6) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let strength = CGFloat(min(0.9, 0.35 + Double(characterRange.length) * 0.06))
        Task { @MainActor in pulseSpeech(id, strength: strength) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard !closed, speaking, activeUtteranceID == id else { return }
            activeUtteranceID = nil
            speechDecay?.cancel()
            speechDecay = nil
            speaking = false
            level = 0
            status = muted ? "Микрофон выключен" : "Слушаю…"
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            if !muted { await begin() }
        }
    }

    func close() {
        closed = true
        onTurn = nil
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

    @State private var captions = false

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text(mode == "codex" ? "CodexR" : "ChatGPTR").font(.headline)
                Spacer()
                Button { captions.toggle() } label: {
                    Image(systemName: captions ? "captions.bubble.fill" : "captions.bubble")
                        .font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel("Субтитры")
            }
            Spacer()
            BrandOrb(codex: mode == "codex")
                .scaleEffect(1.7 * (1 + (reduceMotion ? 0 : session.level * 0.20)))
                .shadow(color: .purple.opacity(reduceMotion ? 0.2 : 0.2 + Double(session.level) * 0.45), radius: 22 + (reduceMotion ? 0 : session.level * 30))
                .padding(55)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: session.level)
            Text(session.status).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if captions {
                ScrollView {
                    if !session.transcript.isEmpty { Text(session.transcript).font(.title3) }
                    if !session.reply.isEmpty { Text(session.reply).padding(.top, 8) }
                }.frame(maxHeight: 160)
            }
            Spacer()
            HStack {
                Button {
                    if session.muted || (!session.listening && !session.speaking) {
                        session.muted = false
                        Task { await session.begin() }
                    } else if session.speaking {
                        Task { await session.begin() }
                    } else { session.mute() }
                } label: {
                    Image(systemName: session.muted ? "mic.slash.fill" : "mic.fill")
                        .font(.title2).frame(width: 60, height: 60)
                        .background(.regularMaterial, in: Circle())
                }.disabled(session.waiting || session.authorizing)
                .accessibilityLabel(session.speaking ? "Прервать ответ" : (session.muted ? "Включить микрофон" : "Микрофон"))
                Spacer()
                Button {
                    session.close(); dismiss()
                } label: {
                    Image(systemName: "xmark").font(.title2).foregroundStyle(.white)
                        .frame(width: 60, height: 60).background(.red, in: Circle())
                }.accessibilityLabel("Завершить разговор")
            }
            Text("Распознанный текст отправляется серверу ИИ.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .task {
            session.onTurn = { [weak session] in
                session?.submit(mode: mode, history: history(), memory: memory(), onReply: onReply)
            }
            await session.begin()
        }
        .onDisappear { session.close() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { session.close(); dismiss() } }
    }
}
