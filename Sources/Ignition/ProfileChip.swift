import SwiftUI

/// A profile as a small colored capsule: its icon, or its name when it has none.
struct ProfileChip: View {
    @EnvironmentObject var state: AppState
    let name: String
    var dimmed = false
    /// Show the name next to the icon.
    var showName = false

    var body: some View {
        let color = state.color(of: name)
        HStack(spacing: 4) {
            if let icon = state.icon(of: name) {
                Image(systemName: icon)
                if showName { Text(name.capitalized) }
            } else {
                Text(name.capitalized)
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
        HStack(spacing: 10) {
            Text("Edit for").font(.callout).foregroundStyle(.secondary)
            // A segmented-control sized strip; each profile keeps its own icon and color.
            HStack(spacing: 4) {
                ForEach(state.profileNames, id: \.self) { name in
                    let color = state.color(of: name)
                    let selected = state.device.editingProfile == name
                    Button {
                        state.device.editingProfile = name
                        state.saveDevice()
                    } label: {
                        HStack(spacing: 6) {
                            if let icon = state.icon(of: name) { Image(systemName: icon) }
                            Text(name.capitalized)
                            if let count {
                                let n = count(name)
                                Text("\(n)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(color.opacity(n > 0 ? 0.25 : 0.08), in: .capsule)
                                    .opacity(n > 0 ? 1 : 0.55)
                            }
                        }
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(color.opacity(selected ? 0.28 : 0), in: .capsule)
                        .overlay(Capsule().stroke(color.opacity(selected ? 0.9 : 0), lineWidth: 1.5))
                        .foregroundStyle(color.opacity(selected ? 1 : 0.75))
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.06), in: .capsule)
            if !state.layers.contains(state.device.editingProfile) {
                Text("not on this Mac").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
