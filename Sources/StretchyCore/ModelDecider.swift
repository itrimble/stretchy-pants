import Foundation

public enum ModelError: Error, Equatable { case notLocal, badAnswer, unavailable(Int), undecided }

/// Asks T-Decision, a model that picks between given options instead of writing text, through a llama.cpp
/// server on this Mac. It gets names, sizes and dates, and can only answer "keep" or "stow".
public struct ModelDecider: Decider {
    let endpoint: URL
    let session: URLSession
    /// Below this the model is guessing, and a guess is not a reason to move someone's work.
    public var minimumConfidence: Double
    /// How much of the model's weight must land on the two letters. Often it is little (half of real questions
    /// gave less than 0.23, the lowest 0.02) and the order it put folders in still held up. Next to nothing
    /// means something other than this model is answering.
    public var minimumLabelMass: Double

    /// Token ids for the answer letters A and B in T-Decision's label map.
    static let labels = [32, 33]

    public init(url: String, minimumConfidence: Double = 0.65, minimumLabelMass: Double = 0.01, session: URLSession? = nil) throws {
        guard let base = URL(string: url), base.scheme == "http", ["127.0.0.1", "localhost", "[::1]", "::1"].contains(base.host() ?? "") else {
            throw ModelError.notLocal
        }
        endpoint = base.appendingPathComponent("completion")
        self.minimumConfidence = minimumConfidence
        self.minimumLabelMass = minimumLabelMass
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.connectionProxyDictionary = [:]
        self.session = session ?? URLSession(configuration: configuration)
    }

    public func decide(_ facts: FolderFacts, now: Date) async throws -> Decision {
        // Asked twice with the options swapped, so a liking for the first letter cancels out.
        let keepFirst = try await probabilityOfFirst(Self.prompt(facts, now: now, options: [Self.keep, Self.stow]))
        let stowFirst = try await probabilityOfFirst(Self.prompt(facts, now: now, options: [Self.stow, Self.keep]))
        let stow = ((1 - keepFirst) + stowFirst) / 2
        let choice: Decision.Choice = stow >= 0.5 ? .stow : .keep
        let confidence = max(stow, 1 - stow)
        if choice == .stow, confidence < minimumConfidence { return Decision(choice: .keep, confidence: confidence, source: "model, unsure") }
        return Decision(choice: choice, confidence: confidence, source: "model")
    }

    static let keep = "Keep it on the Mac: someone is likely to work on it in the next month"
    static let stow = "Move it to the external drive: nobody is likely to work on it in the next month"

    static func prompt(_ facts: FolderFacts, now: Date, options: [String]) -> String {
        let question = "A Mac is running out of disk space. Should this project folder stay on the Mac, or move to an external drive from which it can be brought back?"
        return "<|im_start|>user\nDecide using the state below. Return only the label of the best option.\n"
            + "State:\n\(state(facts, now: now))\nQuestion:\n\(question)\nOptions:\nA: \(options[0])\nB: \(options[1])"
            + "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    }

    /// A folder name is text a stranger may have chosen. It goes in as data, trimmed and with the model's
    /// control marks taken out, and the answer can still only be one of two letters.
    static func state(_ facts: FolderFacts, now: Date) -> String {
        // Single characters, not whole marks: cutting "<|" out of "<<||" would leave a new one behind.
        let name = String(String.UnicodeScalarView(facts.name.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !"<>|".unicodeScalars.contains($0)
        }).prefix(80))
        var state: [String: Any] = ["folder": name, "size_gb": rounded(Double(facts.allocatedBytes) / 1e9)]
        if let changed = facts.lastChange { state["days_since_a_file_changed"] = rounded(now.timeIntervalSince(changed) / 86_400) }
        if let git = facts.git {
            if let commit = git.lastCommit { state["days_since_last_commit"] = rounded(now.timeIntervalSince(commit) / 86_400) }
            state["commits_in_last_30_days"] = git.commitsLast30Days
        } else { state["uses_git"] = false }
        let data = (try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func rounded(_ value: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.1f", max(0, value))) }

    private func probabilityOfFirst(_ prompt: String) async throws -> Double {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "prompt": prompt, "n_predict": 1, "temperature": 0, "cache_prompt": false, "stream": false,
            "ignore_eos": true, "n_probs": 256, "post_sampling_probs": false,
        ])
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ModelError.unavailable(status) }
        return try Self.read(data, minimumLabelMass: minimumLabelMass)
    }

    /// The share of the two options' weight that went to the first one.
    static func read(_ data: Data, minimumLabelMass: Double) throws -> Double {
        struct Reply: Decodable {
            struct Position: Decodable { let top_logprobs: [Row] }
            struct Row: Decodable { let id: Int; let logprob: Double }
            let completion_probabilities: [Position]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let rows = reply.completion_probabilities.first?.top_logprobs else { throw ModelError.badAnswer }
        let weights = labels.map { label in rows.first { $0.id == label }.map { exp($0.logprob) } ?? 0 }
        let mass = weights.reduce(0, +)
        guard mass.isFinite, mass <= 1.001 else { throw ModelError.badAnswer }
        guard mass >= minimumLabelMass else { throw ModelError.undecided }
        return weights[0] / mass
    }
}
