import Foundation

public struct Decision: Codable, Sendable, Equatable {
    public enum Choice: String, Codable, Sendable { case keep, stow }
    public var choice: Choice
    /// How sure, from 0.5 (a coin toss) to 1.
    public var confidence: Double
    /// Who decided: the model, or the plain rule used when the model isn't running.
    public var source: String

    public init(choice: Choice, confidence: Double, source: String) {
        self.choice = choice
        self.confidence = confidence
        self.source = source
    }
}

/// Answers one question: is this folder finished with for now? It cannot name a path, run anything or
/// overrule a `Refusal`. The worst a wrong answer can do is suggest a folder that can be brought back.
public protocol Decider: Sendable {
    func decide(_ facts: FolderFacts, now: Date) async throws -> Decision
}

/// The fallback, and the bar the model has to beat.
public struct RuleDecider: Decider {
    public var idleDays: Double
    public init(idleDays: Double = 30) { self.idleDays = idleDays }

    public func decide(_ facts: FolderFacts, now: Date) async throws -> Decision {
        let idle = facts.daysIdle(now: now) ?? 0
        let distance = min(abs(idle - idleDays) / idleDays, 1)
        return Decision(choice: idle >= idleDays ? .stow : .keep, confidence: 0.5 + distance / 2, source: "rule")
    }
}

/// Uses the model when it answers and the rule when it doesn't, and says which.
public struct FallbackDecider: Decider {
    let first: any Decider, second: any Decider
    public init(first: any Decider, second: any Decider = RuleDecider()) { self.first = first; self.second = second }
    public func decide(_ facts: FolderFacts, now: Date) async throws -> Decision {
        do { return try await first.decide(facts, now: now) }
        catch { return try await second.decide(facts, now: now) }
    }
}
