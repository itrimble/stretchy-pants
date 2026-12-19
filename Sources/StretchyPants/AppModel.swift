import AppKit
import Observation
import StretchyCore

@MainActor @Observable final class AppModel {
    var settings = Settings()
    var plan: Plan?
    var trips: [Trip] = []
    var busy: String?
    var note: String?
    var freeBytes: Int64 = 0
    var totalBytes: Int64 = 1
    @ObservationIgnored private var timer: Timer?

    init() {
        do { settings = try Settings.load(from: Settings.file) }
        catch { note = "I couldn't read my settings, so I'm not moving anything." }
        measure()
        Task {
            let fixed = await Task.detached { try? Mover().recover() }.value ?? []
            if !fixed.isEmpty { note = "Sorted out \(fixed.count) move\(fixed.count == 1 ? "" : "s") that got cut short." }
            reload()
            await check()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
    }

    var isReady: Bool { !settings.watchedRoots.isEmpty && settings.destination != nil && settings.problems.isEmpty }
    var isTight: Bool { isReady && freeBytes < settings.floorBytes }
    var freeText: String { Self.size(freeBytes) }
    var stowed: [Trip] { trips.filter { $0.state == .stowed } }
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    func measure() {
        let place = settings.watchedRoots.first ?? NSHomeDirectory()
        freeBytes = Surroundings.freeBytes(at: place) ?? 0
        totalBytes = max(1, Surroundings.totalBytes(at: place) ?? 1)
    }

    func reload() {
        guard let read = try? Ledger().read() else { note = "I couldn't read the list of stowed folders."; return }
        trips = read.trips
        if !read.damaged.isEmpty { note = "\(read.damaged.count) record(s) of stowed folders are damaged. The copies are still on the drive." }
    }

    /// Every 15 minutes: measure, and look at the folders only when the disk is getting tight.
    func check() async {
        measure()
        guard isTight, busy == nil else { return }
        await look(whenRoomy: false)
        guard settings.automatic, let plan, !plan.moves.isEmpty else { return }
        for item in plan.moves where freeBytes < settings.targetBytes { await stow(item) }
    }

    func look(whenRoomy: Bool = true) async {
        guard isReady, busy == nil else { return }
        busy = "Looking at your projects…"
        let engine = Engine(settings: settings)
        plan = await Task.detached { await engine.plan(whenRoomy: whenRoomy) }.value
        busy = nil
        measure()
    }

    func stow(_ item: Plan.Item) async {
        guard busy == nil else { return }
        busy = "Moving \(item.facts.name)…"
        let engine = Engine(settings: settings)
        let result = await Task.detached { Result { try engine.stow(item.facts.path, reason: item.reason) } }.value
        busy = nil
        switch result {
        case .success(let trip): note = "\(item.facts.name) is on the drive." + (trip.gained.map { " You got back \(Self.size($0))." } ?? "")
        case .failure(let error): note = "\(item.facts.name) stayed put. \(error)"
        }
        plan?.moves.removeAll { $0.id == item.id }
        reload()
        measure()
    }

    func restore(_ trip: Trip) async {
        guard busy == nil else { return }
        let name = URL(fileURLWithPath: trip.original).lastPathComponent
        busy = "Bringing back \(name)…"
        let engine = Engine(settings: settings)
        let result = await Task.detached { Result { try engine.restore(trip.id) } }.value
        busy = nil
        switch result {
        case .success: note = "\(name) is back where it was. The copy is still on the drive."
        case .failure(let error): note = "\(name) is still on the drive. \(error)"
        }
        reload()
        measure()
    }

    func pin(_ path: String) {
        settings.pinned.append(path)
        plan?.moves.removeAll { $0.facts.path == path }
        save()
    }

    func save() {
        guard settings.problems.isEmpty else { note = settings.problems.joined(separator: " "); return }
        do { try settings.save(to: Settings.file) } catch { note = "I couldn't save that. \(error.localizedDescription)" }
        measure()
    }

    func choose(_ prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = prompt
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
