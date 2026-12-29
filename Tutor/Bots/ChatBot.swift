//
//  ChatBot.swift
//  Tutor
//
//  Created by Nolan Price on 9/13/24.
//

import Foundation

struct ChatBotMessage {
    let message: String
    let language: String
}

protocol ChatBot {
    
    func getInitialPrompt() async throws -> [ChatBotMessage]?
    func getAnswer(for userInput: String) async throws -> [ChatBotMessage]?
    func getResponseLanguage() -> String
    
}

protocol ConversationFeedbackReporting: AnyObject, ChatBot {
    var onFeedback: ((ConversationFeedback) -> Void)? { get set }
    func getAnswer(for userInput: String, turnID: UUID) async throws -> [ChatBotMessage]?
}
