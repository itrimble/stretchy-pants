import Foundation

/// The one place the app and the command line tool share: look, plan, move, bring back.
public struct Engine: Sendable {
    public var settings: Settings
    public var ledger: Ledger
    public var home: String
    public var decider: any Decider
    /// Replaced in tests, so they never depend on what this Mac happens to have open or synced.
    public var openFiles: @Sendable (String) -> Bool?
    public var syncRoots: @Sendable () -> [String]?

    public init(settings: Settings, ledger: Ledger = Ledger(), home: String = NSHomeDirectory(), decider: (any Decider)? = nil,
                openFiles: @escaping @Sendable (String) -> Bool? = Surroundings.hasOpenFiles(in:),
                syncRoots: (@Sendable () -> [String]?)? = nil) {
        self.settings = settings
        self.ledger = ledger
        self.home = home
        self.openFiles = openFiles
        self.syncRoots = syncRoots ?? { Surroundings.syncRoots(home: home) }
        if let decider { self.decider = decider }
        else if settings.model.enabled, let model = try? ModelDecider(url: settings.model.url) { self.decider = FallbackDecider(first: model) }
        else { self.decider = RuleDecider() }
    }

    var rules: SafetyRules {
        SafetyRules(settings: settings, home: home, discoveredSyncRoots: syncRoots(),
                    destinationIsEncrypted: settings.destination.map(Surroundings.isEncrypted) ?? false)
    }

    /// When each folder was last brought back.
    func broughtBack() -> [String: Date] {
        let trips = (try? ledger.read().trips) ?? []
        return Dictionary(trips.filter { $0.state == .restored }.map { (SafetyRules.real($0.original), $0.updated) }, uniquingKeysWith: max)
    }

    /// Bringing a folder back restores its old dates too. Asking for it counts as using it, or it would go straight out again.
    func look(at path: String, broughtBack: [String: Date]) -> FolderFacts {
        var facts = Inventory.look(at: path)
        if let last = facts.lastChange, let back = broughtBack[SafetyRules.real(path)] { facts.lastChange = max(last, back) }
        return facts
    }

    public func plan(whenRoomy: Bool = false) async -> Plan {
        let free = Surroundings.freeBytes(at: settings.watchedRoots.first ?? home) ?? 0
        let back = broughtBack()
        let folders = Inventory.candidates(in: settings.watchedRoots).map { look(at: $0, broughtBack: back) }
        return await Planner(settings: settings, rules: rules, decider: decider).plan(folders, freeBytes: free, whenRoomy: whenRoomy)
    }

    /// Looks at the folder again from scratch. A plan may be minutes old, and minutes are enough to start work.
    public func stow(_ path: String, reason: String) throws -> Trip {
        guard let destination = settings.destination, FileManager.default.fileExists(atPath: destination) else { throw MoveError.driveMissing }
        return try Mover(ledger: ledger).stow(path, to: destination, reason: reason) { [self] in
            var found = rules.refusals(for: look(at: path, broughtBack: broughtBack()))
            switch openFiles(path) {
            case .some(true): found.append(.openFiles)
            case .none: found.append(.openFilesUnknown)
            case .some(false): break
            }
            return found
        }
    }

    public func restore(_ id: String) throws -> Trip {
        guard let trip = try ledger.read().trips.first(where: { $0.id == id }) else { throw MoveError.notStowed }
        return try Mover(ledger: ledger).restore(trip)
    }

    /// What the automatic mode does. Moves one folder, measures, and stops as soon as there is enough room.
    public func makeRoom(progress: (Result<Trip, Error>) -> Void) async {
        let plan = await plan()
        for item in plan.moves {
            if let free = Surroundings.freeBytes(at: settings.watchedRoots.first ?? home), free >= settings.targetBytes { return }
            do { progress(.success(try stow(item.facts.path, reason: item.reason))) }
            catch {
                progress(.failure(error))
                // A folder that can't move is skipped. A drive that's gone or full stops everything.
                if let move = error as? MoveError, move == .driveMissing || move == .driveFull { return }
            }
        }
    }
}
