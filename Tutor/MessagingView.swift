import SwiftUI
import AVFoundation
import SwiftOpenAI
import Foundation

private final class ConversationFeedbackStore: ObservableObject {
    @Published private(set) var feedbackByTurnID: [UUID: ConversationFeedback] = [:]

    func receive(_ feedback: ConversationFeedback) {
        DispatchQueue.main.async {
            self.feedbackByTurnID[feedback.turnID] = feedback
        }
    }
}

enum ChatMessageType {
    case system
    case user
    case error
}

struct ChatMessage {
    let id: UUID
    let text: String
    let type: ChatMessageType
    var tokenizedWords: [TokenizedWord]
    let language: String
    
    init(text: String, language: String, type: ChatMessageType) {
        self.id = UUID()
        self.text = text
        self.type = type
        self.tokenizedWords = []
        self.language = language
    }
    
    init(text: String, language: String, type: ChatMessageType, tokenizedWords: [TokenizedWord]) {
        self.id = UUID()
        self.text = text
        self.type = type
        self.tokenizedWords = tokenizedWords
        self.language = language
    }
}

struct MessagingView: View {
    @EnvironmentObject var options: Options
    
    @State private var messageText: String = ""
    @State private var chatHistory: [ChatMessage] = []
    @State private var isLoadingMessage = true
    @State private var retryableBotStartupFailed = false
    @State private var failedRetryableTurnID: UUID?
    @State private var previousChatSize = 0
    @State private var finishedPlayingMessages = false;
    @State private var autoTranscribe = false;
    @State private var selectedFeedback: ConversationFeedback?
    @StateObject private var feedbackStore = ConversationFeedbackStore()
    @StateObject private var audioTranscriber = AudioTranscriber()
    @StateObject private var audioSpeaker = AudioSpeaker()
    
    private let chatBot: ChatBot
    private let tools: Tools
    private let autoPlayEnabled: Bool
    private let tokenizeTextEnabled: Bool
    private var autoContinueEnabled: Bool

    private var isConversationBot: Bool {
        chatBot is ConversationFeedbackReporting
    }

    private var isRetryableBot: Bool {
        chatBot is RetryableChatBot
    }
    
    init(bot: ChatBot,
         tools: Tools,
         autoPlayEnabled: Bool,
          tokenizeTextEnabled: Bool,
          autoContinueEnabled: Bool,
          autoTranscribe: Bool) {
        self.chatBot = bot
        self.tools = tools
        self.autoPlayEnabled = autoPlayEnabled
        self.tokenizeTextEnabled = tokenizeTextEnabled
        self.autoContinueEnabled = autoContinueEnabled
        self.autoTranscribe = autoTranscribe
    }
    
    var body: some View {
        VStack {
            if isRetryableBot && chatHistory.isEmpty {
                if retryableBotStartupFailed {
                    retryableBotStartupRetryView
                } else {
                    chatScrollView
                }
            } else {
                chatScrollView
                inputBar
                    .disabled(failedRetryableTurnID != nil)
            }
        }
        .task {
            attachFeedbackHandler()
            if chatHistory.isEmpty {
                await fetchInitialMessage()
            }
        }
        .sheet(item: $selectedFeedback) { feedback in
            ConversationFeedbackDetailView(feedback: feedback)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: audioTranscriber.transcribedAudio) {
            self.messageText = audioTranscriber.transcribedAudio
        }
    }
    
    private var chatScrollView: some View {
        ScrollViewReader { value in
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(chatHistory, id: \.id) { message in
                        chatBubble(for: message)
                            .id(message.id)
                    }

                    if failedRetryableTurnID != nil {
                        HStack {
                            Text(isLoadingMessage ? "Retrying response…" : "Couldn't get a reply.")
                                .foregroundColor(.secondary)
                            Spacer()
                            if !isLoadingMessage {
                                Button("Retry response") {
                                    Task {
                                        await retryFailedRetryableTurn()
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                        .id("failed-retryable-turn")
                    }

                    if isLoadingMessage {
                        MessageView(
                            text: "...",
                            tokenizedWords: [],
                            isCurrentUser: false
                        )
                    }
                }
            }
            .onChange(of: chatHistory.count) {
                value.scrollTo(chatHistory.last?.id, anchor: .bottom)
                let newMessages = Array(chatHistory[previousChatSize..<chatHistory.count])
                previousChatSize = chatHistory.count
                        
                if (autoPlayEnabled && chatHistory.last?.type == .system) {
                    finishedPlayingMessages = false
                    Task {
                        for message in newMessages {
                            while (audioSpeaker.isPlaying) {
                                try? await Task.sleep(nanoseconds: 5_000_000_000)
                            }
                            if message.type == .system {
                                await audioSpeaker.textToSpeech(language: message.language, text: message.text)
                            }
                        }
                        while (audioSpeaker.isPlaying) {
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                        }
                        finishedPlayingMessages = true
                    }
                }
            }
            .onChange(of: failedRetryableTurnID) {
                if failedRetryableTurnID != nil {
                    value.scrollTo("failed-retryable-turn", anchor: .bottom)
                }
            }
            .onChange(of: finishedPlayingMessages) {
                if (finishedPlayingMessages && autoContinueEnabled) {
                    Task {
                        await sendMessage()
                    }
                }
                if (finishedPlayingMessages && autoTranscribe) {
                    Task {
                        do {
                            try await toggleRecording()
                        } catch {
                            print("Recording error: \(error)")
                        }
                    }
                }
            }
            .onChange(of: audioTranscriber.isTranscribing) {
                if (autoTranscribe &&
                    !audioTranscriber.isTranscribing &&
                    !audioTranscriber.isRecording &&
                    finishedPlayingMessages) {
                    Task {
                        await sendMessage()
                    }
                }
            }
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }

    private var retryableBotStartupRetryView: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.clockwise.circle")
                .font(.largeTitle)
                .foregroundColor(.secondary)

            Text("Couldn't start this practice session")
                .font(.headline)

            Text("Please try again.")
                .foregroundColor(.secondary)

            Button("Retry") {
                Task {
                    await fetchInitialMessage()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    @ViewBuilder
    private func chatBubble(for message: ChatMessage) -> some View {
        if message.type == .system {
            MessageView(
                text: message.text,
                tokenizedWords: message.tokenizedWords,
                isCurrentUser: false,
                onPlayAudio: {
                    Task {
                        await audioSpeaker.textToSpeech(language: message.language, text: message.text)
                    }
                }
            )
        } else {
            VStack(alignment: message.type == .user ? .trailing : .leading, spacing: 4) {
                MessageView(
                    text: message.text,
                    tokenizedWords: message.tokenizedWords,
                    isCurrentUser: message.type == .user
                )

                if message.type == .user,
                   let feedback = feedbackStore.feedbackByTurnID[message.id] {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(feedback.summary)
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Button("View feedback") {
                            selectedFeedback = feedback
                        }
                        .font(.caption)
                    }
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(
                maxWidth: .infinity,
                alignment: message.type == .user ? .trailing : .leading
            )
        }
    }

    private var inputBar: some View {
        VStack {
            TextField("Type a message...", text: $messageText)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .padding(3)
                .background(Color.white)
                .cornerRadius(10)
                .toolbar {
                    ToolbarItem(placement: .keyboard) {
                        Button("Done") {
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                    }
                }

            HStack {
                sendButton
                recordButton
                stopButton
                toggleAutoTranscribeButton
            }
            .padding()
        }
    }

    private var sendButton: some View {
        Button(action: {
            Task { await sendMessage() }
        }) {
            Image(systemName: "paperplane.fill")
                .font(.title)
                .padding()
                .background(Color.blue)
                .foregroundColor(.white)
                .clipShape(Circle())
        }
        .disabled(isLoadingMessage)
        .padding(.leading, 8)
    }

    private var recordButton: some View {
        Button(action: {
            Task {
                do {
                    try await toggleRecording()
                } catch {
                    print("Recording error: \(error)")
                }
            }
        }) {
            Image(systemName: audioTranscriber.isRecording ? "stop.circle.fill" : "mic.fill")
                .font(.title)
                .padding()
                .background(audioTranscriber.isTranscribing ? Color.gray : Color.red)
                .foregroundColor(.white)
                .clipShape(Circle())
        }
        .disabled(audioTranscriber.isTranscribing)
        .padding(.leading, 8)
    }

    private var stopButton: some View {
        Group {
            if audioSpeaker.isPlaying {
                Button(action: {
                    stopSpeaking()
                }) {
                    Image(systemName: "stop.circle.fill")
                        .font(.title)
                        .padding()
                        .background(Color.red)
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
                .padding(.leading, 8)
            }
        }
    }

    private var toggleAutoTranscribeButton: some View {
        Button(action: {
            toggleAutoTranscribe()
        }) {
            Image(systemName: autoTranscribe ? "message.badge.waveform.fill" : "message.badge.waveform")
                .font(.title)
                .padding()
                .background(Color.blue)
                .foregroundColor(.white)
                .clipShape(Circle())
        }
        .padding(.leading, 8)
    }
    
    @MainActor
    private func fetchInitialMessage() async {
        let deferTokenization = isConversationBot
        isLoadingMessage = true
        retryableBotStartupFailed = false

        let messages = await getSystemResponse(fetchMessagesFunction: {
            let prompt = try await chatBot.getInitialPrompt()
            if isConversationBot {
                return prompt
            }
            if let prompt {
                return prompt
            } else {
                return []
            }
        }, deferTokenization: deferTokenization)

        if isRetryableBot &&
            (messages.isEmpty || messages.contains(where: { $0.type == .error })) {
            retryableBotStartupFailed = true
            isLoadingMessage = false
            return
        }

        chatHistory += messages
        isLoadingMessage = false
        if deferTokenization {
            tokenizeMessages(messages)
        }
    }

    private func attachFeedbackHandler() {
        guard let feedbackBot = chatBot as? ConversationFeedbackReporting else { return }
        let feedbackStore = self.feedbackStore
        feedbackBot.onFeedback = { [weak feedbackStore] feedback in
            feedbackStore?.receive(feedback)
        }
    }
    
    @MainActor
    private func sendMessage() async {
        guard !isLoadingMessage, failedRetryableTurnID == nil else { return }

        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let userInput = messageText
        let userMessage = ChatMessage(
            text: userInput,
            language: chatBot.getResponseLanguage(),
            type: .user
        )
        chatHistory.append(userMessage)
        isLoadingMessage = true
        messageText = ""

        let deferTokenization = chatBot is ConversationFeedbackReporting
        let messages = await getSystemResponse(fetchMessagesFunction: {
            if let retryableBot = chatBot as? RetryableChatBot {
                return try await retryableBot.getAnswer(for: userInput, turnID: userMessage.id)
            }
            return try await chatBot.getAnswer(for: userInput)
        }, deferTokenization: deferTokenization)
        if isRetryableBot && messages.contains(where: { $0.type == .error }) {
            failedRetryableTurnID = userMessage.id
        } else {
            chatHistory += messages
            if isRetryableBot {
                failedRetryableTurnID = nil
            }
        }
        isLoadingMessage = false
        if deferTokenization {
            tokenizeMessages(messages)
        }
    }

    @MainActor
    private func retryFailedRetryableTurn() async {
        guard
            !isLoadingMessage,
            let turnID = failedRetryableTurnID,
            let userMessage = chatHistory.first(where: { $0.id == turnID }),
            let retryableBot = chatBot as? RetryableChatBot
        else {
            return
        }

        isLoadingMessage = true
        let messages = await getSystemResponse(fetchMessagesFunction: {
            try await retryableBot.getAnswer(for: userMessage.text, turnID: userMessage.id)
        }, deferTokenization: true)

        guard !messages.contains(where: { $0.type == .error }) else {
            isLoadingMessage = false
            return
        }

        chatHistory += messages
        failedRetryableTurnID = nil
        isLoadingMessage = false
        tokenizeMessages(messages)
    }
    
    private func tokenizeMessages(_ messages: [ChatMessage]) {
        for message in messages where
            message.type == .system && message.language == options.learningLanguage.value {
            Task { @MainActor in
                guard let words = try? await tools.getTokenizedResponse(response: message.text),
                      let index = chatHistory.firstIndex(where: { $0.id == message.id }) else {
                    return
                }
                chatHistory[index].tokenizedWords = words
            }
        }
    }

    private func getSystemResponse(
        fetchMessagesFunction: @escaping () async throws -> [ChatBotMessage]?,
        deferTokenization: Bool = false
    ) async -> [ChatMessage] {
        do {
            let messages = try await fetchMessagesFunction()
            if let messages {
                var chatMessages: [ChatMessage] = []
                for message in messages {
                    let shouldTokenize = tokenizeTextEnabled && message.language == options.learningLanguage.value
                    let tokenizedWords = shouldTokenize && !deferTokenization
                        ? try await self.tools.getTokenizedResponse(response: message.message)
                        : nil
                    let chatMessage = ChatMessage(text: message.message, language: message.language, type: .system, tokenizedWords: tokenizedWords ?? [])
                    chatMessages.append(chatMessage)
                }
                return chatMessages
            } else {
                return [ChatMessage(text: "Failed to get response", language: "en", type: ChatMessageType.error)]
            }
        } catch APIError.responseUnsuccessful(let description, let statusCode) {
            return [ChatMessage(text: "OpenAI Error: status=\(statusCode) description=\(description)", language: "en", type: ChatMessageType.error)]
        } catch {
            return [ChatMessage(text: "Unknown error: error=\(error)", language: "en", type: ChatMessageType.error)]
        }
    }
               
    private func toggleRecording() async throws {
        if (audioTranscriber.isRecording) {
            audioTranscriber.stopRecording()
            await audioTranscriber.transcribeAudio(language: chatBot.getResponseLanguage())
        } else {
            await audioTranscriber.startRecording(language: chatBot.getResponseLanguage())
        }
    }
    
    private func stopSpeaking() {
        self.audioSpeaker.stopAudio()
    }
    
    private func toggleAutoTranscribe() {
        self.autoTranscribe = !autoTranscribe
    }

}

private struct ConversationFeedbackDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let feedback: ConversationFeedback

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your response")
                            .font(.headline)
                        Text(feedback.learnerInput)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text(feedback.classification.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(feedback.summary)
                            .font(.headline)
                        Text(feedback.explanation)
                    }

                    if let suggestion = feedback.suggestion {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text(suggestionTitle)
                                .font(.headline)
                            Text(suggestion)

                            if let hiragana = feedback.suggestionHiragana {
                                Text("Hiragana")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                Text(hiragana)
                            }

                            if let translation = feedback.suggestionTranslation {
                                Text("Translation")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                Text(translation)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var suggestionTitle: String {
        feedback.classification == "GRAMMAR_ERROR"
            ? "Suggested correction"
            : "One possible reply"
    }
}

struct MessagingView_Previews: PreviewProvider {
    
    static var previews: some View {
        MessagingView(
            bot: ListeningPracticeBot(
                options: Options()
            ),
            tools: Tools(
                options: Options()
            ),
            autoPlayEnabled: true,
            tokenizeTextEnabled: false,
            autoContinueEnabled: true,
            autoTranscribe: false
        ).environmentObject(Options())
    }
    
}
