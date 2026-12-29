import SwiftOpenAI
import Foundation

typealias ConversationResponseProvider = (
    [ChatCompletionParameters.Message],
    ResponseFormat
) async throws -> String

class ConversationBot: ConversationFeedbackReporting {
    
    private let options: Options
    private let responseProvider: ConversationResponseProvider
    private let recentScenarioStore: RecentConversationScenarioStore
    
    private var history: [ChatCompletionParameters.Message]
    private var scenario: ConversationScenario?
    private var lastTutorMessage: String?
    var onFeedback: ((ConversationFeedback) -> Void)?
    
    init(
        options: Options,
        responseProvider: @escaping ConversationResponseProvider = { messages, responseFormat in
            try await ChatGptClient.client.getRawResponse(
                messages: messages,
                responseFormat: responseFormat
            )
        },
        recentScenarioStore: RecentConversationScenarioStore = RecentConversationScenarioStore()
    ) {
        self.options = options
        self.responseProvider = responseProvider
        self.recentScenarioStore = recentScenarioStore
        self.history = []
    }
    
    public func getInitialPrompt() async throws -> [ChatBotMessage]? {
        guard let destination = options.resolvedConversationDestination else {
            throw ConversationScenarioError.destinationUnavailable
        }

        let scenarioRequest = ConversationPromptBuilder.scenarioRequest(
            setting: options.conversationSetting,
            destination: destination,
            learningLanguage: options.learningLanguage.label,
            nativeLanguage: options.nativeLanguage.label,
            level: options.level,
            recentScenarios: recentScenarioStore.recentScenarios
        )
        let generationMessages = [
            ChatCompletionParameters.Message(
                role: .system,
                content: .text(ConversationPromptBuilder.scenarioSystemPrompt)
            ),
            ChatCompletionParameters.Message(role: .user, content: .text(scenarioRequest))
        ]
        let response = try await responseProvider(generationMessages, .jsonObject)
        let generatedScenario = try JSONDecoder().decode(
            ConversationScenario.self,
            from: Data(response.utf8)
        )

        guard generatedScenario.setting == options.conversationSetting else {
            throw ConversationScenarioError.settingDoesNotMatchSelection
        }
        guard generatedScenario.destination == destination else {
            throw ConversationScenarioError.destinationDoesNotMatchSelection
        }

        scenario = generatedScenario
        history = [
            .init(
                role: .system,
                content: .text(
                    ConversationPromptBuilder.rolePlaySystemPrompt(
                        scenario: generatedScenario,
                        learningLanguage: options.learningLanguage.label,
                        level: options.level
                    )
                )
            ),
            .init(role: .assistant, content: .text(generatedScenario.openingLine))
        ]
        lastTutorMessage = generatedScenario.openingLine
        recentScenarioStore.record(generatedScenario)

        let contextCard = """
        \(generatedScenario.setting.title) · \(generatedScenario.destination.name), \(generatedScenario.destination.country)
        \(generatedScenario.context)
        \(generatedScenario.learnerGoal)
        """
        return [
            ChatBotMessage(message: contextCard, language: options.nativeLanguage.value),
            ChatBotMessage(message: generatedScenario.openingLine, language: options.learningLanguage.value)
        ]
    }
    
    public func getAnswer(for userInput: String) async throws -> [ChatBotMessage]? {
        try await getAnswer(for: userInput, turnID: UUID())
    }

    func getAnswer(for userInput: String, turnID: UUID) async throws -> [ChatBotMessage]? {
        let evaluationMessages = analysisMessages(for: userInput)
        let responseProvider = self.responseProvider
        let feedbackHandler = self.onFeedback

        let userMessage = ChatCompletionParameters.Message(
            role: .user,
            content: .text(userInput)
        )
        let rolePlayMessages = self.history + [userMessage]
        let response = try await responseProvider(rolePlayMessages, .text)

        self.history = rolePlayMessages + [
            .init(role: .assistant, content: .text(response))
        ]
        self.lastTutorMessage = response

        Task {
            do {
                let rawEvaluation = try await responseProvider(evaluationMessages, .jsonObject)
                let evaluation = try JSONDecoder().decode(
                    ConversationAnalysisResponse.self,
                    from: Data(rawEvaluation.utf8)
                )
                guard let feedback = Self.feedback(
                    from: evaluation,
                    learnerInput: userInput,
                    turnID: turnID
                ) else {
                    return
                }
                feedbackHandler?(feedback)
            } catch {
                // Evaluation is best-effort; it must not affect the role-play reply.
            }
        }

        return [
            ChatBotMessage(message: response, language: options.learningLanguage.value),
        ]
    }
    
    private func analysisMessages(for userInput: String) -> [ChatCompletionParameters.Message] {
        let analysis = replaceVariables(prompt: self.options.conversationAnalysisPrompt, answer: userInput)
        return self.history + [ .init(role: .user, content: .text(analysis)) ]
    }

    private static func feedback(
        from response: ConversationAnalysisResponse,
        learnerInput: String,
        turnID: UUID
    ) -> ConversationFeedback? {
        let classification = response.classification.uppercased()
        guard ["CONTEXT_ERROR", "GRAMMAR_ERROR", "NON_SENSE"].contains(classification) else {
            return nil
        }

        let summary = response.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let explanation = response.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty, !explanation.isEmpty else { return nil }

        let suggestion = response.suggestion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let suggestionHiragana = response.suggestionHiragana?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let suggestionTranslation = response.suggestionTranslation?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ConversationFeedback(
            turnID: turnID,
            learnerInput: learnerInput,
            classification: classification,
            summary: summary,
            explanation: explanation,
            suggestion: suggestion?.isEmpty == true ? nil : suggestion,
            suggestionHiragana: suggestionHiragana?.isEmpty == true ? nil : suggestionHiragana,
            suggestionTranslation: suggestionTranslation?.isEmpty == true ? nil : suggestionTranslation
        )
    }
    
    func getResponseLanguage() -> String {
        return self.options.learningLanguage.value
    }
    
    private func replaceVariables(prompt: String, answer: String?) -> String {
        return prompt.replacingOccurrences(of: "{{.LearningLanguage}}", with: self.options.learningLanguage.label)
                     .replacingOccurrences(of: "{{.NativeLanguage}}", with: self.options.nativeLanguage.label)
                     .replacingOccurrences(of: "{{.Level}}", with: self.options.level)
                     .replacingOccurrences(of: "{{.Answer}}", with: answer ?? "")
                     .replacingOccurrences(of: "{{.Setting}}", with: scenario?.setting.title ?? "")
                     .replacingOccurrences(of: "{{.Destination}}", with: scenario.map { "\($0.destination.name), \($0.destination.country)" } ?? "")
                     .replacingOccurrences(of: "{{.Setup}}", with: scenario?.context ?? "")
                     .replacingOccurrences(of: "{{.Persona}}", with: scenario?.persona ?? "")
                     .replacingOccurrences(of: "{{.LearnerGoal}}", with: scenario?.learnerGoal ?? "")
                     .replacingOccurrences(of: "{{.LastTutorMessage}}", with: lastTutorMessage ?? "")
    }
    
}
