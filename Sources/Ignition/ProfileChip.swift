import SwiftUI

/// A profile as a small colored capsule: its icon, or its name when it has none.
struct ProfileChip: View {
    @EnvironmentObject var state: AppState
    let name: String
    var dimmed = false
    /// Show the name next to the icon.
    var showName = false

    var body: some View {
        let color = state.simpleMode ? Color.green : state.color(of: name)
        HStack(spacing: 4) {
            if state.simpleMode {
                Image(systemName: "checkmark")
                Text("Saved")
            } else if let icon = state.icon(of: name) {
                Image(systemName: icon)
                if showName { Text(state.title(of: name)) }
            } else {
                Text(state.title(of: name))
            }
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(color.opacity(dimmed ? 0.10 : 0.22), in: .capsule)
        .foregroundStyle(color.opacity(dimmed ? 0.6 : 1))
    }
}

/// Which profile a page edits (Dock layout, login apps, folders, ...). Settings and
/// software choose their profile per item, so only these layout pages need it.
struct ProfileTargetPicker: View {
    @EnvironmentObject var state: AppState
    /// How many things of this page's kind a profile has (Dock items, folders, dotfiles…), shown on its button.
    var count: ((String) -> Int)?

    var body: some View {
        // One setup: nothing to choose.
        if !state.simpleMode {
            // All profiles with their names; when that is too wide, the others as icons with the list of names behind
            // the arrow; with a great many, the chosen one alone as a drop-down.
            ViewThatFits(in: .horizontal) {
                strip
                icons
                dropDown
            }
        }
    }

    private func select(_ name: String) {
        state.device.editingProfile = name
        state.saveDevice()
    }

    /// One profile of the strip. `full`: with its name and count, else only its icon (or first letter).
    private func segment(_ name: String, full: Bool) -> some View {
        Button { select(name) } label: { pill(name, full: full) }
            .buttonStyle(.plain)
            .help(state.title(of: name) + (state.layers.contains(name) ? "" : " – this Mac does not use this profile"))
    }

    private func pill(_ name: String, full: Bool, arrow: Bool = false) -> some View {
        let color = state.color(of: name)
        let selected = state.device.editingProfile == name
        return HStack(spacing: 6) {
            if let icon = state.icon(of: name) { Image(systemName: icon) }
            else if !full { Text(String(name.prefix(1)).uppercased()) }
            if full { Text(state.title(of: name)).lineLimit(1) }
            // The count stays with the icon when there is no room for the name.
            if let n = count?(name), n > 0 { Text("\(n)").font(.caption.weight(.semibold)).opacity(0.7) }
            if arrow { Image(systemName: "chevron.down").font(.caption2.weight(.bold)).opacity(0.7) }
        }
        .font(.callout.weight(selected ? .semibold : .medium))
        .padding(.horizontal, full ? 14 : 9).frame(height: 28)
        .frame(minWidth: full ? nil : 34)
        // Icon and count read as one thing: without the name they get a faint pill of their own.
        .background(color.opacity(selected ? 0.24 : (full ? 0 : 0.08)), in: .capsule)
        .foregroundStyle(color.opacity(selected ? 1 : 0.8))
        .contentShape(.capsule)
    }

    private var strip: some View {
        HStack(spacing: 2) {
            ForEach(state.orderedProfiles, id: \.self) { segment($0, full: true) }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
    }

    private var icons: some View {
        HStack(spacing: 3) {
            ForEach(state.orderedProfiles, id: \.self) { segment($0, full: $0 == state.device.editingProfile) }
            Menu { choices } label: {
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .frame(width: 30, height: 28).contentShape(.capsule)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("All profiles")
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
    }

    private var dropDown: some View {
        Menu { choices } label: { pill(state.device.editingProfile, full: true, arrow: true) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .padding(3)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
    }

    /// The profiles by name, for the arrow and the drop-down.
    @ViewBuilder
    private var choices: some View {
        ForEach(state.orderedProfiles, id: \.self) { name in
            let n = count?(name) ?? 0
            Button { select(name) } label: {
                Label(state.title(of: name) + (n > 0 ? " (\(n))" : ""),
                      systemImage: state.device.editingProfile == name ? "checkmark" : (state.icon(of: name) ?? "square.stack.3d.up"))
            }
        }
    }
}

extension View {
    /// The profile choice of a page, floating under the toolbar: the toolbar keeps its room for the page's own buttons,
    /// and the list fades out softly beneath the bar. Nothing is shown while there is only one profile.
    func profileBar(count: @escaping (String) -> Int) -> some View { modifier(ProfileBar(count: count)) }
}

private struct ProfileBar: ViewModifier {
    @EnvironmentObject var state: AppState
    let count: (String) -> Int

    func body(content: Content) -> some View {
        if state.simpleMode {
            content
        } else {
            content.safeAreaBar(edge: .top, spacing: 0) {
                ProfileTargetPicker(count: count)
                    .padding(.horizontal, 24).padding(.top, 2).padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The dashed "+" pill that adds something to a profile: a menu of profiles, or a plain button in simple mode
/// (where it disappears once the item is saved).
struct AddPill: View {
    @EnvironmentObject var state: AppState
    /// Profiles it can still be added to.
    let targets: [String]
    /// "+ Add" instead of a bare "+".
    var labelled = false
    /// Orange: it is not saved anywhere yet.
    var highlight = false
    var help = "Add to a profile"
    let add: (String) -> Void

    var body: some View {
        if state.simpleMode {
            if !targets.isEmpty {
                Button { add(state.mainProfile) } label: { pill }
                    .buttonStyle(.plain).fixedSize()
                    .help("Save it, so Apply sets it up on a Mac restored from your backup")
            }
        } else {
            Menu {
                ForEach(targets, id: \.self) { name in
                    Button { add(name) } label: {
                        Label(state.layers.contains(name) ? state.label(of: name) : "\(state.label(of: name)) (not on this Mac)",
                              systemImage: state.icon(of: name) ?? "square.stack.3d.up")
                    }
                }
            } label: { pill }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(targets.isEmpty)
            .opacity(targets.isEmpty ? 0.4 : 1)
            .help(targets.isEmpty ? "Every profile already has it" : help)
        }
    }

    private var pill: some View {
        HStack(spacing: 3) {
            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
            if labelled || state.simpleMode { Text(state.simpleMode ? "Save" : "Add").font(.caption2.weight(.semibold)) }
        }
        .padding(.horizontal, labelled || state.simpleMode ? 9 : 8).padding(.vertical, 3)
        .background((highlight ? Color.orange : Color.secondary).opacity(0.15), in: .capsule)
        .overlay(Capsule().strokeBorder((highlight ? Color.orange : Color.secondary).opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .foregroundStyle(highlight ? Color.orange : Color.secondary)
        .contentShape(.capsule)
    }
}
