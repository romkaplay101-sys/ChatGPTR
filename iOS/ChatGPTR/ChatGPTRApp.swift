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
        do {
            var request = URLRequest(url: URL(string: "https://chatgptr-api.onrender.com/api/chat")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(ChatRequest(message: prompt, history: prior, mode: mode))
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
