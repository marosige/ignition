import SwiftUI
import IgnitionCore

struct ProfilesView: View {
    @EnvironmentObject var state: AppState
    @State private var creating = false
    @State private var editing: String?

    private struct Entry: Identifiable { let name: String; let index: Int; var id: String { name } }
    private var entries: [Entry] {
        let names = state.orderedProfiles
        return names.indices.map { Entry(name: names[$0], index: $0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    InfoBox(state.simpleMode
                        ? "One profile is enough if you have one Mac, or all your Macs are set up the same way. If they differ, keep what they share in \(state.mainProfile.capitalized) and add a profile per kind of Mac, for example Work and Home. Each Mac turns on the profiles it uses."
                        : "Switch on the profiles this Mac uses. \(state.mainProfile.capitalized) is always on.")
                    // The order matters when two profiles set the same thing.
                    FieldInfo("Profiles are layered from \(state.mainProfile.capitalized) at the top of the list downwards. When two profiles set the same thing, the one lower in the list overrides the one above it. Use the arrows on a profile to move it.")
                        .padding(.top, 12)
                }
                .padding(.bottom, 4)
                ForEach(entries) { entry in
                    ProfileCard(name: entry.name, depth: 0, position: entry.index, count: entries.count) { editing = entry.name }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Profiles")
        .toolbar { PageToolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { creating = true } label: { Label("New Profile", systemImage: "plus") }
                    .labelStyle(.titleAndIcon)
            }
        } }
        .sheet(isPresented: $creating) { NewProfileSheet() }
        .sheet(item: Binding(get: { editing.map(EditTarget.init) }, set: { editing = $0?.name })) { target in
            EditProfileSheet(name: target.name)
        }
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

struct NewProfileSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var parent = ""
    @State private var color: ProfileColor = .violet
    @State private var icon: String?

    private var taken: Bool {
        let slug = name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return state.profileNames.contains(slug)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("New profile") {
                    TextField("Name", text: $name, prompt: Text("e.g. School"))
                    if taken { Text("A profile with this name already exists.").font(.caption).foregroundStyle(.red) }
                    LabeledContent("Color") { ColorSwatches(selected: color) { color = $0 } }
                    LabeledContent("Icon") { IconChoices(selected: icon, tint: color.color) { icon = $0 } }
                }
                Section("Preview") {
                    HStack(spacing: 8) {
                        if let icon { Image(systemName: icon) }
                        Text(name.isEmpty ? "Name" : name.capitalized).font(.headline)
                    }
                    .foregroundStyle(color.color)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.glass)
                Spacer()
                Button("Create") {
                    if state.createProfile(name, color: color, icon: icon) { dismiss() }
                }
                .buttonStyle(.glassProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || taken)
            }
            .padding()
        }
        .frame(width: 520, height: 520)
    }
}

// MARK: - Card

/// One profile at a glance: how it looks, what it builds on, what is in it, and whether this Mac follows it.
struct ProfileCard: View {
    @EnvironmentObject var state: AppState
    let name: String
    let depth: Int
    /// Place in the layering, from the bottom (0 = Default).
    var position = 0
    var count = 1
    let onEdit: () -> Void

    var body: some View {
        let profile = state.profiles[name] ?? Profile()
        let on = state.layers.contains(name)
        let needed = state.requiredBy(name)
        let color = state.color(of: name)
        let packages = profile.packages.brews.count + profile.packages.casks.count + profile.packages.mas.count
            + profile.packages.manual.count
        let files = Dotfiles.trackedPaths(profiles: [name]).count
        HStack(alignment: .top, spacing: 8) {
            if depth > 0 {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(.tertiary)
                    .padding(.top, 22)
                    .frame(width: CGFloat(depth) * 26, alignment: .trailing)
            }
            HStack(spacing: 16) {
                tile(color: color, icon: state.icon(of: name))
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
                    HStack(spacing: 14) {
                        stat("slider.horizontal.3", "\(profile.preferences.count)", profile.preferences.count == 1 ? "setting" : "settings")
                        stat("square.grid.2x2", "\(packages)", packages == 1 ? "app" : "apps")
                        if profile.dock != nil { stat("dock.rectangle", "", "Dock") }
                        stat("doc.text", "\(files)", files == 1 ? "file" : "files")
                    }
                    .padding(.top, 2)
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
                              : "\(needed.map(\.capitalized).joined(separator: ", ")) builds on it")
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

    private func tile(color: Color, icon: String?) -> some View {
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

    private func stat(_ symbol: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.caption)
    }
}

// MARK: - Edit

/// Name, what it builds on, color, icon – everything about how a profile looks and relates.
struct EditProfileSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let name: String
    @State private var confirmDelete = false

    var body: some View {
        let profile = state.profiles[name] ?? Profile()
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 14).fill(state.color(of: name).opacity(0.22))
                            .frame(width: 52, height: 52)
                            .overlay {
                                if let icon = state.icon(of: name) {
                                    Image(systemName: icon).font(.system(size: 22, weight: .medium)).foregroundStyle(state.color(of: name))
                                } else {
                                    Text(String(name.prefix(1)).uppercased()).font(.title2.bold()).foregroundStyle(state.color(of: name))
                                }
                            }
                        Text(name.capitalized).font(.title2.bold()).foregroundStyle(state.color(of: name))
                    }
                }
                Section("Look") {
                    LabeledContent("Color") {
                        ColorSwatches(selected: state.profileColor(of: name)) { state.setColor($0, of: name) }
                    }
                    LabeledContent("Icon") {
                        IconChoices(selected: profile.icon, tint: state.color(of: name)) { state.setIcon($0, of: name) }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                if name != state.mainProfile {
                    Button("Delete this profile…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(.glass)
                        .tint(.red)
                        .help("Its settings, apps and files are removed from your setup. Nothing is uninstalled from this Mac.")
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.glassProminent)
            }
            .padding()
        }
        .frame(width: 560, height: 540)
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
