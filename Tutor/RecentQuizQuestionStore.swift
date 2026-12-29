import Foundation

struct RecentQuizQuestionDescriptor: Codable, Equatable {
    let skill: QuizSkill
    let exerciseStyle: QuizExerciseStyle
    let prompt: String
    let learningLanguage: String
    let nativeLanguage: String
    let proficiencyLevel: String

    init(
        question: QuizQuestion,
        learningLanguage: String,
        nativeLanguage: String,
        proficiencyLevel: String
    ) {
        self.skill = question.skill
        self.exerciseStyle = question.exerciseStyle
        self.prompt = question.prompt
        self.learningLanguage = learningLanguage
        self.nativeLanguage = nativeLanguage
        self.proficiencyLevel = proficiencyLevel
    }

    var normalizedPrompt: String {
        prompt
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
    }
}

final class RecentQuizQuestionStore {
    private static let storageKey = "recentQuizQuestions"
    private static let maximumEntries = 20

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func recentQuestions(
        learningLanguage: String,
        nativeLanguage: String,
        proficiencyLevel: String
    ) -> [RecentQuizQuestionDescriptor] {
        allRecentQuestions.filter {
            $0.learningLanguage == learningLanguage &&
            $0.nativeLanguage == nativeLanguage &&
            $0.proficiencyLevel == proficiencyLevel
        }
    }

    func record(
        _ question: QuizQuestion,
        learningLanguage: String,
        nativeLanguage: String,
        proficiencyLevel: String
    ) {
        let descriptor = RecentQuizQuestionDescriptor(
            question: question,
            learningLanguage: learningLanguage,
            nativeLanguage: nativeLanguage,
            proficiencyLevel: proficiencyLevel
        )
        let updated = [descriptor] + allRecentQuestions.filter {
            !sameQuestion($0, descriptor)
        }
        let limited = Array(updated.prefix(Self.maximumEntries))

        guard let data = try? JSONEncoder().encode(limited) else { return }
        userDefaults.set(data, forKey: Self.storageKey)
    }

    private var allRecentQuestions: [RecentQuizQuestionDescriptor] {
        guard let data = userDefaults.data(forKey: Self.storageKey),
              let questions = try? JSONDecoder().decode(
                [RecentQuizQuestionDescriptor].self,
                from: data
              ) else {
            return []
        }
        return questions
    }

    private func sameQuestion(
        _ first: RecentQuizQuestionDescriptor,
        _ second: RecentQuizQuestionDescriptor
    ) -> Bool {
        first.learningLanguage == second.learningLanguage &&
        first.nativeLanguage == second.nativeLanguage &&
        first.proficiencyLevel == second.proficiencyLevel &&
        first.normalizedPrompt == second.normalizedPrompt
    }
}
