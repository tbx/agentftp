import Foundation

/// The question before Claude changes something on a server. It appears inside Claude:
/// as a form with buttons that the model cannot answer, where the client can show one,
/// otherwise as a question in the chat that has to be answered before a second call works.
final class Approval {
    typealias JSON = [String: Any]

    /// Ends the call for now: the client shows the form and calls again with the answer (MCP 2026-07-28).
    struct FormNeeded: Error { var result: JSON }
    /// Ends the call for now: Claude asks in the chat and calls again with the code.
    struct ChatNeeded: Error { var result: JSON }
    struct Refused: Error { var text: String }

    enum Way { case form, liveForm, chat }

    /// What was asked. A yes counts once, and only for exactly this.
    struct Plan { var action: [String], folder: String, made = Date(), isChat = false }

    final class Store {
        private let lock = NSLock()
        private var plans: [String: Plan] = [:]
        func add(_ plan: Plan) -> String {
            let code = UUID().uuidString
            lock.withLock {
                plans = plans.filter { Date().timeIntervalSince($0.value.made) < 24 * 3600 }
                plans[code] = plan
            }
            return code
        }
        func look(_ code: String) -> Plan? { lock.withLock { plans[code] } }
        func take(_ code: String) -> Plan? { lock.withLock { plans.removeValue(forKey: code) } }
    }

    /// Nobody reads a question and answers it faster than this. Stops a model that confirms its own question at once.
    static let shortestAnswer: TimeInterval = 3

    private let store: Store, way: Way
    private var state: String?, response: JSON?, code: String?
    /// Asks over the open connection and waits (older MCP versions). nil: no answer.
    private let live: (JSON) -> JSON?

    init(store: Store, way: Way, state: String?, responses: JSON?, code: String?, live: @escaping (JSON) -> JSON?) {
        self.store = store; self.way = way; self.state = state; self.code = code; self.live = live
        response = responses?["ok"] as? JSON
    }

    /// The folder the user already typed into the form, when this call brings back an answer.
    var folder: String? { (state ?? code).flatMap(store.look)?.folder }

    /// Whether this call brings the answer to the second question. The first one was answered with yes then.
    func isSecond(_ action: [String]) -> Bool { (state ?? code).flatMap(store.look)?.action == Self.second(action) }
    private static func second(_ action: [String]) -> [String] { action + ["second question"] }

    /// For everything that cannot be undone: a second question after the first yes.
    func getAgain(_ action: [String], question: String, folder: String? = nil) throws {
        _ = try get(Self.second(action), question: question, folder: folder, canEdit: false)
    }

    /// Returns when the user agreed, with the folder they left or typed in the form.
    func get(_ action: [String], question: String, folder: String? = nil, canEdit: Bool = true) throws -> String? {
        let plan = Plan(action: action, folder: folder ?? "")
        if let state {
            self.state = nil
            guard let asked = store.take(state), !asked.isChat, asked.action == action, asked.folder == plan.folder else {
                throw Refused(text: "This answer does not belong to this action any more. Nothing was changed. Call the tool again without it.")
            }
            return try read(response, plan, question)
        }
        if let code {
            self.code = nil
            guard let asked = store.look(code), asked.isChat, asked.action == action, asked.folder == plan.folder else {
                throw Refused(text: "This confirmation does not belong to this action. Nothing was changed. Call the tool without confirmation and ask the user again.")
            }
            guard Date().timeIntervalSince(asked.made) >= Self.shortestAnswer else {
                throw Refused(text: "The user cannot have answered yet. Ask them, end your turn and wait for their answer.")
            }
            guard store.take(code) != nil else { throw Refused(text: "This confirmation was already used.") }
            return folder
        }
        let field = canEdit ? folder : nil
        switch way {
        case .form:
            throw FormNeeded(result: ["resultType": "input_required", "requestState": store.add(plan),
                                      "inputRequests": ["ok": ["method": "elicitation/create", "params": form(question, field)] as JSON]])
        case .liveForm: return try read(live(form(question, field)), plan, question)
        case .chat: throw chat(plan, question)
        }
    }

    private func form(_ question: String, _ folder: String?) -> JSON {
        var fields: JSON = [:]
        if let folder {
            fields["folder"] = ["type": "string", "title": L("Folder on the server", "Ordner auf dem Server"), "description": L("If it is not the right one, change it here.", "Stimmt er nicht, ändere ihn hier."),
                                "default": folder, "minLength": 1, "maxLength": 1000] as JSON
        }
        return ["mode": "form", "message": question, "requestedSchema": ["type": "object", "properties": fields] as JSON]
    }

    private func read(_ response: JSON?, _ plan: Plan, _ question: String) throws -> String? {
        switch response?["action"] as? String {
        case "accept":
            guard !plan.folder.isEmpty else { return nil }
            let typed = ((response?["content"] as? JSON)?["folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return typed.isEmpty ? plan.folder : typed
        case "decline":
            throw Refused(text: "The user said no. Nothing was changed. Ask what they want instead; do not try the same again unless they ask.")
        default:
            // Closed, timed out, or the client could not show it after all.
            throw chat(plan, question)
        }
    }

    private func chat(_ plan: Plan, _ question: String) -> ChatNeeded {
        var plan = plan
        plan.isChat = true
        return ChatNeeded(result: [
            "status": "needs_user_confirmation", "changed": false, "question": question, "confirmation": store.add(plan),
            "next": "Nothing was changed. Ask the user this question in the chat now, in their language, and end your turn. "
                + "Only after a clear yes to exactly this, call the tool again with the same arguments and this confirmation. "
                + "If they name another folder, call again with that one and without confirmation."])
    }

    /// Names come from outside: no line breaks or invisible signs that could fake other text in the question.
    static func clean(_ name: String) -> String {
        let bad = CharacterSet.controlCharacters.union(.newlines)
        let text = String(String.UnicodeScalarView(name.unicodeScalars.map { bad.contains($0) ? "?" : $0 }))
        return text.count > 200 ? text.prefix(120) + " … " + text.suffix(70) : text
    }

    static func list(_ names: [String]) -> String {
        names.prefix(6).map { L("“\(clean($0))”", "„\(clean($0))“") }.joined(separator: ", ") + (names.count > 6 ? L(" and \(names.count - 6) more", " und \(names.count - 6) weitere") : "")
    }
}
