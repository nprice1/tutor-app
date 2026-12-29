import Foundation

enum QuizSkill: String, Codable, CaseIterable {
    case vocabulary
    case grammar
    case listening
    case reading
    case practicalScenario
    case pronunciation
}

enum QuizExerciseStyle: String, Codable, CaseIterable {
    case completeSentence
    case chooseNaturalWord
    case collocation
    case correctSentence
    case chooseParticle
    case listenForMeaning
    case listenForDetail
    case distinguishSounds
    case readForMeaning
    case readForDetail
    case inferFromContext
    case respondToSituation
    case completeDialogue
    case chooseRegister
    case repeatPhrase
    case minimalPair
}

struct QuizPromptSelection: Equatable {
    let skill: QuizSkill
    let exerciseStyle: QuizExerciseStyle
}

struct QuizQuestion: Codable, Equatable {
    let skill: QuizSkill
    let exerciseStyle: QuizExerciseStyle
    let prompt: String
    let context: String?
    let targetLanguageMaterial: String?
    let expectedAnswer: String
    let gradingGuidance: String

    init(
        skill: QuizSkill,
        exerciseStyle: QuizExerciseStyle,
        prompt: String,
        context: String? = nil,
        targetLanguageMaterial: String? = nil,
        expectedAnswer: String,
        gradingGuidance: String
    ) throws {
        self.skill = skill
        self.exerciseStyle = exerciseStyle
        self.prompt = try Self.requireNonEmpty(prompt, field: "prompt")
        self.context = Self.nonEmpty(context)
        self.targetLanguageMaterial = Self.nonEmpty(targetLanguageMaterial)
        if [.listening, .reading, .pronunciation].contains(skill),
           self.targetLanguageMaterial == nil {
            throw QuizModelError.targetLanguageMaterialRequired(skill)
        }
        self.expectedAnswer = try Self.requireNonEmpty(expectedAnswer, field: "expectedAnswer")
        self.gradingGuidance = try Self.requireNonEmpty(gradingGuidance, field: "gradingGuidance")
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            skill: container.decode(QuizSkill.self, forKey: .skill),
            exerciseStyle: container.decode(QuizExerciseStyle.self, forKey: .exerciseStyle),
            prompt: container.decode(String.self, forKey: .prompt),
            context: container.decodeIfPresent(String.self, forKey: .context),
            targetLanguageMaterial: container.decodeIfPresent(String.self, forKey: .targetLanguageMaterial),
            expectedAnswer: container.decode(String.self, forKey: .expectedAnswer),
            gradingGuidance: container.decode(String.self, forKey: .gradingGuidance)
        )
    }

    private static func requireNonEmpty(_ value: String, field: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuizModelError.emptyRequiredField(field)
        }
        return trimmed
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct QuizEvaluation: Codable, Equatable {
    let feedback: String
    let correctAnswer: String?
    let explanation: String?

    init(feedback: String, correctAnswer: String? = nil, explanation: String? = nil) throws {
        self.feedback = try Self.requireNonEmpty(feedback, field: "feedback")
        self.correctAnswer = Self.nonEmpty(correctAnswer)
        self.explanation = Self.nonEmpty(explanation)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            feedback: container.decode(String.self, forKey: .feedback),
            correctAnswer: container.decodeIfPresent(String.self, forKey: .correctAnswer),
            explanation: container.decodeIfPresent(String.self, forKey: .explanation)
        )
    }

    private static func requireNonEmpty(_ value: String, field: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuizModelError.emptyRequiredField(field)
        }
        return trimmed
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum QuizModelError: Error, Equatable {
    case emptyRequiredField(String)
    case targetLanguageMaterialRequired(QuizSkill)
}
