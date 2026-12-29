import XCTest
@testable import Tutor

final class QuizModelTests: XCTestCase {
    func testDecodesCompleteQuizQuestion() throws {
        let json = """
        {
          "skill": "vocabulary",
          "exerciseStyle": "completeSentence",
          "prompt": "Complete the sentence in Japanese.",
          "context": "A friend is asking about lunch.",
          "targetLanguageMaterial": "昼ご飯を___。",
          "expectedAnswer": "食べます",
          "gradingGuidance": "Accept a natural present-tense verb."
        }
        """.data(using: .utf8)!

        let question = try JSONDecoder().decode(QuizQuestion.self, from: json)

        XCTAssertEqual(question.skill, .vocabulary)
        XCTAssertEqual(question.exerciseStyle, .completeSentence)
        XCTAssertEqual(question.prompt, "Complete the sentence in Japanese.")
        XCTAssertEqual(question.context, "A friend is asking about lunch.")
        XCTAssertEqual(question.targetLanguageMaterial, "昼ご飯を___。")
        XCTAssertEqual(question.expectedAnswer, "食べます")
        XCTAssertEqual(question.gradingGuidance, "Accept a natural present-tense verb.")
    }

    func testRejectsQuizQuestionWithMissingRequiredField() {
        let json = """
        {
          "skill": "reading",
          "exerciseStyle": "readForMeaning",
          "prompt": "Read this message.",
          "expectedAnswer": "The shop is closed."
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode(QuizQuestion.self, from: json))
    }

    func testRejectsQuizQuestionWithBlankRequiredField() {
        let json = """
        {
          "skill": "grammar",
          "exerciseStyle": "correctSentence",
          "prompt": "   ",
          "expectedAnswer": "学校に行きます。",
          "gradingGuidance": "Check the destination particle."
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode(QuizQuestion.self, from: json))
    }

    func testRejectsUnsupportedQuizSkill() {
        let json = """
        {
          "skill": "translation",
          "exerciseStyle": "completeSentence",
          "prompt": "Complete the sentence.",
          "expectedAnswer": "答え",
          "gradingGuidance": "Check the answer."
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode(QuizQuestion.self, from: json))
    }

    func testListeningReadingAndPronunciationQuestionsRequireTargetLanguageMaterial() throws {
        for (skill, style) in [
            (QuizSkill.listening, QuizExerciseStyle.listenForMeaning),
            (.reading, .readForMeaning),
            (.pronunciation, .repeatPhrase)
        ] {
            XCTAssertThrowsError(
                try QuizQuestion(
                    skill: skill,
                    exerciseStyle: style,
                    prompt: "Complete the exercise in Japanese.",
                    expectedAnswer: "答え",
                    gradingGuidance: "Evaluate the learner's response."
                )
            )
        }
    }

    func testDecodesEvaluationAndRejectsBlankFeedback() throws {
        let validJSON = """
        {
          "feedback": "Good use of the particle.",
          "correctAnswer": "駅に行きます。",
          "explanation": "に marks the destination."
        }
        """.data(using: .utf8)!
        let evaluation = try JSONDecoder().decode(QuizEvaluation.self, from: validJSON)

        XCTAssertEqual(evaluation.feedback, "Good use of the particle.")
        XCTAssertEqual(evaluation.correctAnswer, "駅に行きます。")
        XCTAssertEqual(evaluation.explanation, "に marks the destination.")

        let blankFeedbackJSON = """
        {
          "feedback": "   ",
          "correctAnswer": "駅に行きます。",
          "explanation": "に marks the destination."
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try JSONDecoder().decode(QuizEvaluation.self, from: blankFeedbackJSON))
    }
}

final class QuizPromptBuilderTests: XCTestCase {
    func testRotatesThroughEverySkillBeforeRepeatingOne() {
        var builder = QuizPromptBuilder(startingSkill: .vocabulary)

        let selections = (0..<QuizSkill.allCases.count).map { _ in
            builder.nextSelection()
        }

        XCTAssertEqual(selections.map(\.skill), QuizSkill.allCases)
        XCTAssertEqual(Set(selections.map(\.skill)).count, QuizSkill.allCases.count)
    }

    func testVariesExerciseStyleWhenSkillCyclesBack() {
        var builder = QuizPromptBuilder(startingSkill: .vocabulary)

        let firstVocabularySelection = builder.nextSelection()
        for _ in 1..<QuizSkill.allCases.count {
            _ = builder.nextSelection()
        }
        let nextVocabularySelection = builder.nextSelection()

        XCTAssertEqual(firstVocabularySelection.skill, .vocabulary)
        XCTAssertEqual(nextVocabularySelection.skill, .vocabulary)
        XCTAssertNotEqual(firstVocabularySelection.exerciseStyle, nextVocabularySelection.exerciseStyle)
    }

    func testGenerationRequestIncludesSupplementalGuidanceAndRequiredSchema() {
        let request = QuizPromptBuilder.generationRequest(
            selection: QuizPromptSelection(skill: .listening, exerciseStyle: .listenForMeaning),
            learningLanguage: "Japanese",
            nativeLanguage: "English",
            proficiencyLevel: "intermediate",
            systemGuidance: "Keep quizzes encouraging.",
            initializationGuidance: "Avoid personal questions.",
            answerGuidance: "Explain grammar briefly.",
            recentQuestions: ["A recent listening task about ordering tea."]
        )

        XCTAssertTrue(request.contains("Keep quizzes encouraging."))
        XCTAssertTrue(request.contains("Avoid personal questions."))
        XCTAssertTrue(request.contains("Explain grammar briefly."))
        XCTAssertTrue(request.contains("A recent listening task about ordering tea."))
        XCTAssertTrue(request.contains("\"skill\""))
        XCTAssertTrue(request.contains("\"exerciseStyle\""))
        XCTAssertTrue(request.contains("\"expectedAnswer\""))
        XCTAssertTrue(request.contains("\"gradingGuidance\""))
        XCTAssertTrue(request.contains("Japanese"))
        XCTAssertTrue(request.contains("English"))
        XCTAssertTrue(request.contains("intermediate"))
        XCTAssertTrue(request.contains("increase difficulty gradually"))
    }

    func testGenerationRequestPreservesGradualDifficultyProgression() {
        let request = QuizPromptBuilder.generationRequest(
            selection: QuizPromptSelection(skill: .grammar, exerciseStyle: .correctSentence),
            learningLanguage: "Japanese",
            nativeLanguage: "English",
            proficiencyLevel: "beginner",
            systemGuidance: "",
            initializationGuidance: "Do not increase difficulty.",
            answerGuidance: "",
            recentQuestions: [],
            questionNumber: 3
        )

        XCTAssertTrue(request.contains("Question number in this session: 3"))
        XCTAssertTrue(request.localizedCaseInsensitiveContains("increase difficulty gradually"))
        XCTAssertTrue(request.contains("beginner"))
    }
}

final class RecentQuizQuestionStoreTests: XCTestCase {
    func testPersistsQuestionsScopedByLanguagePairAndLevel() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecentQuizQuestionStore(userDefaults: defaults)
        let japaneseQuestion = try makeQuestion(prompt: "Complete the sentence about lunch.")
        let frenchQuestion = try makeQuestion(prompt: "Complete the sentence about the train.")
        store.record(
            japaneseQuestion,
            learningLanguage: "ja",
            nativeLanguage: "en",
            proficiencyLevel: "beginner"
        )
        store.record(
            frenchQuestion,
            learningLanguage: "fr",
            nativeLanguage: "en",
            proficiencyLevel: "intermediate"
        )

        let reloadedStore = RecentQuizQuestionStore(userDefaults: defaults)

        XCTAssertEqual(
            reloadedStore.recentQuestions(
                learningLanguage: "ja",
                nativeLanguage: "en",
                proficiencyLevel: "beginner"
            ).map(\.prompt),
            ["Complete the sentence about lunch."]
        )
        XCTAssertEqual(
            reloadedStore.recentQuestions(
                learningLanguage: "fr",
                nativeLanguage: "en",
                proficiencyLevel: "intermediate"
            ).map(\.prompt),
            ["Complete the sentence about the train."]
        )
        XCTAssertTrue(
            reloadedStore.recentQuestions(
                learningLanguage: "ja",
                nativeLanguage: "fr",
                proficiencyLevel: "beginner"
            ).isEmpty
        )
    }

    func testDeduplicatesNormalizedPromptsWithinTheirScope() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecentQuizQuestionStore(userDefaults: defaults)
        store.record(
            try makeQuestion(prompt: "  Where   is the station? "),
            learningLanguage: "ja",
            nativeLanguage: "en",
            proficiencyLevel: "beginner"
        )
        store.record(
            try makeQuestion(prompt: "where is the station?"),
            learningLanguage: "ja",
            nativeLanguage: "en",
            proficiencyLevel: "beginner"
        )

        let recent = store.recentQuestions(
            learningLanguage: "ja",
            nativeLanguage: "en",
            proficiencyLevel: "beginner"
        )

        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first?.prompt, "where is the station?")
    }

    func testRetainsOnlyTheTwentyMostRecentQuestionDescriptors() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecentQuizQuestionStore(userDefaults: defaults)
        for index in 1...25 {
            store.record(
                try makeQuestion(prompt: "Question \(index)"),
                learningLanguage: "ja",
                nativeLanguage: "en",
                proficiencyLevel: "beginner"
            )
        }

        let recent = store.recentQuestions(
            learningLanguage: "ja",
            nativeLanguage: "en",
            proficiencyLevel: "beginner"
        )

        XCTAssertEqual(recent.count, 20)
        XCTAssertEqual(recent.first?.prompt, "Question 25")
        XCTAssertEqual(recent.last?.prompt, "Question 6")
    }

    private func makeQuestion(prompt: String) throws -> QuizQuestion {
        try QuizQuestion(
            skill: .vocabulary,
            exerciseStyle: .completeSentence,
            prompt: prompt,
            expectedAnswer: "A learner answer",
            gradingGuidance: "Evaluate the answer."
        )
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suiteName = "RecentQuizQuestionStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
}

final class QuizBotTests: XCTestCase {
    func testGeneratesStructuredListeningQuestionWithSeparateLanguageRoutedAudio() async throws {
        let options = Options()
        options.quizPrompt = Prompt(
            answer: "Keep answer feedback concise.",
            initialize: "Do not ask personal questions.",
            system: "Use a warm teaching tone.",
            replacements: []
        )
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = RecentQuizQuestionStore(userDefaults: defaults)
        let responseQueue = QuizResponseQueue([
            questionJSON(
                skill: .listening,
                style: .listenForMeaning,
                prompt: "Listen and answer in Japanese.",
                targetLanguageMaterial: "駅はどこですか？",
                expectedAnswer: "駅です。"
            )
        ])
        let bot = QuizBot(
            options: options,
            responseProvider: { messages, _ in
                try await responseQueue.next(request: String(describing: messages))
            },
            recentQuizQuestionStore: store,
            promptBuilder: QuizPromptBuilder(startingSkill: .listening)
        )

        let messages = try await bot.getInitialPrompt()

        XCTAssertEqual(messages?.map(\.message), [
            "Listen and answer in Japanese.",
            "駅はどこですか？"
        ])
        XCTAssertEqual(messages?.map(\.language), ["en", "ja"])
        XCTAssertEqual(bot.getResponseLanguage(), "ja")
        XCTAssertTrue(responseQueue.requests[0].contains("Use a warm teaching tone."))
        XCTAssertTrue(responseQueue.requests[0].contains("Do not ask personal questions."))
        XCTAssertTrue(responseQueue.requests[0].contains("Keep answer feedback concise."))
        XCTAssertTrue(responseQueue.requests[0].contains("gradingGuidance"))
        XCTAssertTrue(responseQueue.requests[0].contains("Question number in this session: 1"))
        XCTAssertEqual(
            store.recentQuestions(
                learningLanguage: "ja",
                nativeLanguage: "en",
                proficiencyLevel: "intermediate"
            ).map(\.skill),
            [.listening]
        )
    }

    func testRoutesTargetMaterialAndPromptWhenNativeLanguageIsJapanese() async throws {
        let options = Options()
        options.learningLanguage = try XCTUnwrap(languages.first { $0.value == "en" })
        options.nativeLanguage = try XCTUnwrap(languages.first { $0.value == "ja" })
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let responseQueue = QuizResponseQueue([
            questionJSON(
                skill: .pronunciation,
                style: .repeatPhrase,
                prompt: "次の英語のフレーズを声に出してください。",
                targetLanguageMaterial: "Good morning.",
                expectedAnswer: "Good morning."
            )
        ])
        let bot = QuizBot(
            options: options,
            responseProvider: { messages, _ in
                try await responseQueue.next(request: String(describing: messages))
            },
            recentQuizQuestionStore: RecentQuizQuestionStore(userDefaults: defaults),
            promptBuilder: QuizPromptBuilder(startingSkill: .pronunciation)
        )

        let messages = try await bot.getInitialPrompt()

        XCTAssertEqual(messages?.map(\.message), [
            "次の英語のフレーズを声に出してください。",
            "Good morning."
        ])
        XCTAssertEqual(messages?.map(\.language), ["ja", "en"])
        XCTAssertEqual(bot.getResponseLanguage(), "en")
    }

    func testRepairsMalformedQuestionOnceAndRecordsOnlyTheValidQuestion() async throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = RecentQuizQuestionStore(userDefaults: defaults)
        let responseQueue = QuizResponseQueue([
            "not JSON",
            questionJSON(
                skill: .vocabulary,
                style: .completeSentence,
                prompt: "Complete the sentence in Japanese.",
                expectedAnswer: "食べます。"
            )
        ])
        let bot = QuizBot(
            options: Options(),
            responseProvider: { messages, _ in
                try await responseQueue.next(request: String(describing: messages))
            },
            recentQuizQuestionStore: store,
            promptBuilder: QuizPromptBuilder(startingSkill: .vocabulary)
        )

        _ = try await bot.getInitialPrompt()

        XCTAssertEqual(responseQueue.requests.count, 2)
        XCTAssertTrue(responseQueue.requests[1].localizedCaseInsensitiveContains("repair"))
        XCTAssertEqual(
            store.recentQuestions(
                learningLanguage: "ja",
                nativeLanguage: "en",
                proficiencyLevel: "intermediate"
            ).map(\.prompt),
            ["Complete the sentence in Japanese."]
        )
    }

    func testEvaluationRetryUsesTheAskedQuestionAndKeepsTheLearnerTurn() async throws {
        let firstQuestion = questionJSON(
            skill: .vocabulary,
            style: .completeSentence,
            prompt: "Complete the sentence about breakfast.",
            expectedAnswer: "朝ご飯を食べます。"
        )
        let nextQuestion = questionJSON(
            skill: .grammar,
            style: .completeSentence,
            prompt: "Choose the correct particle in Japanese.",
            expectedAnswer: "学校に行きます。"
        )
        let responseQueue = QuizResponseQueue([
            firstQuestion,
            "not JSON",
            "still not JSON",
            """
            {
              "feedback": "Good answer.",
              "correctAnswer": "朝ご飯を食べます。",
              "explanation": "This is a natural way to say you eat breakfast."
            }
            """,
            nextQuestion
        ])
        let options = Options()
        options.quizPrompt = Prompt(
            answer: "Be concise when grading.",
            initialize: nil,
            system: "",
            replacements: []
        )
        let bot = QuizBot(
            options: options,
            responseProvider: { messages, _ in
                try await responseQueue.next(request: String(describing: messages))
            },
            promptBuilder: QuizPromptBuilder(startingSkill: .vocabulary)
        )
        let learnerTurnID = UUID()
        let learnerAnswer = "朝ご飯食べます。"

        _ = try await bot.getInitialPrompt()
        do {
            _ = try await bot.getAnswer(for: learnerAnswer, turnID: learnerTurnID)
            XCTFail("Two malformed evaluations should leave the turn retryable.")
        } catch {
            // Retry the same learner turn after a recoverable evaluation failure.
        }

        let retryMessages = try await bot.getAnswer(for: learnerAnswer, turnID: learnerTurnID)

        XCTAssertEqual(responseQueue.requests.count, 5)
        XCTAssertTrue(responseQueue.requests[0].contains("Question number in this session: 1"))
        XCTAssertTrue(responseQueue.requests[4].contains("Question number in this session: 2"))
        for request in responseQueue.requests[1...3] {
            XCTAssertTrue(request.contains("Complete the sentence about breakfast."))
            XCTAssertTrue(request.contains(learnerAnswer))
            XCTAssertEqual(request.components(separatedBy: learnerAnswer).count - 1, 1)
        }
        XCTAssertTrue(responseQueue.requests[2].localizedCaseInsensitiveContains("repair"))
        XCTAssertEqual(retryMessages?.map(\.message), [
            "Good answer.",
            "朝ご飯を食べます。",
            "This is a natural way to say you eat breakfast.",
            "Choose the correct particle in Japanese."
        ])
        XCTAssertEqual(retryMessages?.map(\.language), ["en", "ja", "en", "en"])
    }

    func testQuestionGenerationFailureAfterGradingRetriesWithoutRegradingOrRecordingInvalidQuestion() async throws {
        let firstQuestion = questionJSON(
            skill: .vocabulary,
            style: .completeSentence,
            prompt: "Complete the breakfast sentence.",
            expectedAnswer: "朝ご飯を食べます。"
        )
        let nextQuestion = questionJSON(
            skill: .grammar,
            style: .completeSentence,
            prompt: "Complete the sentence with the right particle.",
            expectedAnswer: "駅に行きます。"
        )
        let responseQueue = QuizResponseQueue([
            firstQuestion,
            """
            {
              "feedback": "The meaning is clear.",
              "correctAnswer": "朝ご飯を食べます。",
              "explanation": null
            }
            """,
            "not JSON",
            "still not JSON",
            nextQuestion
        ])
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = RecentQuizQuestionStore(userDefaults: defaults)
        let options = Options()
        options.quizPrompt = Prompt(
            answer: "Grade concisely.",
            initialize: nil,
            system: "",
            replacements: []
        )
        let bot = QuizBot(
            options: options,
            responseProvider: { messages, _ in
                try await responseQueue.next(request: String(describing: messages))
            },
            recentQuizQuestionStore: store,
            promptBuilder: QuizPromptBuilder(startingSkill: .vocabulary)
        )
        let turnID = UUID()
        let learnerAnswer = "朝食を食べます。"

        _ = try await bot.getInitialPrompt()
        do {
            _ = try await bot.getAnswer(for: learnerAnswer, turnID: turnID)
            XCTFail("Malformed next-question responses should leave the turn retryable.")
        } catch {
            // The successful evaluation and learner turn should remain pending.
        }

        XCTAssertEqual(
            store.recentQuestions(
                learningLanguage: "ja",
                nativeLanguage: "en",
                proficiencyLevel: "intermediate"
            ).map(\.prompt),
            ["Complete the breakfast sentence."]
        )
        let nextTurnMessages = try await bot.getAnswer(for: learnerAnswer, turnID: turnID)

        XCTAssertEqual(responseQueue.requests.count, 5)
        XCTAssertTrue(responseQueue.requests[1].contains(learnerAnswer))
        XCTAssertFalse(responseQueue.requests[4].contains(learnerAnswer))
        XCTAssertEqual(nextTurnMessages?.last?.message, "Complete the sentence with the right particle.")
        XCTAssertEqual(
            store.recentQuestions(
                learningLanguage: "ja",
                nativeLanguage: "en",
                proficiencyLevel: "intermediate"
            ).map(\.prompt),
            [
                "Complete the sentence with the right particle.",
                "Complete the breakfast sentence."
            ]
        )
    }

    private func questionJSON(
        skill: QuizSkill,
        style: QuizExerciseStyle,
        prompt: String,
        targetLanguageMaterial: String? = nil,
        expectedAnswer: String
    ) -> String {
        let targetMaterial = targetLanguageMaterial.map { "\"\($0)\"" } ?? "null"
        return """
        {
          "skill": "\(skill.rawValue)",
          "exerciseStyle": "\(style.rawValue)",
          "prompt": "\(prompt)",
          "context": null,
          "targetLanguageMaterial": \(targetMaterial),
          "expectedAnswer": "\(expectedAnswer)",
          "gradingGuidance": "Accept a natural answer with the same meaning."
        }
        """
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suiteName = "QuizBotTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
}

private final class QuizResponseQueue {
    private var responses: [String]
    private(set) var requests: [String] = []

    init(_ responses: [String]) {
        self.responses = responses
    }

    func next(request: String) async throws -> String {
        requests.append(request)
        return responses.removeFirst()
    }
}
