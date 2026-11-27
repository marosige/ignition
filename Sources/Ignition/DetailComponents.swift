import SwiftUI

/// A titled glass card, used on the software detail pages.
struct DetailCard<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
        }
    }
}

/// One "label: value" line inside a `DetailCard`.
struct DetailRow<Value: View>: View {
    let label: String
    let value: Value

    init(_ label: String, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
            value
            Spacer(minLength: 0)
        }
        .font(.body)
        .padding(.vertical, 9)
    }
}

/// Which profiles include this software and which ignore it: two cards, one roomy row per profile with a switch.
/// Including adds it to that profile (Apply installs it); ignoring tells the profile it is not wanted (never
/// installed, never reported as missing). A profile does one or the other: switching one on turns the other off.
struct ProfilesCard: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    let ref: PackageRef
    var comment: String?

    var body: some View {
        if ref.isIgnitionTool {
            DetailCard(state.simpleMode ? "Your Setup" : "Profiles") {
                Text("Ignition installs this itself, so no profile is needed.")
                    .foregroundStyle(.secondary).padding(.vertical, 12)
            }
        } else if state.simpleMode {
            let name = state.mainProfile
            let saved = !store.profiles(containing: ref, state: state).isEmpty
            let ignored = store.ignoringProfiles(ref, state: state).contains(name)
            DetailCard("Included") {
                Toggle(isOn: Binding(get: { saved }, set: { on in
                    if on { store.add(ref, comment: comment, to: name, state: state) }
                    else { store.remove(ref, from: name, state: state) }
                })) {
                    Text("Keep in your setup")
                }
                .toggleStyle(.switch).padding(.vertical, 12)
                Divider()
                note("Apply installs it on every Mac that uses your setup. Turning it off doesn't uninstall it here.")
            }
            DetailCard("Ignored") {
                Toggle(isOn: Binding(get: { ignored }, set: { store.setIgnored(ref, $0, in: name, state: state) })) {
                    Text("Ignore in your setup")
                }
                .toggleStyle(.switch).padding(.vertical, 12)
                Divider()
                note("Not wanted: Apply never installs it, and it is not listed as unsaved.")
            }
        } else {
            let have = store.profiles(containing: ref, state: state)
            let ignoring = store.ignoringProfiles(ref, state: state)
            DetailCard("Included") {
                ForEach(Array(state.profileNames.enumerated()), id: \.element) { index, name in
                    if index > 0 { Divider() }
                    includedRow(name, have: have)
                }
                Divider()
                note("Apply installs it on Macs that use these profiles. Turning one off doesn't uninstall it here.")
            }
            DetailCard("Ignored") {
                ForEach(Array(state.profileNames.enumerated()), id: \.element) { index, name in
                    if index > 0 { Divider() }
                    ignoredRow(name, ignoring: ignoring)
                }
                Divider()
                note("Known to the profile but not wanted: Apply never installs it there, and it is not listed as missing from a profile. Ignoring takes it out of that profile.")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
    }

    private func profileLabel(_ name: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            ProfileChip(name: name, dimmed: !state.layers.contains(name), showName: true)
                .scaleEffect(1.15, anchor: .leading)
                .frame(minWidth: 110, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.layers.contains(name) ? "On this Mac" : "Not on this Mac")
                    .font(.callout).foregroundStyle(.secondary)
                if let detail { Text(detail).font(.caption).foregroundStyle(.tertiary) }
            }
        }
    }

    @ViewBuilder
    private func includedRow(_ name: String, have: [String]) -> some View {
        let direct = have.contains(name)
        let via = state.resolve([name]).first { $0 != name && have.contains($0) }
        HStack(spacing: 12) {
            profileLabel(name, detail: via.map { "Included through \(state.title(of: $0))" })
            Spacer()
            // A profile that builds on one that has it gets it from there: shown off and locked.
            Toggle("", isOn: Binding(
                get: { direct && via == nil },
                set: { on in
                    if on {
                        store.add(ref, comment: comment, to: name, state: state)
                        // Profiles built on this one now get it from here, so their own entry is redundant.
                        for child in state.profileNames where child != name
                            && state.resolve([child]).contains(name) && have.contains(child) {
                            store.remove(ref, from: child, state: state)
                        }
                    } else { store.remove(ref, from: name, state: state) }
                }))
                .labelsHidden().toggleStyle(.switch)
                .disabled(via != nil)
        }
        .padding(.vertical, 12)
    }

    private func ignoredRow(_ name: String, ignoring: [String]) -> some View {
        HStack(spacing: 12) {
            profileLabel(name, detail: nil)
            Spacer()
            Toggle("", isOn: Binding(
                get: { ignoring.contains(name) },
                set: { store.setIgnored(ref, $0, in: name, state: state) }))
                .labelsHidden().toggleStyle(.switch)
        }
        .padding(.vertical, 12)
    }
}

/// Big header button: add this software to a profile without installing it.
struct AddToProfileButton: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    let ref: PackageRef
    var comment: String?

    var body: some View {
        if !ref.isIgnitionTool {
            let have = store.profiles(containing: ref, state: state)
            // Profiles that build on one that already has it get it from there.
            let missing = state.profileNames.filter { name in
                !have.contains(name) && !state.resolve([name]).contains(where: have.contains)
            }
            if state.simpleMode {
                if !missing.isEmpty {
                    Button { store.add(ref, comment: comment, to: state.mainProfile, state: state) } label: {
                        Label("Save", systemImage: "plus")
                    }
                    .buttonStyle(.glass).controlSize(.large)
                    .help("Keep it in your setup without installing it")
                }
            } else {
            Menu {
                ForEach(missing, id: \.self) { name in
                    Button {
                        store.add(ref, comment: comment, to: name, state: state)
                    } label: {
                        Label(state.layers.contains(name) ? state.title(of: name) : "\(state.title(of: name)) (not on this Mac)",
                              systemImage: state.symbol(of: name))
                    }
                }
            } label: {
                Label("Add to Profile", systemImage: "plus")
            }
            .menuStyle(.button).buttonStyle(.glass).controlSize(.large)
            .disabled(missing.isEmpty)
            .help(missing.isEmpty ? "Every profile already has it" : "Add to a profile without installing it")
            }
        }
    }
}

/// Small button that moves an item to another profile. Shows nothing when there is no other profile.
struct ProfileMoveMenu: View {
    @EnvironmentObject var state: AppState
    /// The profile the item is in now.
    let from: String
    let onMove: (String) -> Void

    var body: some View {
        let others = state.profileNames.filter { $0 != from }
        if !others.isEmpty {
            Menu {
                ForEach(others, id: \.self) { target in
                    Button { onMove(target) } label: {
                        Label(state.title(of: target), systemImage: state.symbol(of: target))
                    }
                }
            } label: {
                Label("Move to profile", systemImage: "arrow.left.arrow.right").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Move to another profile")
        }
    }
}


/// The icon for an app that is not installed on this Mac: its saved icon (from the repository) in a faded tile, or
/// the same dashed tile everywhere (Dock, login apps…) when none is saved yet.
struct MissingAppIcon: View {
    @EnvironmentObject var state: AppState
    var name: String = ""
    var size: CGFloat = 26
    var body: some View {
        let _ = state.iconRevision
        if let image = AppIconStore.image(for: name) {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size)
                .opacity(0.55).saturation(0.6)
                .help("Not installed on this Mac")
        } else {
            Image(systemName: "questionmark.app.dashed")
                .font(.system(size: size * 0.62))
                .foregroundStyle(.orange)
                .frame(width: size, height: size)
                .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: size * 0.24))
                .help("Not installed on this Mac")
        }
    }
}
