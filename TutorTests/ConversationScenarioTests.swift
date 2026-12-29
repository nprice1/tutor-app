import XCTest
@testable import Tutor

final class ConversationScenarioTests: XCTestCase {
    func testDecodesCompleteTravelScenario() throws {
        let json = """
        {
          "setting": "foodAndCafes",
          "destination": {
            "name": "Kyoto",
            "country": "Japan"
          },
          "context": "You have stopped at a neighborhood café.",
          "persona": "A café employee",
          "learnerGoal": "Order a drink and ask about non-dairy options.",
          "openingLine": "いらっしゃいませ。ご注文はお決まりですか？"
        }
        """.data(using: .utf8)!

        let scenario = try JSONDecoder().decode(ConversationScenario.self, from: json)

        XCTAssertEqual(scenario.setting, .foodAndCafes)
        XCTAssertEqual(scenario.destination.name, "Kyoto")
        XCTAssertEqual(scenario.destination.country, "Japan")
        XCTAssertEqual(scenario.context, "You have stopped at a neighborhood café.")
        XCTAssertEqual(scenario.persona, "A café employee")
        XCTAssertEqual(scenario.learnerGoal, "Order a drink and ask about non-dairy options.")
        XCTAssertEqual(scenario.openingLine, "いらっしゃいませ。ご注文はお決まりですか？")
    }

    func testRejectsTravelScenarioMissingRequiredOpeningLine() {
        let json = """
        {
          "setting": "foodAndCafes",
          "destination": {
            "name": "Kyoto",
            "country": "Japan"
          },
          "context": "You have stopped at a neighborhood café.",
          "persona": "A café employee",
          "learnerGoal": "Order a drink and ask about non-dairy options."
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode(ConversationScenario.self, from: json))
    }

    func testRejectsTravelScenarioWithBlankOpeningLine() {
        let json = """
        {
          "setting": "foodAndCafes",
          "destination": {
            "name": "Kyoto",
            "country": "Japan"
          },
          "context": "You have stopped at a neighborhood café.",
          "persona": "A café employee",
          "learnerGoal": "Order a drink and ask about non-dairy options.",
          "openingLine": "   "
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode(ConversationScenario.self, from: json))
    }

    func testConversationFeedbackIdentifiesTheLearnerTurnItBelongsTo() {
        let turnID = UUID()
        let feedback = ConversationFeedback(
            turnID: turnID,
            learnerInput: "週末京都行く",
            classification: "GRAMMAR_ERROR",
            summary: "A particle needs adjustment.",
            explanation: "Use に to mark when the trip happened.",
            suggestion: "週末に京都へ行きました。",
            suggestionHiragana: "しゅうまつにきょうとへいきました。",
            suggestionTranslation: "I went to Kyoto over the weekend."
        )

        XCTAssertEqual(feedback.id, turnID)
        XCTAssertEqual(feedback.turnID, turnID)
        XCTAssertEqual(feedback.learnerInput, "週末京都行く")
        XCTAssertEqual(feedback.summary, "A particle needs adjustment.")
        XCTAssertEqual(feedback.explanation, "Use に to mark when the trip happened.")
        XCTAssertEqual(feedback.suggestion, "週末に京都へ行きました。")
        XCTAssertEqual(feedback.suggestionHiragana, "しゅうまつにきょうとへいきました。")
        XCTAssertEqual(feedback.suggestionTranslation, "I went to Kyoto over the weekend.")
    }

    func testRolePlayReplyIsReturnedWhenEvaluationFindsAnError() async throws {
        let responses = ConversationResponseQueue([
            """
            {
              "setting": "foodAndCafes",
              "destination": {
                "name": "Tokyo",
                "country": "Japan"
              },
              "context": "You are chatting with someone at a Tokyo café.",
              "persona": "A café employee",
              "learnerGoal": "Order a drink.",
              "openingLine": "ご注文はお決まりですか？"
            }
            """,
            "かしこまりました。ほかに何かご注文はありますか？",
            """
            {
              "classification": "GRAMMAR_ERROR",
              "summary": "A particle needs adjustment.",
              "explanation": "Use に to mark when the trip happened.",
              "suggestion": "週末に京都へ行きました。",
              "suggestionHiragana": "しゅうまつにきょうとへいきました。",
              "suggestionTranslation": "I went to Kyoto over the weekend."
            }
            """
        ])
        let bot = ConversationBot(
            options: Options(),
            responseProvider: { _, _ in await responses.next() }
        )

        _ = try await bot.getInitialPrompt()
        let reply = try await bot.getAnswer(for: "週末京都行く")

        XCTAssertEqual(reply?.map(\.message), ["かしこまりました。ほかに何かご注文はありますか？"])
    }

    func testRetryAfterRolePlayFailureDoesNotDuplicateLearnerTurn() async throws {
        let scenarioResponse = """
        {
          "setting": "foodAndCafes",
          "destination": {
            "name": "Tokyo",
            "country": "Japan"
          },
          "context": "You are ordering at a Tokyo café.",
          "persona": "A café employee",
          "learnerGoal": "Order a drink.",
          "openingLine": "ご注文はお決まりですか？"
        }
        """
        let naturalEvaluation = """
        {
          "classification": "NATURAL",
          "summary": "",
          "explanation": "",
          "suggestion": ""
        }
        """
        var responseNumber = 0
        var retryRequest = ""
        let evaluationFinished = expectation(description: "Retry feedback evaluation finishes")
        let bot = ConversationBot(
            options: Options(),
            responseProvider: { messages, _ in
                responseNumber += 1
                switch responseNumber {
                case 1:
                    return scenarioResponse
                case 2:
                    throw NSError(domain: "ConversationResponseProvider", code: 1)
                case 3:
                    retryRequest = String(describing: messages)
                    return "Certainly. Here is your coffee."
                default:
                    evaluationFinished.fulfill()
                    return naturalEvaluation
                }
            }
        )
        let learnerTurn = "UNIQUE_LEARNER_TURN_5831"

        _ = try await bot.getInitialPrompt()
        do {
            _ = try await bot.getAnswer(for: learnerTurn)
            XCTFail("The first role-play response should fail.")
        } catch {
            // Retry the same learner turn.
        }

        let retryReply = try await bot.getAnswer(for: learnerTurn)

        XCTAssertEqual(retryReply?.map(\.message), ["Certainly. Here is your coffee."])
        XCTAssertEqual(retryRequest.components(separatedBy: learnerTurn).count - 1, 1)
        await fulfillment(of: [evaluationFinished], timeout: 2)
    }

    func testDelayedFeedbackUsesTurnIDAndNeverEntersRolePlayHistory() async throws {
        let responses = ConversationResponseQueue([
            """
            {
              "setting": "foodAndCafes",
              "destination": {
                "name": "Tokyo",
                "country": "Japan"
              },
              "context": "You are ordering at a Tokyo café.",
              "persona": "A café employee",
              "learnerGoal": "Order a drink.",
              "openingLine": "ご注文はお決まりですか？"
            }
            """,
            "Tutor reply for turn one.",
            ConversationResponseQueue.delayedResponseMarker,
            "Tutor reply for turn two.",
            """
            {
              "classification": "GRAMMAR_ERROR",
              "summary": "Second turn summary.",
              "explanation": "Second turn explanation.",
              "suggestion": ""
            }
            """
        ])
        var requestDescriptions: [String] = []
        let evaluatorStarted = expectation(description: "Evaluation starts independently")
        let responsesForTest = responses
        responsesForTest.onDelayedResponse = {
            evaluatorStarted.fulfill()
        }
        let bot = ConversationBot(
            options: Options(),
            responseProvider: { messages, _ in
                requestDescriptions.append(String(describing: messages))
                return await responsesForTest.next()
            }
        )
        let firstTurnID = UUID()
        let secondTurnID = UUID()
        let firstFeedbackReceived = expectation(description: "First turn feedback arrives")
        let secondFeedbackReceived = expectation(description: "Second turn feedback arrives")
        var feedbackByTurnID: [UUID: ConversationFeedback] = [:]
        bot.onFeedback = { feedback in
            feedbackByTurnID[feedback.turnID] = feedback
            if feedback.turnID == firstTurnID {
                firstFeedbackReceived.fulfill()
            } else if feedback.turnID == secondTurnID {
                secondFeedbackReceived.fulfill()
            }
        }

        _ = try await bot.getInitialPrompt()
        let firstReplyReceived = expectation(description: "Tutor reply is not blocked by evaluation")
        var firstReply: [ChatBotMessage]?
        Task {
            firstReply = try? await bot.getAnswer(for: "Small coffee please.", turnID: firstTurnID)
            firstReplyReceived.fulfill()
        }
        await fulfillment(of: [evaluatorStarted], timeout: 2)
        await fulfillment(of: [firstReplyReceived], timeout: 1)
        responsesForTest.releaseDelayedResponse(with: """
        {
          "classification": "GRAMMAR_ERROR",
          "summary": "FEEDBACK_ONLY_SUMMARY",
          "explanation": "FEEDBACK_ONLY_EXPLANATION",
          "suggestion": "FEEDBACK_ONLY_SUGGESTION",
          "suggestionHiragana": "ふぃーどばっく",
          "suggestionTranslation": "Feedback-only translation"
        }
        """)
        XCTAssertEqual(firstReply?.map(\.message), ["Tutor reply for turn one."])
        await fulfillment(of: [firstFeedbackReceived], timeout: 2)
        XCTAssertEqual(feedbackByTurnID[firstTurnID]?.learnerInput, "Small coffee please.")
        XCTAssertEqual(feedbackByTurnID[firstTurnID]?.summary, "FEEDBACK_ONLY_SUMMARY")
        XCTAssertEqual(feedbackByTurnID[firstTurnID]?.explanation, "FEEDBACK_ONLY_EXPLANATION")
        XCTAssertEqual(feedbackByTurnID[firstTurnID]?.suggestion, "FEEDBACK_ONLY_SUGGESTION")
        XCTAssertEqual(feedbackByTurnID[firstTurnID]?.suggestionHiragana, "ふぃーどばっく")
        XCTAssertEqual(feedbackByTurnID[firstTurnID]?.suggestionTranslation, "Feedback-only translation")

        let secondReply = try await bot.getAnswer(for: "And a pastry, please.", turnID: secondTurnID)
        XCTAssertEqual(secondReply?.map(\.message), ["Tutor reply for turn two."])
        await fulfillment(of: [secondFeedbackReceived], timeout: 2)
        XCTAssertEqual(feedbackByTurnID[secondTurnID]?.turnID, secondTurnID)
        XCTAssertFalse(requestDescriptions[3].contains("FEEDBACK_ONLY_SUMMARY"))
        XCTAssertFalse(requestDescriptions[3].contains("FEEDBACK_ONLY_EXPLANATION"))
    }
}

private final class ConversationResponseQueue {
    static let delayedResponseMarker = "__DELAYED_EVALUATION_RESPONSE__"

    private var responses: [String]
    private var delayedContinuation: CheckedContinuation<String, Never>?
    private var responseToRelease: String?
    var onDelayedResponse: (() -> Void)?

    init(_ responses: [String]) {
        self.responses = responses
    }

    func next() async -> String {
        let response = responses.removeFirst()
        guard response == Self.delayedResponseMarker else { return response }

        if let responseToRelease {
            self.responseToRelease = nil
            return responseToRelease
        }
        return await withCheckedContinuation { continuation in
            delayedContinuation = continuation
            onDelayedResponse?()
        }
    }

    func releaseDelayedResponse(with response: String) {
        if let delayedContinuation {
            self.delayedContinuation = nil
            delayedContinuation.resume(returning: response)
        } else {
            responseToRelease = response
        }
    }
}

final class ConversationDestinationResolverTests: XCTestCase {
    func testDestinationOverrideTakesPrecedenceOverLanguageDefault() {
        let override = TravelDestination(name: "Kyoto", country: "Japan")

        let destination = ConversationDestinationResolver.resolve(
            languageCode: "ja",
            override: override
        )

        XCTAssertEqual(destination, override)
    }

    func testProvidesConfiguredDefaultForEachSupportedLanguage() {
        let defaults: [(String, TravelDestination)] = [
            ("en", TravelDestination(name: "London", country: "United Kingdom")),
            ("ja", TravelDestination(name: "Tokyo", country: "Japan")),
            ("es", TravelDestination(name: "Madrid", country: "Spain")),
            ("fr", TravelDestination(name: "Paris", country: "France")),
            ("de", TravelDestination(name: "Berlin", country: "Germany")),
            ("zh", TravelDestination(name: "Beijing", country: "China")),
            ("ko", TravelDestination(name: "Seoul", country: "South Korea")),
            ("ru", TravelDestination(name: "Moscow", country: "Russia")),
            ("is", TravelDestination(name: "Reykjavík", country: "Iceland"))
        ]

        for (languageCode, expected) in defaults {
            XCTAssertEqual(
                ConversationDestinationResolver.resolve(languageCode: languageCode, override: nil),
                expected,
                "Unexpected default destination for \(languageCode)"
            )
        }
    }

    func testReturnsNoDefaultForUnsupportedLanguage() {
        XCTAssertNil(ConversationDestinationResolver.resolve(languageCode: "xx", override: nil))
    }
}

final class ConversationOptionsTests: XCTestCase {
    func testConversationOptionsUseLanguageDefaultUntilOverridden() throws {
        let options = Options()
        options.learningLanguage = try XCTUnwrap(languages.first { $0.value == "ja" })

        XCTAssertEqual(
            options.resolvedConversationDestination,
            TravelDestination(name: "Tokyo", country: "Japan")
        )

        options.destinationNameOverride = " Kyoto "
        XCTAssertEqual(
            options.resolvedConversationDestination,
            TravelDestination(name: "Kyoto", country: "Japan")
        )

        options.destinationCountryOverride = "United States"
        XCTAssertEqual(
            options.resolvedConversationDestination,
            TravelDestination(name: "Kyoto", country: "United States")
        )
    }

    func testConversationSettingIsStoredInOptions() {
        let options = Options()

        options.conversationSetting = .lodging

        XCTAssertEqual(options.conversationSetting, .lodging)
    }
}

final class RecentConversationScenarioStoreTests: XCTestCase {
    func testPersistsRecentScenarioDescriptors() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecentConversationScenarioStore(userDefaults: defaults)
        let firstScenario = try makeScenario(index: 1)
        let secondScenario = try makeScenario(index: 2)
        store.record(firstScenario)
        store.record(secondScenario)

        let reloadedStore = RecentConversationScenarioStore(userDefaults: defaults)

        XCTAssertEqual(
            reloadedStore.recentScenarios,
            [
                RecentScenarioDescriptor(scenario: secondScenario),
                RecentScenarioDescriptor(scenario: firstScenario)
            ]
        )
    }

    func testRetainsOnlyTheFiveMostRecentScenarios() throws {
        let (defaults, suiteName) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecentConversationScenarioStore(userDefaults: defaults)
        for index in 1...7 {
            store.record(try makeScenario(index: index))
        }

        XCTAssertEqual(store.recentScenarios.count, 5)
        XCTAssertEqual(store.recentScenarios.first?.learnerGoal, "Complete travel task 7")
        XCTAssertEqual(store.recentScenarios.last?.learnerGoal, "Complete travel task 3")
    }

    private func makeScenario(index: Int) throws -> ConversationScenario {
        try ConversationScenario(
            setting: .foodAndCafes,
            destination: TravelDestination(name: "Kyoto", country: "Japan"),
            context: "Café situation \(index)",
            persona: "A café employee",
            learnerGoal: "Complete travel task \(index)",
            openingLine: "いらっしゃいませ。"
        )
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suiteName = "RecentConversationScenarioStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }
}

final class ConversationScenarioGenerationTests: XCTestCase {
    func testScenarioGenerationCanBeRetriedAfterMalformedResponse() async throws {
        let options = Options()
        let responses = ConversationResponseQueue([
            "not valid scenario JSON",
            """
            {
              "setting": "foodAndCafes",
              "destination": {
                "name": "Tokyo",
                "country": "Japan"
              },
              "context": "You are ordering at a Tokyo café.",
              "persona": "A café employee",
              "learnerGoal": "Order a drink.",
              "openingLine": "ご注文はお決まりですか？"
            }
            """
        ])
        let bot = ConversationBot(
            options: options,
            responseProvider: { _, _ in await responses.next() }
        )

        do {
            _ = try await bot.getInitialPrompt()
            XCTFail("Malformed scenario data should fail the first attempt.")
        } catch {
            // The next attempt should be able to start cleanly.
        }

        let messages = try await bot.getInitialPrompt()

        XCTAssertEqual(messages?.map(\.message), [
            "Food and cafés · Tokyo, Japan\nYou are ordering at a Tokyo café.\nOrder a drink.",
            "ご注文はお決まりですか？"
        ])
    }

    func testGeneratedScenarioUsesSelectionsAndIsPresentedAsContextCard() async throws {
        let options = Options()
        options.conversationSetting = .gettingAround
        options.destinationNameOverride = "Osaka"
        options.destinationCountryOverride = "Japan"
        options.level = "beginner"

        let suiteName = "ConversationScenarioGenerationTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let scenarioStore = RecentConversationScenarioStore(userDefaults: defaults)
        let generatedScenario = try ConversationScenario(
            setting: .gettingAround,
            destination: TravelDestination(name: "Osaka", country: "Japan"),
            context: "A train has been delayed, and you need to get across town.",
            persona: "A station employee",
            learnerGoal: "Ask about another route.",
            openingLine: "電車が遅れております。"
        )
        let response = """
        {
          "setting": "gettingAround",
          "destination": {
            "name": "Osaka",
            "country": "Japan"
          },
          "context": "A train has been delayed, and you need to get across town.",
          "persona": "A station employee",
          "learnerGoal": "Ask about another route.",
          "openingLine": "電車が遅れております。"
        }
        """
        let bot = ConversationBot(
            options: options,
            responseProvider: { _, _ in response },
            recentScenarioStore: scenarioStore
        )

        let messages = try await bot.getInitialPrompt()

        XCTAssertEqual(
            messages?.map(\.message),
            [
                """
                Getting around · Osaka, Japan
                A train has been delayed, and you need to get across town.
                Ask about another route.
                """,
                "電車が遅れております。"
            ]
        )
        XCTAssertEqual(
            messages?.map(\.language),
            [options.nativeLanguage.value, options.learningLanguage.value]
        )
        XCTAssertEqual(scenarioStore.recentScenarios, [RecentScenarioDescriptor(scenario: generatedScenario)])
    }
}
