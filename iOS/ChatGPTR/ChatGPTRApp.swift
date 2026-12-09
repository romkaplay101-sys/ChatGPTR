import UIKit
import SwiftUI
import Foundation

struct ChatMessage: Codable, Identifiable {
    var id = UUID()
    let role: String
    var content: String
}
struct ChatRequest: Encodable {
    let message: String
    let history: [ChatMessage]
    let mode: String
    let memory: [String]
}
struct ChatResponse: Decodable { let reply: String }

@main
struct ChatGPTRApp: App {
    var body: some Scene { WindowGroup { ChatScreen() } }
}

struct ChatScreen: View {
    @AppStorage("nativeMode") private var mode = "chat"
    @AppStorage("nativeChatHistory") private var chatData = Data()
    @AppStorage("nativeCodexHistory") private var codexData = Data()
    @AppStorage("nativeMemoryEnabled") private var memoryEnabled = true
    @AppStorage("nativeLongMemory") private var memoryData = Data()
    @State private var showMemory = false
    @State private var newFact = ""
    @State private var confirmClearMemory = false
    @State private var draft = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var messages: [ChatMessage] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var name: String { mode == "codex" ? "CodexR" : "ChatGPTR" }
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if messages.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: mode == "codex" ? "command" : "sparkle")
                                .font(.system(size: 48)).foregroundStyle(.white)
                                .frame(width: 100, height: 100)
                                .background(.purple.gradient, in: Circle())
                            Text("Добро пожаловать в " + name).font(.title2.bold())
                            Text("С чего начнём?").foregroundStyle(.secondary)
                        }.padding(.top, 70)
                    }
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(messages) { m in
                            HStack {
                                if m.role == "user" { Spacer(minLength: 45) }
                                VStack(alignment: .leading, spacing: 8) {
                                    if m.role == "assistant" {
                                        if m.content.isEmpty { ProgressView().accessibilityLabel("Думаю") }
                                        else {
                                            Text((try? AttributedString(markdown: m.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(m.content))
                                                .textSelection(.enabled)
                                            if !busy {
                                                Button { UIPasteboard.general.string = m.content } label: { Image(systemName: "doc.on.doc") }
                                                    .foregroundStyle(.secondary).accessibilityLabel("Копировать ответ")
                                            }
                                        }
                                    } else {
                                        Text(m.content).textSelection(.enabled).padding(12)
                                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
                                    }
                                }
                                if m.role == "assistant" { Spacer(minLength: 0) }
                            }.id(m.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding()
                }
                .onChange(of: messages.count) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .safeAreaInset(edge: .bottom) {
                    VStack {
                        if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                        HStack(alignment: .bottom) {
                            TextField("Напиши сообщение…", text: $draft, axis: .vertical)
                                .lineLimit(1...6)
                            Button { Task { await send() } } label: {
                                Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).foregroundStyle(.purple)
                            }.disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }.padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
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
        save(); mode = value; load(); failure = nil
    }
    @MainActor func send() async {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !prompt.isEmpty else { return }
        let prior = Array(messages.suffix(20))
        busy = true; failure = nil; draft = ""
        messages.append(ChatMessage(role: "user", content: prompt))
        messages.append(ChatMessage(role: "assistant", content: ""))
        defer { busy = false }
        if let localReply = memoryCommand(prompt) {
            messages[messages.count - 1].content = localReply
            save()
            return
        }
        do {
            var request = URLRequest(url: URL(string: "https://chatgptr-api.onrender.com/api/chat")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(ChatRequest(message: prompt, history: prior, mode: mode, memory: memoryEnabled ? facts : []))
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
            save()
        } catch {
            messages.removeLast()
            save()
            failure = "Не удалось получить ответ. Проверь подключение."
        }
    }
}
