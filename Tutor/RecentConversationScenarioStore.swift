import Foundation

struct RecentScenarioDescriptor: Codable, Equatable {
    let setting: TravelSetting
    let destination: TravelDestination
    let context: String
    let learnerGoal: String

    init(scenario: ConversationScenario) {
        self.setting = scenario.setting
        self.destination = scenario.destination
        self.context = scenario.context
        self.learnerGoal = scenario.learnerGoal
    }
}

final class RecentConversationScenarioStore {
    private static let storageKey = "recentConversationScenarios"
    private static let maximumEntries = 5

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var recentScenarios: [RecentScenarioDescriptor] {
        guard let data = userDefaults.data(forKey: Self.storageKey),
              let scenarios = try? JSONDecoder().decode([RecentScenarioDescriptor].self, from: data) else {
            return []
        }
        return scenarios
    }

    func record(_ scenario: ConversationScenario) {
        let descriptor = RecentScenarioDescriptor(scenario: scenario)
        let updated = [descriptor] + recentScenarios.filter { $0 != descriptor }
        let limited = Array(updated.prefix(Self.maximumEntries))

        guard let data = try? JSONEncoder().encode(limited) else { return }
        userDefaults.set(data, forKey: Self.storageKey)
    }
}
