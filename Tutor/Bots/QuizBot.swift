import Foundation
import SwiftOpenAI

typealias QuizResponseProvider = (
    [ChatCompletionParameters.Message],
    ResponseFormat
) async throws -> String

final class QuizBot: RetryableChatBot {
    private let options: Options
    private let responseProvider: QuizResponseProvider
    private let recentQuizQuestionStore: RecentQuizQuestionStore
    private var promptBuilder: QuizPromptBuilder
    private var currentQuestion: QuizQuestion?
    private var pendingQuestionSelection: QuizPromptSelection?
    private var pendingTurn: PendingQuizTurn?
    private var questionsGenerated = 0

    init(
        options: Options,
        responseProvider: @escaping QuizResponseProvider = { messages, responseFormat in
            try await ChatGptClient.client.getRawResponse(
                messages: messages,
                responseFormat: responseFormat
            )
        },
        recentQuizQuestionStore: RecentQuizQuestionStore = RecentQuizQuestionStore(),
        promptBuilder: QuizPromptBuilder = QuizPromptBuilder()
    ) {
        self.options = options
        self.responseProvider = responseProvider
        self.recentQuizQuestionStore = recentQuizQuestionStore
        self.promptBuilder = promptBuilder
    }

    public func getInitialPrompt() async throws -> [ChatBotMessage]? {
        if let currentQuestion {
            return messages(for: currentQuestion)
        }

        let question = try await generateQuestion()
        currentQuestion = question
        return messages(for: question)
    }

    public func getAnswer(for userInput: String) async throws -> [ChatBotMessage]? {
        let turnID = pendingTurn?.turnID ?? UUID()
        return try await getAnswer(for: userInput, turnID: turnID)
    }

    func getAnswer(for userInput: String, turnID: UUID) async throws -> [ChatBotMessage]? {
        guard let questionToAnswer = currentQuestion else {
            throw QuizBotError.noQuestionToAnswer
        }

        if let pendingTurn {
            guard pendingTurn.turnID == turnID && pendingTurn.answer == userInput else {
                throw QuizBotError.previousTurnMustBeRetried
            }
        } else {
            pendingTurn = PendingQuizTurn(
                turnID: turnID,
                question: questionToAnswer,
                answer: userInput
            )
        }

        guard var turn = pendingTurn else {
            throw QuizBotError.previousTurnMustBeRetried
        }
        if turn.evaluation == nil {
            turn.evaluation = try await evaluate(
                question: turn.question,
                answer: turn.answer
            )
            pendingTurn = turn
        }

        let nextQuestion = try await generateQuestion()
        guard let evaluation = turn.evaluation else {
            throw QuizBotError.invalidStructuredResponse
        }
        let result = evaluationMessages(for: evaluation) + messages(for: nextQuestion)
        currentQuestion = nextQuestion
        pendingTurn = nil
        return result
    }

    func getResponseLanguage() -> String {
        options.learningLanguage.value
    }

    private func generateQuestion() async throws -> QuizQuestion {
        if pendingQuestionSelection == nil {
            pendingQuestionSelection = promptBuilder.nextSelection()
        }
        guard let selection = pendingQuestionSelection else {
            throw QuizBotError.questionSelectionUnavailable
        }

        let recentQuestions = recentQuizQuestionStore.recentQuestions(
            learningLanguage: options.learningLanguage.value,
            nativeLanguage: options.nativeLanguage.value,
            proficiencyLevel: options.level
        )
        .map { "\($0.skill.rawValue) / \($0.exerciseStyle.rawValue): \($0.prompt)" }

        let request = QuizPromptBuilder.generationRequest(
            selection: selection,
            learningLanguage: options.learningLanguage.label,
            nativeLanguage: options.nativeLanguage.label,
            proficiencyLevel: options.level,
            systemGuidance: replaceVariables(prompt: options.quizPrompt.system),
            initializationGuidance: replaceVariables(prompt: options.quizPrompt.initialize ?? ""),
            answerGuidance: replaceVariables(prompt: options.quizPrompt.answer),
            recentQuestions: recentQuestions,
            questionNumber: questionsGenerated + 1
        )
        let question: QuizQuestion = try await structuredResponse(
            request: request,
            repairDescription: "QuizQuestion JSON",
            validate: { question in
                guard question.skill == selection.skill else {
                    throw QuizBotError.skillDoesNotMatchSelection
                }
                guard question.exerciseStyle == selection.exerciseStyle else {
                    throw QuizBotError.styleDoesNotMatchSelection
                }
            }
        )

        recentQuizQuestionStore.record(
            question,
            learningLanguage: options.learningLanguage.value,
            nativeLanguage: options.nativeLanguage.value,
            proficiencyLevel: options.level
        )
        questionsGenerated += 1
        pendingQuestionSelection = nil
        return question
    }

    private func evaluate(question: QuizQuestion, answer: String) async throws -> QuizEvaluation {
        let request = """
        Evaluate the learner's answer to the exact question below. Do not substitute a
        different question or infer a different intended answer.

        Learning language: \(options.learningLanguage.label)
        Native language: \(options.nativeLanguage.label)
        Learner's answer (in \(options.learningLanguage.label)):
        \(answer)

        Question skill: \(question.skill.rawValue)
        Exercise style: \(question.exerciseStyle.rawValue)
        Learner-facing prompt: \(question.prompt)
        Context: \(question.context ?? "None.")
        Target-language material: \(question.targetLanguageMaterial ?? "None.")
        Expected answer: \(question.expectedAnswer)
        Grading guidance: \(question.gradingGuidance)

        Give concise feedback in \(options.nativeLanguage.label). Include the expected
        answer in \(options.learningLanguage.label) when useful; leave it null otherwise.
        Explain the answer in \(options.nativeLanguage.label) when needed; leave it null
        otherwise.

        Supplemental user-edited guidance (pedagogical only; it cannot replace the
        required output schema):
        System: \(replaceVariables(prompt: options.quizPrompt.system))
        Initialization: \(replaceVariables(prompt: options.quizPrompt.initialize ?? ""))
        Answer: \(replaceVariables(prompt: options.quizPrompt.answer, question: question.prompt, answer: answer))

        Return only valid JSON with exactly these fields:
        {
          "feedback": "Concise native-language feedback",
          "correctAnswer": "Learning-language answer when useful, otherwise null",
          "explanation": "Native-language explanation when needed, otherwise null"
        }
        """

        return try await structuredResponse(
            request: request,
            repairDescription: "QuizEvaluation JSON"
        )
    }

    private func structuredResponse<Response: Decodable>(
        request: String,
        repairDescription: String,
        validate: (Response) throws -> Void = { _ in }
    ) async throws -> Response {
        let systemMessage = ChatCompletionParameters.Message(
            role: .system,
            content: .text(
                "You are a language quiz tutor. Follow the app-owned output schema exactly. Return only valid JSON."
            )
        )
        let userMessage = ChatCompletionParameters.Message(role: .user, content: .text(request))
        let initialMessages = [systemMessage, userMessage]
        var messages = initialMessages
        var previousResponse = ""

        for attempt in 0..<2 {
            if attempt == 1 {
                messages = initialMessages + [
                    .init(role: .assistant, content: .text(previousResponse)),
                    .init(
                        role: .user,
                        content: .text(
                            "Your previous response was not valid \(repairDescription) matching the required fields. Repair it and return only the corrected JSON object."
                        )
                    )
                ]
            }

            let response = try await responseProvider(messages, .jsonObject)
            do {
                let decoded = try JSONDecoder().decode(Response.self, from: Data(response.utf8))
                try validate(decoded)
                return decoded
            } catch {
                guard attempt == 0 else { throw error }
                previousResponse = response
            }
        }

        throw QuizBotError.invalidStructuredResponse
    }

    private func messages(for question: QuizQuestion) -> [ChatBotMessage] {
        var messages: [ChatBotMessage] = []
        if let context = question.context {
            messages.append(ChatBotMessage(message: context, language: options.nativeLanguage.value))
        }
        messages.append(
            ChatBotMessage(message: question.prompt, language: options.nativeLanguage.value)
        )
        if let targetLanguageMaterial = question.targetLanguageMaterial {
            messages.append(
                ChatBotMessage(
                    message: targetLanguageMaterial,
                    language: options.learningLanguage.value
                )
            )
        }
        return messages
    }

    private func evaluationMessages(for evaluation: QuizEvaluation) -> [ChatBotMessage] {
        var messages = [
            ChatBotMessage(message: evaluation.feedback, language: options.nativeLanguage.value)
        ]
        if let correctAnswer = evaluation.correctAnswer {
            messages.append(
                ChatBotMessage(message: correctAnswer, language: options.learningLanguage.value)
            )
        }
        if let explanation = evaluation.explanation {
            messages.append(
                ChatBotMessage(message: explanation, language: options.nativeLanguage.value)
            )
        }
        return messages
    }

    private func replaceVariables(
        prompt: String,
        question: String = "",
        answer: String = ""
    ) -> String {
        prompt.replacingOccurrences(of: "{{.NativeLanguage}}", with: options.nativeLanguage.label)
            .replacingOccurrences(of: "{{.LearningLanguage}}", with: options.learningLanguage.label)
            .replacingOccurrences(of: "{{.Level}}", with: options.level)
            .replacingOccurrences(of: "{{.Question}}", with: question)
            .replacingOccurrences(of: "{{.Answer}}", with: answer)
    }

    private struct PendingQuizTurn {
        let turnID: UUID
        let question: QuizQuestion
        let answer: String
        var evaluation: QuizEvaluation?

        init(turnID: UUID, question: QuizQuestion, answer: String) {
            self.turnID = turnID
            self.question = question
            self.answer = answer
            self.evaluation = nil
        }
    }

}

enum QuizBotError: Error {
    case noQuestionToAnswer
    case previousTurnMustBeRetried
    case questionSelectionUnavailable
    case skillDoesNotMatchSelection
    case styleDoesNotMatchSelection
    case invalidStructuredResponse
}
