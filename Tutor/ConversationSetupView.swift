import SwiftUI

struct ConversationSetupView: View {
    @ObservedObject var options: Options

    var body: some View {
        Form {
            Section("Travel scene") {
                Picker("Setting", selection: $options.conversationSetting) {
                    ForEach(TravelSetting.allCases) { setting in
                        Text(setting.title).tag(setting)
                    }
                }
                .pickerStyle(MenuPickerStyle())

                TextField("City or destination", text: $options.destinationNameOverride)
                TextField("Country or region", text: $options.destinationCountryOverride)

                if let destination = options.defaultConversationDestination {
                    Text("Language default: \(destination.name), \(destination.country). Leave both fields blank to use it.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                NavigationLink(
                    destination: MessagingView(
                        bot: ConversationBot(options: options),
                        tools: Tools(options: options),
                        autoPlayEnabled: true,
                        tokenizeTextEnabled: true,
                        autoContinueEnabled: false,
                        autoTranscribe: true
                    )
                ) {
                    Text("Begin conversation")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
            }
        }
        .navigationTitle("Conversation setup")
    }
}
