import Foundation
import Testing
@testable import StretchyCore

private struct Plug: Error {}

@Suite(.serialized) struct MoverTests {
    @Test func aFolderGoesOutAndComesBackTheSame() throws {
        let place = try Playground()
        let path = try place.folder("old-game", files: ["a.txt": "hello", "deep/er/b.bin": String(repeating: "x", count: 200_000)])
        try FileManager.default.createSymbolicLink(atPath: path + "/link", withDestinationPath: "deep/er/b.bin")
        try FileManager.default.createSymbolicLink(atPath: path + "/broken", withDestinationPath: "/nowhere/at/all")
        try FileManager.default.createDirectory(atPath: path + "/empty", withIntermediateDirectories: true)
        #expect(chmod(path + "/a.txt", 0o750) == 0)
        #expect(setxattr(path + "/a.txt", "com.example.note", "kept", 4, 0, 0) == 0)
        let before = try Fingerprint.of(path, contents: true)

        let mover = Mover(ledger: place.ledger)
        let trip = try mover.stow(path, to: place.drive, reason: "test") { [] }
        #expect(trip.state == .stowed)
        #expect(!place.exists(path))
        #expect(try Fingerprint.of(trip.copy, contents: true).digest == before.digest)
        #expect(place.exists((trip.copy as NSString).deletingLastPathComponent + "/stretchy-receipt.json"))

        let back = try mover.restore(trip)
        #expect(back.state == .restored)
        #expect(try Fingerprint.of(path, contents: true).digest == before.digest)
        #expect(place.exists(trip.copy))
    }

    @Test func spaceIsOnlyClaimedWhenItWentUp() {
        #expect(Surroundings.gained(from: 100, to: 170) == 70)
        #expect(Surroundings.gained(from: 100, to: 100) == nil)
        #expect(Surroundings.gained(from: 100, to: 60) == nil)
        #expect(Surroundings.gained(from: nil, to: 60) == nil)
        #expect(Surroundings.gained(from: 100, to: nil) == nil)
    }

    @Test func aFolderYouAskedForStaysAWhile() throws {
        let place = try Playground()
        let path = try place.folder("old-game")
        let engine = Engine(settings: place.settings(), ledger: place.ledger, home: place.root + "/home", decider: RuleDecider(),
                            openFiles: { _ in false }, syncRoots: { [] })
        #expect(!engine.rules.refusals(for: engine.look(at: path, broughtBack: engine.broughtBack())).contains(.recentlyUsed))
        let trip = try engine.stow(path, reason: "test")
        _ = try engine.restore(trip.id)
        #expect(engine.rules.refusals(for: engine.look(at: path, broughtBack: engine.broughtBack())).contains(.recentlyUsed))
        #expect(throws: MoveError.self) { try engine.stow(path, reason: "test") }
        #expect(place.exists(path))
    }

    @Test func pullingTheDriveMidCopyLeavesTheOriginal() throws {
        let place = try Playground()
        let path = try place.folder("keeper")
        var mover = Mover(ledger: place.ledger)
        mover.pause = { if $0 == .copied { place.unplug() } }
        #expect(throws: (any Error).self) { try mover.stow(path, to: place.drive, reason: "test") { [] } }
        #expect(place.exists(path + "/main.swift"))
        #expect(try place.ledger.read().trips.map(\.state) == [.abandoned])
    }

    @Test func anUnpluggedDriveNeverFillsTheMac() throws {
        let place = try Playground()
        let path = try place.folder("keeper")
        place.unplug()
        try FileManager.default.createDirectory(atPath: place.drive, withIntermediateDirectories: true)  // the empty folder left behind
        #expect(throws: MoveError.driveMissing) { try Mover(ledger: place.ledger).stow(path, to: place.drive, reason: "test") { [] } }
        #expect(place.exists(path))
    }

    @Test func aFolderThatChangesMidCopyStays() throws {
        let place = try Playground()
        let path = try place.folder("busy")
        var mover = Mover(ledger: place.ledger)
        mover.pause = { if $0 == .copied { try Data("new work".utf8).write(to: URL(fileURLWithPath: path + "/new.txt")) } }
        #expect(throws: MoveError.changedWhileCopying) { try mover.stow(path, to: place.drive, reason: "test") { [] } }
        #expect(try String(contentsOfFile: path + "/new.txt", encoding: .utf8) == "new work")
    }

    @Test func aWriteAfterTheCheckStaysToo() throws {
        let place = try Playground()
        let path = try place.folder("busy")
        var mover = Mover(ledger: place.ledger)
        mover.pause = { if $0 == .checked { try Data("late".utf8).write(to: URL(fileURLWithPath: path + "/late.txt")) } }
        #expect(throws: MoveError.changedWhileCopying) { try mover.stow(path, to: place.drive, reason: "test") { [] } }
        #expect(place.exists(path + "/late.txt"))
    }

    @Test func aDamagedCopyIsCaught() throws {
        let place = try Playground()
        let path = try place.folder("precious", files: ["a.txt": "right"])
        var mover = Mover(ledger: place.ledger)
        mover.pause = { point in
            guard point == .copied else { return }
            let copy = try #require(try place.ledger.read().trips.first?.copy) + "/a.txt"
            let date = try FileManager.default.attributesOfItem(atPath: copy)[.modificationDate]!
            try Data("wrong".utf8).write(to: URL(fileURLWithPath: copy))            // same size, same date
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: copy)
        }
        #expect(throws: MoveError.copyDoesNotMatch) { try mover.stow(path, to: place.drive, reason: "test") { [] } }
        #expect(try String(contentsOfFile: path + "/a.txt", encoding: .utf8) == "right")
    }

    @Test func aFileOpenedDuringTheCopyStopsTheMove() throws {
        let place = try Playground()
        let path = try place.folder("opened")
        let asked = Counter()
        #expect(throws: MoveError.refused([.openFiles])) {
            try Mover(ledger: place.ledger).stow(path, to: place.drive, reason: "test") { asked.next() == 1 ? [] : [.openFiles] }
        }
        #expect(place.exists(path))
    }

    @Test(arguments: [Mover.Point.copied, .checked, .renamed, .removed])
    func aCrashAtAnyStepNeverLosesTheFolder(_ point: Mover.Point) throws {
        let place = try Playground()
        let path = try place.folder("crashy", files: ["a.txt": "hello"])
        let before = try Fingerprint.of(path, contents: true).digest
        // A crash runs no clean-up code, so the state is rebuilt by hand: stop at the step, then put the
        // record back to what was on disk at that moment.
        let saved = Box<Trip?>(nil)
        var mover = Mover(ledger: place.ledger)
        mover.pause = { if $0 == point { saved.value = try place.ledger.read().trips.first; throw Plug() } }
        #expect(throws: Plug.self) { try mover.stow(path, to: place.drive, reason: "test") { [] } }
        try place.ledger.write(try #require(saved.value))

        _ = try Mover(ledger: place.ledger).recover()
        let trip = try #require(try place.ledger.read().trips.first)
        if place.exists(path) {
            #expect(trip.state == .abandoned)
            #expect(try Fingerprint.of(path, contents: true).digest == before)
        } else {
            #expect(trip.state == .stowed)
            #expect(try Fingerprint.of(trip.copy, contents: true).digest == before)
        }
        #expect(!place.exists(trip.removalPath))
    }

    @Test func recoveryWaitsForTheDrive() throws {
        let place = try Playground()
        let path = try place.folder("crashy")
        var mover = Mover(ledger: place.ledger)
        let saved = Box<Trip?>(nil)
        mover.pause = { if $0 == .removed { saved.value = try place.ledger.read().trips.first; throw Plug() } }
        #expect(throws: Plug.self) { try mover.stow(path, to: place.drive, reason: "test") { [] } }
        let trip = try #require(saved.value)
        #expect(trip.state == .removing)
        try FileManager.default.createDirectory(atPath: trip.removalPath, withIntermediateDirectories: true)   // half deleted
        place.unplug()
        #expect(try Mover(ledger: place.ledger).recover().isEmpty)
        #expect(place.exists(trip.removalPath))
    }

    @Test func restoreNeverOverwrites() throws {
        let place = try Playground()
        let path = try place.folder("again")
        let mover = Mover(ledger: place.ledger)
        let trip = try mover.stow(path, to: place.drive, reason: "test") { [] }
        try place.folder("again", files: ["mine.txt": "new"])
        #expect(throws: MoveError.placeTaken(path)) { try mover.restore(trip) }
        #expect(try String(contentsOfFile: path + "/mine.txt", encoding: .utf8) == "new")
    }

    @Test func restoreChecksTheCopy() throws {
        let place = try Playground()
        let path = try place.folder("rotten", files: ["a.txt": "right"])
        let mover = Mover(ledger: place.ledger)
        let trip = try mover.stow(path, to: place.drive, reason: "test") { [] }
        try Data("wrong".utf8).write(to: URL(fileURLWithPath: trip.copy + "/a.txt"))
        #expect(throws: MoveError.copyDoesNotMatch) { try mover.restore(trip) }
        #expect(!place.exists(path))
        #expect(!place.exists(trip.restorePath))
    }

    @Test func aFullDriveIsNoticedFirst() throws {
        let place = try Playground(driveMegabytes: 60)
        let path = try place.folder("big")
        #expect(throws: MoveError.driveFull) { try Mover(ledger: place.ledger).stow(path, to: place.drive, reason: "test") { [] } }
        #expect(place.exists(path))
    }
}

final class Counter: @unchecked Sendable {
    private var count = 0
    func next() -> Int { count += 1; return count }
}
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
