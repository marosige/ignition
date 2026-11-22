import SwiftUI
import IgnitionCore

struct ProfilesView: View {
    @EnvironmentObject var state: AppState
    @State private var creating = false
    @State private var starting = false
    @State private var editing: String?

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
            }
        } }
        .sheet(isPresented: $creating) { NewProfileSheet() }
        .sheet(isPresented: $starting) { StartProfilesSheet() }
        .sheet(item: Binding(get: { editing.map(EditTarget.init) }, set: { editing = $0?.name })) { target in
            EditProfileSheet(name: target.name)
        }
        .onAppear { if AppPaths.isTestRun, ProcessInfo.processInfo.environment["IGNITION_SHEET"] == "profiles" { starting = true } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                InfoBox("Switch on the profiles this Mac uses.")
                // The order matters when two profiles set the same thing.
                FieldInfo("The profiles this Mac uses are layered from the top of the list downwards. When two of them set the same thing, the one lower in the list overrides the one above it. Use the arrows on a profile to move it.")
                    .padding(.top, 12)
            }
            .padding(.bottom, 4)
            ForEach(entries) { entry in
                ProfileCard(name: entry.name, position: entry.index, count: entries.count) { editing = entry.name }
            }
        }
    }
}

// MARK: - One setup, no profiles yet

/// What the Profiles page shows while there are no profiles: what is saved, and what profiles are for.
struct SavedCard: View {
    @EnvironmentObject var state: AppState
    let start: () -> Void

    var body: some View {
        let saved = state.profiles[state.mainProfile] ?? Profile()
        let empty = saved == Profile() && Dotfiles.trackedPaths(profiles: [state.mainProfile]).isEmpty
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                ProfileTile(color: empty ? .secondary : .green, icon: empty ? "tray" : "checkmark", name: "")
                VStack(alignment: .leading, spacing: 4) {
                    Text(empty ? "Nothing saved yet" : "Saved").font(.title3.weight(.semibold))
                    if empty { Text("Overview lists what there is to save.").font(.caption).foregroundStyle(.secondary) }
                    else { ProfileStats(name: state.mainProfile) }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(empty ? .clear : Color.green.opacity(0.10)), in: .rect(cornerRadius: 20))

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Use multiple profiles?").font(.title3.weight(.semibold))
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
                    Button("Use Multiple Profiles…", action: start).buttonStyle(.glassProminent).controlSize(.large)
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
    @State private var other = ProfileDraft()
    @State private var second = false

    private var sameName: Bool { !other.slug.isEmpty && other.slug == main.slug }

    var body: some View {
        VStack(spacing: 0) {
            InfoBox(second ? "It starts empty. You can add more profiles later."
                           : "What is saved so far becomes one profile. Others come on top of it.")
                .padding(.horizontal, 20).padding(.top, 20)
            Form {
                if second {
                    ProfileFields(draft: $other, title: "Add a profile", prompt: "Work", taken: sameName)
                } else {
                    ProfileFields(draft: $main, title: "Name what you have saved", prompt: "Base", taken: false, asksForThisMac: false)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Spacer()
                if second {
                    Button("Back") { second = false }.buttonStyle(.glass)
                    Button("Create") { if state.startProfiles(main: main, other: other) { dismiss() } }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(other.slug.isEmpty || sameName)
                } else {
                    Button("Continue") { second = true }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(main.slug.isEmpty)
                }
            }
            .padding()
        }
        .frame(width: 560, height: 480)
        .onAppear {
            let name = state.mainProfile
            main.name = name == "default" ? "Base" : name.capitalized
            main.color = state.profileColor(of: name)
            main.icon = state.icon(of: name) ?? "square.stack.3d.up"
            other.color = main.color == .violet ? .blue : .violet
        }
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
    let onEdit: () -> Void

    var body: some View {
        let on = state.layers.contains(name)
        let needed = state.requiredBy(name)
        let color = state.color(of: name)
            HStack(spacing: 16) {
                ProfileTile(color: color, icon: state.icon(of: name), name: name)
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
                // Order: lower overrides higher.
                if count > 2, position > 0 {
                    VStack(spacing: 2) {
                        Button { state.moveProfile(name, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(position <= 1)
                        Button { state.moveProfile(name, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(position >= count - 1)
                    }
                    .buttonStyle(.borderless).controlSize(.small)
                    .help("Move up or down. A profile lower in the list overrides the ones above it.")
                }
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
            .onTapGesture(perform: onEdit)
            .contextMenu {
                Button("Edit…", action: onEdit)
            }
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
