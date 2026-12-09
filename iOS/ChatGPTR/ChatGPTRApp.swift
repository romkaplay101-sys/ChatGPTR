import UIKit
import PhotosUI
import ImageIO
import SwiftUI
import Foundation

struct ChatMessage: Codable, Identifiable {
    var id = UUID()
    let role: String
    var content: String
}
struct PhotoAttachment: Encodable {
    let kind = "image"
    let name = "photo.jpg"
    let data: String
}
struct ChatRequest: Encodable {
    let message: String
    let history: [ChatMessage]
    let mode: String
    let memory: [String]
    let attachment: PhotoAttachment?
}
struct ChatResponse: Decodable { let reply: String }

@main
struct ChatGPTRApp: App {
    var body: some Scene { WindowGroup { LaunchRoot() } }
}

struct ChatScreen: View {
    @AppStorage("nativeMode") private var mode = "chat"
    @AppStorage("nativeChatHistory") private var chatData = Data()
    @AppStorage("nativeCodexHistory") private var codexData = Data()
    @AppStorage("nativeMemoryEnabled") private var memoryEnabled = true
    @AppStorage("nativeLongMemory") private var memoryData = Data()
    @State private var showMemory = false
    @State private var showVoice = false
    @State private var newFact = ""
    @State private var confirmClearMemory = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var loadingPhoto = false
    @State private var draft = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var messages: [ChatMessage] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var composerFocused: Bool

    var name: String { mode == "codex" ? "CodexR" : "ChatGPTR" }
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if messages.isEmpty {
                        VStack(spacing: 16) {
                            BrandOrb(codex: mode == "codex")
                            Text("Добро пожаловать в " + name).font(.title2.bold()).multilineTextAlignment(.center)
                            Text("С чего начнём?").foregroundStyle(.secondary)
                        }.padding(.top, 70)
                    }
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(messages) { m in
                            HStack {
                                if m.role == "user" { Spacer(minLength: 45) }
                                VStack(alignment: .leading, spacing: 8) {
                                    if m.role == "assistant" {
                                        if m.content.isEmpty { ThinkingDot() }
                                        else {
                                            Text((try? AttributedString(markdown: m.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(m.content))
                                                .textSelection(.enabled)
                                                .font(.body).lineSpacing(5)
                                            if !busy {
                                                Button { UIPasteboard.general.string = m.content } label: { Image(systemName: "doc.on.doc") }
                                                    .foregroundStyle(.secondary).accessibilityLabel("Копировать ответ")
                                            }
                                        }
                                    } else {
                                        Text(m.content).textSelection(.enabled).padding(12)
                                            .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 22))
                                    }
                                }
                                if m.role == "assistant" { Spacer(minLength: 0) }
                            }.id(m.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding()
                }
                .background {
                    ZStack {
                        Color(uiColor: .systemBackground)
                        RadialGradient(colors: [.purple.opacity(colorScheme == .dark ? 0.13 : 0.06), .clear], center: .topTrailing, startRadius: 0, endRadius: 480)
                    }.ignoresSafeArea()
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .safeAreaInset(edge: .bottom) {
                    VStack {
                        if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                        if let data = photoData, let image = UIImage(data: data) {
                            HStack {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 12))
                                Button { selectedPhoto = nil; photoData = nil } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }.accessibilityLabel("Удалить фото").disabled(busy)
                                Spacer()
                            }.padding(.horizontal)
                        }
                        HStack(alignment: .bottom) {
                            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                                Image(systemName: "plus.circle").font(.system(size: 26))
                            }.disabled(busy || loadingPhoto).accessibilityLabel("Прикрепить фото")
                            TextField("Напиши сообщение…", text: $draft, axis: .vertical)
                                .lineLimit(1...6)
                                .focused($composerFocused)
                                .padding(.vertical, 7)
                            Button { composerFocused = false; showVoice = true } label: {
                                Image(systemName: "waveform.circle.fill").font(.system(size: 30))
                            }.disabled(busy || loadingPhoto).accessibilityLabel("Голосовой режим")
                            Button { Task { await send() } } label: {
                                Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).foregroundStyle(.purple)
                            }.disabled(busy || loadingPhoto || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photoData == nil))
                        }.padding(14)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                        .overlay {
                            RoundedRectangle(cornerRadius: 28)
                                .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .purple.opacity(composerFocused ? 0.45 : 0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                        .shadow(color: .purple.opacity(composerFocused ? 0.16 : 0.06), radius: 16, y: 5)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: composerFocused)
                    }.padding(.horizontal).padding(.bottom, 8)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showMemory = true } label: { Image(systemName: "brain") }
                            .accessibilityLabel("Память").disabled(busy)
                    }
                    ToolbarItem(placement: .principal) {
                        Menu {
                            Button("ChatGPTR") { switchMode("chat") }
                            Button("CodexR") { switchMode("codex") }
                        } label: { Text(name + " ⌄").font(.headline) }.disabled(busy)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { messages = []; save() } label: { Image(systemName: "plus") }
                            .disabled(busy).accessibilityLabel("Очистить текущий чат")
                    }
                }
            }
        }.onAppear { load() }
        .sheet(isPresented: $showMemory) { memoryScreen }
        .fullScreenCover(isPresented: $showVoice) {
            VoiceScreen(mode: mode, history: { messages }, memory: { memoryEnabled ? facts : [] }, onReply: { prompt, answer in
                messages.append(ChatMessage(role: "user", content: prompt))
                messages.append(ChatMessage(role: "assistant", content: answer))
                save()
            })
        }
        .onChange(of: selectedPhoto) { _, item in
            photoData = nil
            guard let item else { loadingPhoto = false; return }
            loadingPhoto = true
            Task { await loadPhoto(item) }
        }
    }
    @MainActor func loadPhoto(_ item: PhotosPickerItem) async {
        defer { if selectedPhoto == item { loadingPhoto = false } }
        do {
            guard let raw = try await item.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(raw as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                  ] as CFDictionary),
                  let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.8),
                  jpeg.count <= 3_900_000 else { throw URLError(.cannotDecodeContentData) }
            guard selectedPhoto == item else { return }
            photoData = jpeg
            failure = nil
        } catch {
            guard selectedPhoto == item else { return }
            failure = "Не удалось загрузить фотографию."
        }
    }
    var facts: [String] {
        (try? JSONDecoder().decode([String].self, from: memoryData)) ?? []
    }
    func saveFacts(_ values: [String]) {
        if let data = try? JSONEncoder().encode(values) { memoryData = data }
    }
    var memoryScreen: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Использовать память", isOn: $memoryEnabled)
                } footer: {
                    Text("Память общая для ChatGPTR и CodexR. При включении записи передаются серверу ИИ вместе с запросом. Не сохраняй пароли и конфиденциальные данные.")
                }
                Section("Сохранённые сведения") {
                    if facts.isEmpty { Text("Пока ничего не сохранено").foregroundStyle(.secondary) }
                    ForEach(Array(facts.enumerated()), id: \.offset) { entry in
                        Text(entry.element)
                    }.onDelete { offsets in
                        var values = facts
                        values.remove(atOffsets: offsets)
                        saveFacts(values)
                    }
                    TextField("Добавить запись", text: $newFact)
                    Button("Сохранить") {
                        let fact = newFact.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !fact.isEmpty && fact.count <= 500 && facts.count < 100 && !facts.contains(fact) {
                            saveFacts(facts + [fact])
                            newFact = ""
                        }
                    }.disabled(!memoryEnabled || newFact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newFact.count > 500 || facts.count >= 100)
                }
                Section {
                    Button("Очистить память", role: .destructive) { confirmClearMemory = true }
                        .disabled(facts.isEmpty)
                }
            }
            .navigationTitle("Память")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { showMemory = false } } }
            .confirmationDialog("Удалить все сохранённые сведения?", isPresented: $confirmClearMemory, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) { saveFacts([]) }
                Button("Отмена", role: .cancel) {}
            }
        }
    }
    func memoryCommand(_ prompt: String) -> String? {
        let lower = prompt.lowercased()
        if lower.hasPrefix("запомни, что ") || lower.hasPrefix("запомни ") {
            guard memoryEnabled else { return "Память отключена. Включи её в настройках памяти." }
            let prefix = lower.hasPrefix("запомни, что ") ? "запомни, что " : "запомни "
            let fact = String(prompt.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fact.isEmpty, fact.count <= 500 else { return "Запись должна содержать от 1 до 500 символов." }
            if facts.contains(fact) { return "Это уже сохранено в памяти." }
            guard facts.count < 100 else { return "Память заполнена. Удали ненужные записи." }
            saveFacts(facts + [fact])
            return "Запомнил: " + fact
        }
        if lower.trimmingCharacters(in: CharacterSet(charactersIn: "?!.")) == "что ты обо мне помнишь" {
            return facts.isEmpty ? "В долговременной памяти пока ничего нет." : "Я помню:\n" + facts.map { "• " + $0 }.joined(separator: "\n")
        }
        return nil
    }
    func load() {
        messages = (try? JSONDecoder().decode([ChatMessage].self, from: mode == "codex" ? codexData : chatData)) ?? []
    }
    func save() {
        guard let data = try? JSONEncoder().encode(messages) else { return }
        if mode == "codex" { codexData = data } else { chatData = data }
    }
    func switchMode(_ value: String) {
        guard !busy else { return }
        save(); mode = value; load(); failure = nil; selectedPhoto = nil; photoData = nil
    }
    @MainActor func send() async {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let photo = photoData
        guard !busy, !loadingPhoto, !typed.isEmpty || photo != nil else { return }
        let prompt = typed.isEmpty ? "Проанализируй прикреплённую фотографию." : typed
        let attachment = photo.map { PhotoAttachment(data: "data:image/jpeg;base64," + $0.base64EncodedString()) }
        let prior = Array(messages.suffix(20))
        busy = true; failure = nil; draft = ""
        messages.append(ChatMessage(role: "user", content: prompt + (photo == nil ? "" : "\n📎 Фотография")))
        messages.append(ChatMessage(role: "assistant", content: ""))
        defer { busy = false }
        if photo == nil, let localReply = memoryCommand(prompt) {
            messages[messages.count - 1].content = localReply
            save()
            return
        }
        do {
            var request = URLRequest(url: URL(string: "https://chatgptr-api.onrender.com/api/chat")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(ChatRequest(message: prompt, history: prior, mode: mode, memory: memoryEnabled ? facts : [], attachment: attachment))
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let reply = try JSONDecoder().decode(ChatResponse.self, from: data).reply
            if !reduceMotion {
                let chars = Array(reply)
                let step = max(4, (chars.count + 159) / 160)
                for i in stride(from: step, to: chars.count, by: step) {
                    messages[messages.count - 1].content = String(chars.prefix(i))
                    try await Task.sleep(nanoseconds: 30_000_000)
                }
            }
            messages[messages.count - 1].content = reply
            selectedPhoto = nil; photoData = nil
            save()
        } catch {
            messages.removeLast()
            save()
            failure = "Не удалось получить ответ. Проверь подключение."
        }
    }
}


struct BrandOrb: View {
    let codex: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floating = false
    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.89, green: 0.80, blue: 1), Color(red: 0.48, green: 0.31, blue: 0.85), Color(red: 0.11, green: 0.07, blue: 0.24)], center: .topLeading, startRadius: 0, endRadius: 125))
                .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
            Ellipse().stroke(.purple.opacity(0.55), lineWidth: 1)
                .frame(width: 126, height: 43).rotationEffect(.degrees(-28))
            Image(systemName: codex ? "command" : "sparkle")
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .white.opacity(0.7), radius: 8)
        }
        .frame(width: 106, height: 106)
        .shadow(color: .purple.opacity(floating ? 0.5 : 0.24), radius: 24)
        .offset(y: floating ? -6 : 0)
        .accessibilityHidden(true)
        .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) { floating = true } } }
        .onDisappear { floating = false }
    }
}

struct ThinkingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false
    var body: some View {
        Circle().fill(Color.secondary)
            .frame(width: 11, height: 11)
            .scaleEffect(pulsing ? 1.15 : 0.8)
            .opacity(pulsing ? 1 : 0.55)
            .padding(.vertical, 9)
            .accessibilityLabel("Думаю")
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) { pulsing = true } } }
            .onDisappear { pulsing = false }
    }
}


struct LaunchRoot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSplash = true
    @State private var logoVisible = false
    var body: some View {
        ZStack {
            ChatScreen()
            if showSplash && !reduceMotion {
                ZStack {
                    RadialGradient(colors: [Color(red: 0.19, green: 0.12, blue: 0.30), Color(red: 0.035, green: 0.04, blue: 0.07)], center: .center, startRadius: 0, endRadius: 320)
                        .ignoresSafeArea()
                    BrandOrb(codex: false)
                        .scaleEffect(logoVisible ? 1 : 0.76)
                        .opacity(logoVisible ? 1 : 0)
                }
                .transition(.opacity)
                .accessibilityHidden(true)
                .zIndex(1)
            }
        }
        .task {
            guard showSplash else { return }
            if reduceMotion { showSplash = false; return }
            withAnimation(.easeOut(duration: 0.42)) { logoVisible = true }
            try? await Task.sleep(nanoseconds: 950_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { showSplash = false }
        }
    }
}
