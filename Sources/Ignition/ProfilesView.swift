import SwiftUI
import IgnitionCore

struct ProfilesView: View {
    @EnvironmentObject var state: AppState
    @State private var creating = false
    @State private var starting = false
    @State private var merging = false
    @State private var confirmBack = false
    @State private var editing: String?
    @State private var dragging: String?
    @State private var dragY: CGFloat = 0
    @State private var dropTarget: String?
    @State private var frames: [String: CGRect] = [:]

    private struct Entry: Identifiable { let name: String; let index: Int; var id: String { name } }
    private var entries: [Entry] {
        let names = state.orderedProfiles
        return names.indices.map { Entry(name: names[$0], index: $0) }
    }

    var body: some View {
        ScrollView {
            Group {
                if state.simpleMode { SavedCard { starting = true } } else { list }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Profiles")
        .toolbar { PageToolbar {
            if !state.simpleMode {
                ToolbarItem(placement: .primaryAction) {
                    AddButton(help: "Add a profile") { creating = true }
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        var choices: [AddButton.Choice] = []
                        if state.profileNames.count > 1 {
                            choices.append(.init(title: "Merge Two Profiles…", symbol: "arrow.triangle.merge") { merging = true })
                        } else {
                            choices.append(.init(title: "Back to One Saved Setup…", symbol: "arrow.uturn.backward") { confirmBack = true })
                        }
                        AddButton.popUp(choices)
                    } label: { Label("Profile options", systemImage: "gearshape") }
                    .help("Merge profiles, or go back to a single saved setup")
                }
            }
        } }
        .sheet(isPresented: $merging) { MergeProfilesSheet() }
        .confirmationDialog("Go back to one saved setup?", isPresented: $confirmBack) {
            Button("Go Back") { state.backToSaved() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Profile names disappear again and everything is just saved. Nothing saved is lost.")
        }
        .sheet(isPresented: $creating) { NewProfileSheet() }
        .sheet(isPresented: $starting) { StartProfilesSheet() }
        .sheet(item: Binding(get: { editing.map(EditTarget.init) }, set: { editing = $0?.name })) { target in
            EditProfileSheet(name: target.name)
        }
        .onAppear { if AppPaths.isTestRun, ProcessInfo.processInfo.environment["IGNITION_SHEET"] == "profiles" { starting = true } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            InfoBox("Switch on the profiles this Mac uses.")
            if entries.count > 1 {
                InfoBox("When profiles set the same thing, the lower one wins. Drag a profile to change the order.")
            }
            ForEach(entries) { entry in
                ProfileCard(name: entry.name, position: entry.index, count: entries.count,
                            dragOffset: dragging == entry.name ? dragY : 0,
                            isTarget: dragging != nil && dragging != entry.name && dropTarget == entry.name,
                            onDrag: { y in drag(entry.name, y) },
                            onDrop: { y in drop(entry.name, y) }) { editing = entry.name }
            }
        }
        .coordinateSpace(name: "profile-list")
        .onPreferenceChange(CardFrames.self) { frames = $0 }
    }

    /// The card under the dragged one's middle, if any.
    private func target(for name: String, _ y: CGFloat) -> Entry? {
        guard let frame = frames[name] else { return nil }
        let middle = frame.midY + y
        let cards = entries.compactMap { entry in frames[entry.name].map { (entry, $0) } }
        if let hit = cards.first(where: { $0.1.minY <= middle && middle <= $0.1.maxY }) { return hit.0 }
        if let first = cards.first, middle < first.1.minY { return first.0 }
        return cards.last?.0
    }

    private func drag(_ name: String, _ y: CGFloat) {
        dragging = name
        dragY = y
        dropTarget = target(for: name, y)?.name
    }

    private func drop(_ name: String, _ y: CGFloat) {
        if let hit = target(for: name, y), hit.name != name { state.moveProfile(name, to: hit.index) }
        withAnimation(.snappy) { dragging = nil; dragY = 0; dropTarget = nil }
    }
}

/// Where each profile card sits in the list, so a dragged card knows which one it is over.
private struct CardFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - One setup, no profiles yet

/// What the Profiles page shows while there are no profiles: what is saved, and what profiles are for.
struct SavedCard: View {
    @EnvironmentObject var state: AppState
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Convert to profiles?").font(.title3.weight(.semibold))
                    Text("Profiles help when your Macs are not all set up the same way. What they share goes into one profile, and what differs into others. Each Mac switches on the profiles it uses.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    example("laptopcomputer", "Work Mac", [("square.stack.3d.up", "Base", .blue), ("briefcase", "Work", .violet)])
                    Divider().padding(.leading, 44)
                    example("desktopcomputer", "Home Mac", [("square.stack.3d.up", "Base", .blue), ("house", "Home", .teal)])
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                HStack(spacing: 12) {
                    Text("With one Mac, or Macs that are all alike, you don't need them.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Convert to Profiles…", action: start).buttonStyle(.glassProminent).controlSize(.large)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
        }
    }

    private func example(_ symbol: String, _ mac: String, _ profiles: [(symbol: String, name: String, color: ProfileColor)]) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 32)
            Text(mac)
            Spacer()
            ForEach(profiles, id: \.name) { profile in
                Label(profile.name, systemImage: profile.symbol)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(profile.color.color.opacity(0.22), in: .capsule)
                    .foregroundStyle(profile.color.color)
            }
        }
        .frame(height: 40)
    }
}

/// The rounded square of a profile: its icon, or its first letter.
struct ProfileTile: View {
    let color: Color
    let icon: String?
    let name: String

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(color.opacity(0.22))
            .frame(width: 52, height: 52)
            .overlay {
                if let icon {
                    Image(systemName: icon).font(.system(size: 22, weight: .medium)).foregroundStyle(color)
                } else {
                    Text(String(name.prefix(1)).uppercased()).font(.title2.bold()).foregroundStyle(color)
                }
            }
    }
}

/// How much is in a profile, in one line.
struct ProfileStats: View {
    @EnvironmentObject var state: AppState
    let name: String

    var body: some View {
        let profile = state.profiles[name] ?? Profile()
        let packages = profile.packages.brews.count + profile.packages.casks.count + profile.packages.mas.count
            + profile.packages.manual.count
        let files = Dotfiles.trackedPaths(profiles: [name]).count
        HStack(spacing: 14) {
            stat("slider.horizontal.3", "\(profile.preferences.count)", profile.preferences.count == 1 ? "setting" : "settings")
            stat("square.grid.2x2", "\(packages)", packages == 1 ? "app" : "apps")
            if profile.dock != nil { stat("dock.rectangle", "", "Dock") }
            stat("doc.text", "\(files)", files == 1 ? "file" : "files")
        }
        .padding(.top, 2)
    }

    private func stat(_ symbol: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            if !value.isEmpty { Text(value).fontWeight(.semibold) }
            Text(label).foregroundStyle(.secondary)
        }
        .font(.caption)
    }
}

struct EditTarget: Identifiable {
    let name: String
    var id: String { name }
}

// MARK: - Pickers

struct ColorSwatches: View {
    let selected: ProfileColor?
    let onPick: (ProfileColor) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(ProfileColor.allCases) { c in
                Button { onPick(c) } label: {
                    Circle().fill(c.color).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.primary.opacity(selected == c ? 0.8 : 0), lineWidth: 2))
                }
                .buttonStyle(.plain)
                .help(c.title)
            }
        }
    }
}

struct IconChoices: View {
    let selected: String?
    let tint: Color
    let onPick: (String?) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { onPick(nil) } label: {
                Text("Aa").font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
                    .background(Color.secondary.opacity(selected == nil ? 0.3 : 0.1), in: .rect(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("No icon – show the name")
            ForEach(ProfileIcons.all, id: \.symbol) { item in
                Button { onPick(item.symbol) } label: {
                    Image(systemName: item.symbol).font(.caption)
                        .frame(width: 22, height: 22)
                        .background(tint.opacity(selected == item.symbol ? 0.3 : 0), in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(item.label)
            }
        }
    }
}

// MARK: - New profile

/// What a profile being made is called and looks like.
struct ProfileDraft {
    var name = ""
    var color: ProfileColor = .violet
    var icon: String?
    var onThisMac = true

    var slug: String { AppState.profileSlug(name) }
}

/// Name, color, icon and how they look together: the same fields wherever a profile is named.
struct ProfileFields: View {
    @Binding var draft: ProfileDraft
    let title: String
    let prompt: String
    let taken: Bool
    /// Asks whether this Mac uses it.
    var asksForThisMac = true

    var body: some View {
        Section(title) {
            TextField("Name", text: $draft.name, prompt: Text(prompt))
            if taken { Text("A profile with this name already exists.").font(.caption).foregroundStyle(.red) }
            LabeledContent("Color") { ColorSwatches(selected: draft.color) { draft.color = $0 } }
            LabeledContent("Icon") { IconChoices(selected: draft.icon, tint: draft.color.color) { draft.icon = $0 } }
            if asksForThisMac { Toggle("Use on this Mac", isOn: $draft.onThisMac) }
        }
        Section("Preview") {
            HStack(spacing: 14) {
                ProfileTile(color: draft.color.color, icon: draft.icon, name: draft.name.isEmpty ? prompt : draft.name)
                Text(draft.name.isEmpty ? prompt : draft.slug.capitalized).font(.title2.bold())
                    .foregroundStyle(draft.color.color)
                    .opacity(draft.name.isEmpty ? 0.5 : 1)
            }
        }
    }
}

struct NewProfileSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProfileDraft()

    private var taken: Bool { state.profileNames.contains(draft.slug) }

    var body: some View {
        VStack(spacing: 0) {
            Form { ProfileFields(draft: $draft, title: "New profile", prompt: "School", taken: taken) }
                .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create") {
                    if state.createProfile(draft.name, color: draft.color, icon: draft.icon, active: draft.onThisMac) { dismiss() }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.slug.isEmpty || taken)
            }
            .padding()
        }
        .frame(width: 560, height: 460)
    }
}

/// From one setup to profiles: first a name for what is saved, then the first other profile. Nothing changes until the
/// end.
struct StartProfilesSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var main = ProfileDraft()

    var body: some View {
        VStack(spacing: 0) {
            InfoBox("What is saved so far becomes a profile. You can add more profiles on top of it later.")
                .padding(.horizontal, 20).padding(.top, 20)
            Form {
                ProfileFields(draft: $main, title: "Name what you have saved", prompt: "Base", taken: false, asksForThisMac: false)
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Convert") { if state.startProfiles(main: main) { dismiss() } }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(main.slug.isEmpty)
            }
            .padding()
        }
        .frame(width: 560, height: 420)
        .onAppear {
            let name = state.mainProfile
            main.name = name == "default" ? "Base" : name.capitalized
            main.color = state.profileColor(of: name)
            main.icon = state.icon(of: name) ?? "square.stack.3d.up"
        }
    }
}

struct MergeProfilesSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var target = ""

    /// The profile you started with cannot disappear into another one: it is always the one that stays.
    private var sources: [String] { state.orderedProfiles.filter { $0 != state.mainProfile } }

    var body: some View {
        VStack(spacing: 0) {
            InfoBox("Everything the first profile has is added to the second one, with its files, and the first one is removed. Where both set the same thing, the one lower in the Profiles list wins. The profile you started with stays.")
                .padding(.horizontal, 20).padding(.top, 20)
            Form {
                Picker("Merge", selection: $source) {
                    ForEach(sources, id: \.self) { Text(state.label(of: $0)).tag($0) }
                }
                Picker("into", selection: $target) {
                    ForEach(state.orderedProfiles.filter { $0 != source }, id: \.self) { Text(state.label(of: $0)).tag($0) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Merge") { if state.mergeProfile(source, into: target) { dismiss() } }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(source.isEmpty || target.isEmpty || source == target)
            }
            .padding()
        }
        .frame(width: 520, height: 340)
        .onAppear {
            source = sources.last ?? ""
            target = state.orderedProfiles.first { $0 != source } ?? ""
        }
        .onChange(of: source) { _, new in if target == new { target = state.orderedProfiles.first { $0 != new } ?? "" } }
    }
}

// MARK: - Card

/// One profile at a glance: how it looks, what is in it, and whether this Mac follows it.
struct ProfileCard: View {
    @EnvironmentObject var state: AppState
    let name: String
    /// Place in the layering (0 = the bottom layer).
    var position = 0
    var count = 1
    /// How far the card is dragged from its place (0 when it is not the one being dragged).
    var dragOffset: CGFloat = 0
    /// Another card is being dragged over this one.
    var isTarget = false
    var onDrag: (CGFloat) -> Void = { _ in }
    var onDrop: (CGFloat) -> Void = { _ in }
    let onEdit: () -> Void
    @State private var overTile = false

    var body: some View {
        let color = state.color(of: name)
        card
            .background(GeometryReader { proxy in
                Color.clear.preference(key: CardFrames.self, value: [name: proxy.frame(in: .named("profile-list"))])
            })
            .overlay { if isTarget { RoundedRectangle(cornerRadius: 20).strokeBorder(color, lineWidth: 2) } }
            .offset(y: dragOffset)
            .shadow(color: .black.opacity(dragOffset == 0 ? 0 : 0.35), radius: 14, y: 6)
            .zIndex(dragOffset == 0 ? 0 : 1)
            .onTapGesture(perform: onEdit)
            .contextMenu {
                Button("Edit…", action: onEdit)
            }
    }

    /// The icon, that turns into a grip while the pointer is over it: dragging it moves the whole card.
    private var tile: some View {
        let color = state.color(of: name)
        return ProfileTile(color: color, icon: state.icon(of: name), name: name)
            .overlay {
                if count > 1, overTile || dragOffset != 0 {
                    RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.35))
                        .overlay { Image(systemName: "line.3.horizontal").font(.title2.weight(.semibold)).foregroundStyle(.white) }
                }
            }
            .onHover { inside in
                overTile = inside
                if count > 1 { if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
            }
            .gesture(count > 1 ? DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { onDrag($0.translation.height) }
                .onEnded { onDrop($0.translation.height) } : nil)
            .help(count > 1 ? "Drag to change the order. A profile lower in the list wins over the ones above it." : "")
    }

    private var card: some View {
        let on = state.layers.contains(name)
        let needed = state.requiredBy(name)
        let color = state.color(of: name)
        return HStack(spacing: 16) {
                tile
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(name.capitalized).font(.title3.weight(.semibold))
                        if !on {
                            Text("Not on this Mac").font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.15), in: .capsule)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ProfileStats(name: name)
                }
                Spacer(minLength: 12)
                // With a single profile there is nothing to switch.
                if state.profileNames.count > 1 {
                VStack(alignment: .trailing, spacing: 8) {
                    Toggle("", isOn: Binding(get: { on }, set: { _ in state.toggleActive(name) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!needed.isEmpty)
                        .help(needed.isEmpty
                              ? (on ? "This Mac follows it – switch off" : "Make this Mac follow it")
                              : "This Mac needs at least one profile")
                    Text(on ? "On this Mac" : "Off").font(.caption).foregroundStyle(.secondary)
                }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(on ? color.opacity(0.10) : .clear), in: .rect(cornerRadius: 20))
            .opacity(on ? 1 : 0.8)
            .contentShape(.rect(cornerRadius: 20))
    }
}

// MARK: - Edit

/// Name, color and icon of a profile, and deleting it.
struct EditProfileSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let name: String
    @State private var draft = ProfileDraft()
    @State private var confirmDelete = false

    private var taken: Bool { draft.slug != name && state.profileNames.contains(draft.slug) }

    private func save() {
        if draft.color != state.profileColor(of: name) { state.setColor(draft.color, of: name) }
        if draft.icon != state.icon(of: name) { state.setIcon(draft.icon, of: name) }
        if state.renameProfile(name, to: draft.name) { dismiss() }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form { ProfileFields(draft: $draft, title: "Profile", prompt: name.capitalized, taken: taken, asksForThisMac: false) }
                .formStyle(.grouped)
            HStack {
                if name != state.mainProfile {
                    Button("Delete this profile…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(.glass)
                        .tint(.red)
                        .help("Its settings, apps and files are removed from your setup. Nothing is uninstalled from this Mac.")
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Button("Done", action: save).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .disabled(draft.slug.isEmpty || taken)
            }
            .padding()
        }
        .frame(width: 560, height: 420)
        .onAppear {
            draft = ProfileDraft(name: name.capitalized, color: state.profileColor(of: name), icon: state.icon(of: name))
        }
        .confirmationDialog("Delete the “\(name.capitalized)” profile?", isPresented: $confirmDelete) {
            Button("Delete profile", role: .destructive) {
                state.deleteProfile(name)
                dismiss()
            }
        } message: {
            Text("Its settings, apps and files are removed from your setup. Nothing is uninstalled from this Mac.")
        }
    }
}
