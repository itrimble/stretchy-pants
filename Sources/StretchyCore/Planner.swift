import Foundation

public struct Plan: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var facts: FolderFacts
        public var decision: Decision
        public var reason: String
        public var id: String { facts.path }
    }
    public struct Kept: Sendable, Equatable, Identifiable {
        public var facts: FolderFacts
        public var why: [String]
        public var id: String { facts.path }
    }
    public var freeBytes: Int64
    public var neededBytes: Int64
    public var moves: [Item]
    public var kept: [Kept]

    public var expectedGain: Int64 { moves.reduce(0) { $0 + $1.facts.expectedGain } }
    /// True when everything that may move still isn't enough. The person needs to know that.
    public var fallsShort: Bool { neededBytes > expectedGain }
}

public struct Planner: Sendable {
    public var settings: Settings
    public var rules: SafetyRules
    public var decider: any Decider

    public init(settings: Settings, rules: SafetyRules, decider: any Decider) {
        self.settings = settings
        self.rules = rules
        self.decider = decider
    }

    /// - Parameter whenRoomy: plan even above the floor, to show what would happen.
    public func plan(_ folders: [FolderFacts], freeBytes: Int64, whenRoomy: Bool = false) async -> Plan {
        let needed = (freeBytes < settings.floorBytes || whenRoomy) ? max(0, settings.targetBytes - freeBytes) : 0
        var plan = Plan(freeBytes: freeBytes, neededBytes: needed, moves: [], kept: [])
        var stowable: [Plan.Item] = []

        for facts in folders {
            let refusals = rules.refusals(for: facts)
            guard refusals.isEmpty else {
                plan.kept.append(.init(facts: facts, why: refusals.map(\.words)))
                continue
            }
            // Moving clones gives nothing back, however big Finder says they are.
            guard facts.expectedGain >= 10_000_000 else {
                plan.kept.append(.init(facts: facts, why: ["Moving it would free next to nothing."]))
                continue
            }
            guard let decision = try? await decider.decide(facts, now: rules.now) else {
                plan.kept.append(.init(facts: facts, why: ["I couldn't decide, so it stays."]))
                continue
            }
            if decision.choice == .stow {
                stowable.append(.init(facts: facts, decision: decision, reason: Self.reason(for: facts, now: rules.now)))
            } else {
                plan.kept.append(.init(facts: facts, why: ["It looks like you're still using it."]))
            }
        }
        // Longest idle first, then biggest, and stop as soon as there is enough room.
        stowable.sort {
            let a = $0.facts.daysIdle(now: rules.now) ?? 0, b = $1.facts.daysIdle(now: rules.now) ?? 0
            return Int(a / 30) != Int(b / 30) ? a > b : $0.facts.expectedGain > $1.facts.expectedGain
        }
        var gain: Int64 = 0
        for item in stowable {
            if gain < needed { plan.moves.append(item); gain += item.facts.expectedGain }
            else { plan.kept.append(.init(facts: item.facts, why: ["It could go, but there's enough room without it."])) }
        }
        return plan
    }

    /// Written from the facts, not by a model, so it can't say something that isn't so.
    static func reason(for facts: FolderFacts, now: Date) -> String {
        let idle = Int(facts.daysIdle(now: now) ?? 0)
        let age = idle >= 60 ? "\(idle / 30) months" : "\(idle) days"
        var text = "Not touched in \(age)"
        if let git = facts.git, git.hasRemote, git.unpushedCommits == 0 { text += ", and everything is pushed" }
        return text + "."
    }
}
