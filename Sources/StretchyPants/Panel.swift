import StretchyCore
import SwiftUI

struct Panel: View {
    @Bindable var model: AppModel
    @State private var showStowed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Waistband(free: model.freeBytes, total: model.totalBytes, floor: model.isReady ? model.settings.floorBytes : nil)
            if let busy = model.busy {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(busy) }
            } else if let note = model.note {
                Label(note, systemImage: "info.circle").fixedSize(horizontal: false, vertical: true)
            }
            if model.isReady { projects } else { setup }
            Divider()
            footer
        }
        .padding(16)
        .background(Brand.navy)
        .foregroundStyle(Brand.cream)
        .tint(Brand.yellow)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var setup: some View {
        Text("Two questions and I'll leave you alone.").font(.headline)
        choice("Where do your projects live?", model.settings.watchedRoots.first) {
            if let path = model.choose("Pick the folder that holds your projects.") { model.settings.watchedRoots = [path]; model.save() }
        }
        choice("Which drive can I use?", model.settings.destination) {
            if let path = model.choose("Pick an external drive or network folder.") { model.settings.destination = path; model.save() }
        }
        Text("I'll ask before every move.").font(.callout).opacity(0.85)
    }

    private func choice(_ title: String, _ value: String?, _ action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                if let value { Text(value).font(.caption).opacity(0.8).lineLimit(1).truncationMode(.middle) }
            }
            Spacer()
            Button(value == nil ? "Choose…" : "Change…", action: action)
        }
    }

    @ViewBuilder private var projects: some View {
        if let plan = model.plan {
            if plan.moves.isEmpty {
                Text(plan.neededBytes > 0 ? "Nothing is safe to move right now." : "Plenty of room. Nothing to do.")
            } else {
                Text("Could go to the drive").font(.headline)
                ScrollView { VStack(spacing: 10) { ForEach(plan.moves) { row($0) } } }.asTallAsNeeded(upTo: 250)
                if plan.fallsShort { Text("That still won't reach your goal. You'd have to pick something yourself.").font(.callout) }
            }
            if !plan.kept.isEmpty {
                DisclosureGroup("Staying put (\(plan.kept.count))") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(plan.kept) { kept in
                                VStack(alignment: .leading) {
                                    Text(kept.facts.name).bold()
                                    Text(kept.why.joined(separator: " ")).font(.caption).opacity(0.85)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.asTallAsNeeded(upTo: 180)
                }
            }
        } else if model.busy == nil {
            Text(model.isTight ? "It's getting snug in here." : "Plenty of room.")
        }
        if !model.stowed.isEmpty {
            DisclosureGroup("On the drive (\(model.stowed.count))", isExpanded: $showStowed) {
                ForEach(model.stowed) { trip in
                    HStack {
                        let name = URL(fileURLWithPath: trip.original).lastPathComponent
                        Text(name)
                        Spacer()
                        Text(AppModel.size(trip.bytes)).font(.caption).opacity(0.85)
                        Button("Bring back") { Task { await model.restore(trip) } }.disabled(model.busy != nil)
                            .named("Bring back \(name)")
                    }
                }
            }
        }
    }

    private func row(_ item: Plan.Item) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.facts.name).bold()
                Text("Frees at least \(AppModel.size(item.facts.expectedGain))").font(.callout)
                Text(item.reason).font(.caption).opacity(0.85)
            }
            Spacer()
            VStack {
                Button("Move") { Task { await model.stow(item) } }.buttonStyle(.borderedProminent).foregroundStyle(Brand.navy)
                    .named("Move \(item.facts.name)")
                Button("Keep") { model.pin(item.facts.path) }.named("Keep \(item.facts.name)")
            }.disabled(model.busy != nil)
        }
        .accessibilityElement(children: .contain)
    }

    private var footer: some View {
        HStack {
            Button("Look now") { Task { await model.look() } }.disabled(!model.isReady || model.busy != nil)
            if model.isReady {
                Toggle("Move without asking", isOn: $model.settings.automatic)
                    .toggleStyle(.checkbox)
                    .onChange(of: model.settings.automatic) { model.save() }
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }
}

private extension View {
    /// VoiceOver reads this, so four buttons in a row aren't all just "Move". The window check finds buttons by it too.
    func named(_ name: String) -> some View { accessibilityLabel(name).accessibilityIdentifier(name) }

    /// The window takes its size from its content, and a scroll view left alone there shrinks to nothing.
    func asTallAsNeeded(upTo limit: CGFloat) -> some View { frame(maxHeight: limit).fixedSize(horizontal: false, vertical: true) }
}

/// The disk as a waistband: yellow is full, and it stretches. The words say the same thing.
struct Waistband: View {
    let free: Int64, total: Int64, floor: Int64?

    var body: some View {
        let used = min(1, max(0, 1 - Double(free) / Double(total)))
        VStack(alignment: .leading, spacing: 6) {
            Text("\(AppModel.size(free)) free").font(.title2.bold())
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Brand.blue.opacity(0.35))
                    Capsule().fill(Brand.yellow).frame(width: space.size.width * used)
                    if let floor {
                        Rectangle().fill(Brand.cream).frame(width: 3)
                            .offset(x: space.size.width * min(1, max(0, 1 - Double(floor) / Double(total))))
                    }
                }
            }
            .frame(height: 18)
            if let floor { Text("The line is your limit: I start making room below \(AppModel.size(floor)).").font(.caption).opacity(0.85) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(AppModel.size(free)) free of \(AppModel.size(total))")
    }
}
