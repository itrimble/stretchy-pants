import Foundation
import StretchyCore

let usage = """
stretchy: room for one more project

  stretchy setup --watch FOLDER [--watch FOLDER] --to DRIVE [--floor GB] [--target GB]
  stretchy look                what would move, and why the rest stays (changes nothing)
  stretchy stow FOLDER         move one folder to the drive, checked before the original goes
  stretchy stowed              what is on the drive
  stretchy back ID             bring a folder back
  stretchy makeroom --yes      move folders until there is enough room
  stretchy recover             sort out a move that was cut short
"""

func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

do {
    var arguments = Array(CommandLine.arguments.dropFirst())
    let command = arguments.isEmpty ? "help" : arguments.removeFirst()
    var settings = try Settings.load(from: Settings.file)
    let problems = settings.problems
    if command != "setup", !problems.isEmpty { fail(problems.joined(separator: "\n")) }
    let engine = Engine(settings: settings)

    switch command {
    case "setup":
        var roots: [String] = []
        while !arguments.isEmpty {
            let flag = arguments.removeFirst()
            guard !arguments.isEmpty else { fail("\(flag) needs a value.") }
            let value = arguments.removeFirst()
            func gigabytes() -> Int64 {
                guard let number = Double(value), number >= 1, number < 1_000_000 else { fail("\(flag) needs a number of GB.") }
                return Int64(number * 1e9)
            }
            switch flag {
            case "--watch": roots.append(value)
            case "--to": settings.destination = value
            case "--floor": settings.floorBytes = gigabytes()
            case "--target": settings.targetBytes = gigabytes()
            default: fail("I don't know \(flag).")
            }
        }
        if !roots.isEmpty { settings.watchedRoots = roots }
        guard settings.problems.isEmpty else { fail(settings.problems.joined(separator: "\n")) }
        try settings.save(to: Settings.file)
        print("Saved. Nothing has moved. Try: stretchy look")
    case "look":
        guard !settings.watchedRoots.isEmpty else { fail("Tell me what to watch first: stretchy setup --watch FOLDER --to DRIVE") }
        let plan = await engine.plan(whenRoomy: arguments.contains("--anyway"))
        print("\(size(plan.freeBytes)) free. " + (plan.neededBytes > 0 ? "I'd like \(size(plan.neededBytes)) more." : "That's enough room."))
        for item in plan.moves {
            print("  would move  \(item.facts.name)  at least \(size(item.facts.expectedGain))  \(item.reason)  [\(item.decision.source), \(Int(item.decision.confidence * 100))%]")
        }
        for kept in plan.kept { print("  stays       \(kept.facts.name)  \(kept.why.joined(separator: " "))") }
        if plan.fallsShort { print("That still isn't enough. You'd need to pick something yourself.") }
    case "stow":
        guard let path = arguments.first, path.hasPrefix("/") else { fail("Give me the folder's full path.") }
        let trip = try engine.stow(path, reason: "You asked.")
        print("Moved and checked. \(trip.gained.map { "Free space went up by \(size($0)). " } ?? "")To undo: stretchy back \(trip.id)")
    case "stowed":
        let (trips, damaged) = try engine.ledger.read()
        for trip in trips where trip.state == .stowed { print("\(trip.id)  \(trip.original)  \(size(trip.bytes))") }
        if !damaged.isEmpty { fail("I can't read these records: \(damaged.joined(separator: ", "))") }
    case "back":
        guard let id = arguments.first else { fail("Which one? See: stretchy stowed") }
        let trip = try engine.restore(id)
        print("It's back at \(trip.original). The copy is still on the drive.")
    case "makeroom":
        guard arguments == ["--yes"] else { fail("This moves folders. Look first, then add --yes.") }
        await engine.makeRoom { result in
            switch result {
            case .success(let trip): print("Moved \(trip.original)")
            case .failure(let error): print("Left one alone: \(error)")
            }
        }
    case "recover":
        let fixed = try Mover(ledger: engine.ledger).recover()
        print(fixed.isEmpty ? "Nothing to sort out." : fixed.map { "\($0.original): \($0.state.rawValue)" }.joined(separator: "\n"))
    default: print(usage)
    }
} catch { fail("\(error)") }
