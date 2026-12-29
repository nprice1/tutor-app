import Foundation

enum TravelSetting: String, Codable, CaseIterable, Hashable, Identifiable {
    case foodAndCafes
    case gettingAround
    case lodging
    case shoppingAndServices
    case sightseeingAndSocial

    var id: String { rawValue }

    var title: String {
        switch self {
        case .foodAndCafes: return "Food and cafés"
        case .gettingAround: return "Getting around"
        case .lodging: return "Lodging"
        case .shoppingAndServices: return "Shopping and services"
        case .sightseeingAndSocial: return "Sightseeing and social situations"
        }
    }
}

struct TravelDestination: Codable, Equatable, Hashable, Identifiable {
    let name: String
    let country: String

    var id: String { "\(name), \(country)" }
}

enum ConversationDestinationResolver {
    private static let defaults: [String: TravelDestination] = [
        "en": TravelDestination(name: "London", country: "United Kingdom"),
        "ja": TravelDestination(name: "Tokyo", country: "Japan"),
        "es": TravelDestination(name: "Madrid", country: "Spain"),
        "fr": TravelDestination(name: "Paris", country: "France"),
        "de": TravelDestination(name: "Berlin", country: "Germany"),
        "zh": TravelDestination(name: "Beijing", country: "China"),
        "ko": TravelDestination(name: "Seoul", country: "South Korea"),
        "ru": TravelDestination(name: "Moscow", country: "Russia"),
        "is": TravelDestination(name: "Reykjavík", country: "Iceland")
    ]

    static func resolve(
        languageCode: String,
        override: TravelDestination?
    ) -> TravelDestination? {
        override ?? defaults[languageCode]
    }
}

struct ConversationScenario: Codable, Equatable {
    let setting: TravelSetting
    let destination: TravelDestination
    let context: String
    let persona: String
    let learnerGoal: String
    let openingLine: String

    init(
        setting: TravelSetting,
        destination: TravelDestination,
        context: String,
        persona: String,
        learnerGoal: String,
        openingLine: String
    ) throws {
        try Self.requireNonEmpty(destination.name, field: "destination.name")
        try Self.requireNonEmpty(destination.country, field: "destination.country")
        try Self.requireNonEmpty(context, field: "context")
        try Self.requireNonEmpty(persona, field: "persona")
        try Self.requireNonEmpty(learnerGoal, field: "learnerGoal")
        try Self.requireNonEmpty(openingLine, field: "openingLine")

        self.setting = setting
        self.destination = destination
        self.context = context
        self.persona = persona
        self.learnerGoal = learnerGoal
        self.openingLine = openingLine
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            setting: container.decode(TravelSetting.self, forKey: .setting),
            destination: container.decode(TravelDestination.self, forKey: .destination),
            context: container.decode(String.self, forKey: .context),
            persona: container.decode(String.self, forKey: .persona),
            learnerGoal: container.decode(String.self, forKey: .learnerGoal),
            openingLine: container.decode(String.self, forKey: .openingLine)
        )
    }

    private static func requireNonEmpty(_ value: String, field: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversationScenarioError.emptyRequiredField(field)
        }
    }
}

enum ConversationScenarioError: Error, Equatable {
    case emptyRequiredField(String)
    case destinationUnavailable
    case settingDoesNotMatchSelection
    case destinationDoesNotMatchSelection
}

struct ConversationFeedback: Identifiable, Equatable {
    let turnID: UUID
    let learnerInput: String
    let classification: String
    let summary: String
    let explanation: String
    let suggestion: String?
    let suggestionHiragana: String?
    let suggestionTranslation: String?

    var id: UUID { turnID }
}
