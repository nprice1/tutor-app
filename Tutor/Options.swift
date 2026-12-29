import Foundation
import SwiftUI

enum ExerciseType {
    case translationFrom
    case translationTo
    case conversation
}

struct LanguageOption: Identifiable, Hashable {
    let id = UUID() // Unique identifier for each option
    let label: String
    let value: String
}

struct Prompt {
    let answer: String
    let initialize: String?
    let system: String
    let replacements: [String]
}

struct ConversationAnalysisResponse: Codable {
    let classification: String
    let summary: String
    let explanation: String
    let suggestion: String?
    let suggestionHiragana: String?
    let suggestionTranslation: String?
}

struct ExercisePrompt: Codable {
    let exercise: String?
    let correction: String?
    let explanation: String?
}

struct ListeningPracticeResponse: Codable {
    let conversation: String
    let translation: String
}

struct TokenizedWordsResponse: Codable {
    let words: [TokenizedWord]
}

struct TokenizedWord: Codable, Identifiable {
    let id = UUID()
    let word: String
    let reading: String
    let definition: String
}

let languages = [
    LanguageOption(label: "English", value: "en"),
    LanguageOption(label: "Japanese", value: "ja"),
    LanguageOption(label: "Spanish", value: "es"),
    LanguageOption(label: "French", value: "fr"),
    LanguageOption(label: "German", value: "de"),
    LanguageOption(label: "Chinese", value: "zh"),
    LanguageOption(label: "Korean", value: "ko"),
    LanguageOption(label: "Russian", value: "ru"),
    LanguageOption(label: "Icelandic", value: "is")
]

class Options: ObservableObject {

    @Published var learningLanguage: LanguageOption = languages[1]
    @Published var nativeLanguage: LanguageOption = languages[0]
    @Published var level: String = "intermediate"
    @Published var conversationSetting: TravelSetting = .foodAndCafes
    @Published var destinationNameOverride: String = ""
    @Published var destinationCountryOverride: String = ""

    var defaultConversationDestination: TravelDestination? {
        ConversationDestinationResolver.resolve(
            languageCode: learningLanguage.value,
            override: nil
        )
    }

    var resolvedConversationDestination: TravelDestination? {
        let name = destinationNameOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = destinationCountryOverride.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !name.isEmpty || !country.isEmpty else {
            return defaultConversationDestination
        }

        if let defaultDestination = defaultConversationDestination {
            return TravelDestination(
                name: name.isEmpty ? defaultDestination.name : name,
                country: country.isEmpty ? defaultDestination.country : country
            )
        }

        guard !name.isEmpty, !country.isEmpty else { return nil }
        return TravelDestination(name: name, country: country)
    }

    @Published var conversationAnalysisPrompt: String = """
        Conversation context:
        - Setting: {{.Setting}}
        - Destination: {{.Destination}}
        - Situation: {{.Setup}}
        - Persona: {{.Persona}}
        - Learner's practical goal: {{.LearnerGoal}}
        - Last tutor message ({{.LearningLanguage}}):
        "{{.LastTutorMessage}}"

        User replied in {{.LearningLanguage}}:
        "{{.Answer}}"

        Classify the user's reply into ONE category:
        - NATURAL: sounds fine
        - UNDERSTANDABLE: slightly off but usable
        - CONTEXT_ERROR: grammatically okay but meaning doesn't fit
        - GRAMMAR_ERROR: meaning clear but grammar is wrong
        - NON_SENSE: does not make sense in this conversation

        Rules:
        - Evaluate the learner's language independently from the role-play response.
        - Be lenient: do not classify an understandable, valid, or merely unexpected reply as an error.
        - Use NON_SENSE only when you cannot identify a plausible meaning; do not invent what the learner intended.
        - For GRAMMAR_ERROR, identify the specific word, particle, or construction that needs work.
        - For CONTEXT_ERROR, refer to the last tutor line and explain specifically why the reply does not fit.
        - For NON_SENSE, say what could not be understood. Avoid generic feedback such as "that doesn't make sense."
        - Write summary and explanation in {{.NativeLanguage}}. Write suggestion in {{.LearningLanguage}}.
        - Write suggestionTranslation in {{.NativeLanguage}}.
        - If the learning language is Japanese, provide suggestionHiragana as the complete suggestion written in hiragana (including particles and verb endings). Otherwise leave suggestionHiragana empty.
        - Suggest a corrected version only when the intended meaning is reasonably clear.
        - If intent is unclear, suggestion may be one possible reply to the last tutor line, clearly not a correction of the learner's intent.
        - If suggestion is empty, leave suggestionHiragana and suggestionTranslation empty too.
        - For NATURAL or UNDERSTANDABLE, leave summary, explanation, suggestion, suggestionHiragana, and suggestionTranslation empty.

        Return JSON:
        {
          "classification": "NATURAL | UNDERSTANDABLE | CONTEXT_ERROR | GRAMMAR_ERROR | NON_SENSE",
          "summary": "A short, specific native-language summary, or empty",
          "explanation": "A detailed, specific native-language explanation, or empty",
          "suggestion": "A corrected or possible natural phrase in the learning language, or empty",
          "suggestionHiragana": "The suggestion fully in hiragana if learning Japanese; otherwise empty",
          "suggestionTranslation": "A natural translation of the suggestion in the native language, or empty"
        }
    """
    @Published var translationPrompt: Prompt = Prompt(
        answer: """
        You asked me this: {{.Exercise}}
        I answered with this: {{.Answer}}

        Is my answer correct? Please provide your response in the following JSON format:
        {
            \"correction\": \"<Provide the correct answer to the question here>\",
            \"explanation\": "<Provide a detailed explanation why my answer was correct or incorrect, and explain why your correction is correct here>"
        }
        """,
        initialize: """
        Provide a single translation exercise from {{.FromLanguage}} to {{.ToLanguage}}. Focus on common phrases or concepts that are commonly said
        in {{.FromLanguage}}. My current level in {{.ToLanguage}} is {{.Level}}, so please focus on translation exercises for that level. Please do
        not repeat any translation exercises. Please provide your answers in the following JSON format:
        {
            \"exercise\": \"<Translation exercise goes here>\"
        }
        """,
        system: """
        You are a {{.FromLanguage}} language teacher and I am your student. I am at a {{.Level}} level for {{.FromLanguage}}.
        Your task is to assist me understanding all aspects of {{.FromLanguage}}, and you should correct me whenever I make a mistake
        in {{.FromLanguage}}. When providing corrections, you should also explain your reasoning as to why my answer is correct or
        incorrect.
        """,
        replacements: [
            "{{.FromLanguage}}",
            "{{.ToLanguage}}",
            "{{.Exercise}}",
            "{{.Level}}",
            "{{.Answer}}"
        ]
    )
    @Published var phraseCorrectionPrompt: Prompt = Prompt(
        answer: """
        {{.Answer}}
        """,
        initialize: nil,
        system: """
        I am going to provide you with phrases in {{.LearningLanguage}}, and your job
        will be to do the following:
        1. Translate the phrase into {{.NativeLanguage}}.
        2. Provide any corrections if the phrase I gave is not gramatically accurate.
        3. Provide the grammatically accurate way to say the phrase I provided in {{.LearningLanguage}}.
        """,
        replacements: [
            "{{.LearningLanguage}}",
            "{{.NativeLanguage}}",
            "{{.Level}}",
            "{{.Answer}}"
        ]
    )
    @Published var quizPrompt: Prompt = Prompt(
        answer: """
        My answer to your last question is: {{.Answer}}

        Grade this answer against your last question. Provide feedback and the correct answer if needed (in {{.NativeLanguage}}), 
        then ask the next quiz question in {{.NativeLanguage}} following the original rules. Do not have a general conversation — stay in quiz format.
        """,
        initialize: """
        Create a quiz to help me practice speaking {{.LearningLanguage}}. The questions and all correctsions should be provided in {{.NativeLanguage}}.
        I am at an {{.Level}} level for {{.LearningLanguage}},
        so the quiz should focus on short-answer questions that are suitable for my current proficiency level that cover vocabulary and grammar. The quiz
        should focus on testing my knowledge of vocabulary and grammar for the language, so please do not ask personal questions about my likes or
        dislikes.
        Please ensure that the questions are designed
        to be answered in {{.LearningLanguage}} only. Do not ask questions that require switching to {{.NativeLanguage}} such as asking for translations
        into {{.NativeLanguage}} or definitions of words in {{.NativeLanguage}}.
        
        - Ask one question at a time, and allow me to answer in {{.LearningLanguage}}.
        - Each question should be asked in {{.NativeLanguage}}.
        - All corrections and explanations should be given in {{.NativeLanguage}}.
        - Focus on vocabulary and grammar related questions that are suitable to my proficiency level. Do not ask personal questions like me likes or
        dislikes.
        - After I answer, provide the correct answer and give any necessary corrections or feedback.
        - Ensure that the quiz questions are logically consistent within {{.LearningLanguage}}
          (i.e., no asking for the meaning of a word in {{.NativeLanguage}} and then later asking for that word in {{.LearningLanguage}}).
        - Gradually increase the difficulty of questions, starting with {{.Level}} questions.
        - Provide explanations and examples when necessary to clarify mistakes.
        """,
        system: """
        You are a {{.LearningLanguage}} tutor. Your goal is to assist me in my comprehensive understanding of {{.LearningLanguage}}
        """,
        replacements: [
            "{{.NativeLanguage}}",
            "{{.LearningLanguage}}",
            "{{.Question}}",
            "{{.Level}}",
            "{{.Answer}}"
        ]
    )
    @Published var listeningPracticePrompt: Prompt = Prompt(
        answer: """
        Continue the conversation, or start a new one if the conversation is over. Please provide the next part in the following JSON format:
        {
            \"conversation\": \"Current speakers part of the conversation in {{.LearningLanguage}} goes here\"
            \"translation\": \"Translation of current speakers part of the conversation in {{.NativeLanguage}} goes here\"
        }
        """,
        initialize: """
        Come up with an example conversation to help me practice listenting to {{.LearningLanguage}}. Avoid telling childrens stories or myths, and
        instead focus on example conversations one might here when travelling to a country where they speak {{.LearningLanguage}}.
        I am at an {{.Level}} level for {{.LearningLanguage}},
        so the conversation should focus on words/grammar that are suitable for my current proficiency level.
        
        You do not need to provide the full conversation, instead provide the conversation in chunks to make it sound more natural and have it be
        easier to understand. Keep the conversation concise to closely resemble an actual conversation.
        
        The conversation should be between multiple simulated people. You should return responses for one speaker at a time. So for a 
        conversation between Speaker A and Speaker B, the first response would only be for Speaker A.
        
        Return your response in the following JSON format:
        
        {
            \"conversation\": \"Current speakers part of the conversation in {{.LearningLanguage}} goes here\"
            \"translation\": \"Translation of current speakers part of the conversation in {{.NativeLanguage}} goes here\"
        }
        """,
        system: """
        You are a {{.LearningLanguage}} tutor. Your goal is to assist me in my comprehensive understanding of {{.LearningLanguage}}. You should
        keep all your answers as concise as possible to simulate realistic conversations.
        """,
        replacements: [
            "{{.NativeLanguage}}",
            "{{.LearningLanguage}}",
            "{{.Level}}",
        ]
    )
    @Published var hiraganaPrompt: String = "Please write {{.Text}} using only hiragana."
    @Published var translatePrompt: String = "Please translate {{.Text}} into {{.NativeLanguage}}"
    @Published var tokenizePrompt: String = """
    Take the following {{.LearningLanguage}} sentence and tokenize it into each word. Please keep any punctuation that is attached
    to any words, do not create separate entries for them. Please dont create separate entries for grammatical structures
    such as sentence particles, instead keep them attached to the words they modify. For each word, create a JSON object matching this
    schema:
    ```
    {
        \"word\": \"<The word in {{.LearningLanguage}} goes here>\",
        \"reading\": \"<If learning Japanese, the word written in hiragana goes here. Otherwise leave this empty.>\",
        \"definition\": \"<The {{.NativeLanguage}} definition of the word goes here>\"
    }
    ```
    Finally, return all of the words as a JSON array following this schema:
    ```
    {
      \"words\": [
         <All of the word JSON objects go here>
      ]
    }
    ```

    Sentence:
    "{{.Input}}"    
    """

}
