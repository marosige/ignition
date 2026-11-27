import SwiftUI
import IgnitionCore

/// Gives its content at most `cap` points of width, and takes no more room than the content needs (unlike
/// `frame(maxWidth:)`). With `ViewThatFits` inside: names while they fit in the cap, icons when they do not.
struct WidthCap: Layout {
    var cap: CGFloat

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? cap, cap), height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A profile as a small colored capsule: icon and name, or (without `showName`) its icon, its first letter when it
/// has none.
struct ProfileChip: View {
    @EnvironmentObject var state: AppState
    let name: String
    var dimmed = false
    /// Show the name next to the icon.
    var showName = false

    var body: some View {
        ChipFace(look: state.look(of: name), simple: state.simpleMode, dimmed: dimmed, showName: showName)
    }
}

/// How a profile looks on a chip or in a menu, as plain values: views made from it do not watch the app's state.
struct ProfileLook: Equatable {
    let name: String
    /// "Work" (or "your setup" in simple mode).
    let title: String
    /// "Work" (or "Saved" in simple mode), for chips and buttons.
    let label: String
    /// The symbol that stands for it in menus.
    let symbol: String
    /// Its own icon, if it has one.
    let icon: String?
    /// Its color, as the palette entry: two `Color`s made from the same entry do not compare equal (each holds its
    /// own light/dark provider), and a look has to, or every chip drawn from it would redraw on every change.
    let palette: ProfileColor
    /// Switched on for this Mac.
    let onMac: Bool

    var color: Color { palette.color }
}

/// A profile chip drawn from its look (see `ProfileChip`).
struct ChipFace: View {
    let look: ProfileLook
    let simple: Bool
    var dimmed = false
    var showName = false

    var body: some View {
        let color = simple ? Color.green : look.color
        HStack(spacing: 4) {
            if simple {
                Image(systemName: "checkmark")
                Text("Saved")
            } else {
                MarkFace(look: look, showName: showName)
            }
        }
        .font(.caption2.weight(.semibold))
        .frame(minWidth: 12)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(color.opacity(dimmed ? 0.10 : 0.22), in: .capsule)
        .foregroundStyle(color.opacity(dimmed ? 0.6 : 1))
    }
}

/// What stands for a profile inside a pill: icon and name, or only the icon (the first letter when there is none).
/// The icons share one height, so pills with and without an icon are equally tall. Long names are cut off.
struct ProfileMark: View {
    @EnvironmentObject var state: AppState
    let name: String
    let showName: Bool

    var body: some View { MarkFace(look: state.look(of: name), showName: showName) }
}

/// `ProfileMark` drawn from a profile's look.
struct MarkFace: View {
    let look: ProfileLook
    let showName: Bool

    var body: some View {
        let mark = HStack(spacing: 4) {
            if let icon = look.icon {
                Image(systemName: icon).frame(height: 12)
            } else if !showName {
                Text(String(look.name.prefix(1)).uppercased())
            }
            if showName {
                Text(look.title).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 120, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        // The name is the tooltip only where it is not written out.
        if showName { mark } else { mark.help(look.title) }
    }
}

/// The profiles side by side, one of them chosen: which profile a page edits, or whose items a list shows (then with
/// "Any profile" first). Each profile keeps its color and icon.
struct ProfileStrip: View {
    @EnvironmentObject var state: AppState
    /// What comes before the profiles (its value is nil): "Any profile", or "This Mac".
    struct First {
        let title: String
        let symbol: String
        static let any = First(title: "Any profile", symbol: "square.stack.3d.up")
        @MainActor static func thisMac(_ state: AppState) -> First {
            First(title: "This Mac", symbol: HardwareInfo.current.symbol(forName: state.device.deviceName))
        }
    }

    /// nil: the first entry.
    let selection: String?
    var first: First?
    /// How many things of this page's kind a profile has (Dock items, settings, apps…), shown in its pill.
    var count: ((String?) -> Int)?
    let select: (String?) -> Void

    private var entries: [String?] { (first == nil ? [] : [nil]) + state.orderedProfiles.map { $0 } }

    private func title(_ name: String?) -> String { name.map { state.label(of: $0) } ?? first?.title ?? "" }
    private func color(_ name: String?) -> Color {
        guard let name else { return .accentColor }
        // "Saved" is green only when there is something saved.
        return state.simpleMode ? (nothing(name) ? .secondary : .green) : state.color(of: name)
    }
    private func nothing(_ name: String) -> Bool { count.map { $0(name) == 0 } ?? false }
    private func symbol(_ name: String?) -> String { name.map { state.symbol(of: $0) } ?? first?.symbol ?? "circle" }

    var body: some View {
        // All profiles with their names; when that is too wide, the others as icons with the list of names behind
        // the arrow; with a great many, the chosen one alone as a drop-down.
        ViewThatFits(in: .horizontal) {
            strip
            icons
            dropDown
        }
    }

    /// One profile of the strip. `full`: with its name and count, else only its icon (or first letter) and count.
    private func segment(_ name: String?, full: Bool) -> some View {
        Button { select(name) } label: { pill(name, full: full) }
            .buttonStyle(.plain)
            .help(title(name) + (name.map { !state.layers.contains($0) } == true ? " – this Mac does not use this profile" : ""))
    }

    private func pill(_ name: String?, full: Bool, arrow: Bool = false) -> some View {
        let color = color(name)
        let selected = selection == name
        return HStack(spacing: 6) {
            if let name {
                if state.simpleMode { Image(systemName: nothing(name) ? "tray" : "checkmark") }
                else if let icon = state.icon(of: name) { Image(systemName: icon) }
                else if !full { Text(String(name.prefix(1)).uppercased()) }
            } else {
                Image(systemName: symbol(nil))
            }
            if full { Text(title(name)).lineLimit(1) }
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
            ForEach(entries, id: \.self) { segment($0, full: true) }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
    }

    private var icons: some View {
        HStack(spacing: 3) {
            ForEach(entries, id: \.self) { segment($0, full: $0 == selection) }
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
        Menu { choices } label: { pill(selection, full: true, arrow: true) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .padding(3)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
    }

    /// The profiles by name, for the arrow and the drop-down.
    @ViewBuilder
    private var choices: some View {
        ForEach(entries, id: \.self) { name in
            let n = count?(name) ?? 0
            Button { select(name) } label: {
                Label(title(name) + (n > 0 ? " (\(n))" : ""), systemImage: selection == name ? "checkmark" : symbol(name))
            }
        }
    }
}

extension View {
    /// Which profile a page edits, floating under the toolbar: the toolbar keeps its room for the page's own buttons,
    /// and the list fades out softly beneath the bar. Nothing is shown while there is only one profile.
    func profileBar(count: @escaping (String) -> Int) -> some View { modifier(ProfileBar(count: count)) }

    /// Whose items a list shows ("Any profile" or one of them), in the same bar. Shown only while `visible`.
    func profileFilterBar(visible: Bool, selection: Binding<String?>, count: @escaping (String?) -> Int) -> some View {
        modifier(ProfileFilterBar(visible: visible, selection: selection, count: count))
    }
}

private struct ProfileBar: ViewModifier {
    @EnvironmentObject var state: AppState
    let count: (String) -> Int

    func body(content: Content) -> some View {
        content.safeAreaBar(edge: .top, spacing: 0) {
            if !state.simpleMode {
                ProfileStrip(selection: state.device.editingProfile, count: { $0.map(count) ?? 0 }) { name in
                    guard let name else { return }
                    state.device.editingProfile = name
                    state.saveDevice()
                }
                .profileBarPlace()
            }
        }
    }
}

private struct ProfileFilterBar: ViewModifier {
    @EnvironmentObject var state: AppState
    let visible: Bool
    @Binding var selection: String?
    let count: (String?) -> Int

    func body(content: Content) -> some View {
        content.safeAreaBar(edge: .top, spacing: 0) {
            if visible, !state.simpleMode {
                ProfileStrip(selection: selection, first: .any, count: count) { selection = $0 }
                    .profileBarPlace()
            }
        }
        // A profile that was deleted or renamed meanwhile: back to all of them.
        .onAppear { if let name = selection, state.profiles[name] == nil { selection = nil } }
    }
}

extension View {
    /// "This Mac" and the profiles, always shown: what the Mac has now, or what a profile (the setup) has saved.
    func thisMacBar(selection: Binding<String?>, count: @escaping (String?) -> Int) -> some View {
        modifier(ThisMacBar(selection: selection, count: count))
    }
}

private struct ThisMacBar: ViewModifier {
    @EnvironmentObject var state: AppState
    @Binding var selection: String?
    let count: (String?) -> Int

    func body(content: Content) -> some View {
        content.safeAreaBar(edge: .top, spacing: 0) {
            ProfileStrip(selection: selection, first: .thisMac(state), count: count) { selection = $0 }
                .profileBarPlace()
        }
    }
}

/// On "This Mac": saves what the Mac has now. Straight into the setup with one profile, else with a choice of profile.
/// Asks before it replaces something else.
struct SaveThisMacButton: View {
    @EnvironmentObject var state: AppState
    /// "Dock layout", for the question.
    let what: String
    /// There is nothing to save.
    var empty = false
    /// The profile has exactly this already.
    let same: (String) -> Bool
    /// The profile has something else, that would be replaced.
    let replaces: (String) -> Bool
    let save: (String) -> Void
    @State private var asking: String?

    private func request(_ name: String) {
        if replaces(name) { asking = name } else { save(name) }
    }

    var body: some View {
        Group {
            if state.simpleMode {
                let done = !empty && same(state.mainProfile)
                Button { request(state.mainProfile) } label: {
                    Label(done ? "Saved" : "Save", systemImage: done ? "checkmark" : "tray.and.arrow.down")
                }
                .disabled(done || empty)
                .modifier(ProminentWhen(on: !done && !empty))
            } else {
                Button {
                    AddButton.popUp(state.orderedProfiles.map { name in
                        let note = same(name) ? " – saved" : (replaces(name) ? " – replaces its \(what)" : "")
                        return .init(title: state.label(of: name) + note, symbol: state.symbol(of: name)) { if !same(name) { request(name) } }
                    })
                } label: { Label("Save to…", systemImage: "tray.and.arrow.down") }
                .disabled(empty)
                .modifier(ProminentWhen(on: !empty && !state.layers.contains(where: same)))
            }
        }
        .labelStyle(.titleAndIcon)
        .help("Save the \(what) of this Mac")
        .alert("Replace the saved \(what)?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button("Replace") { if let name = asking { save(name) }; asking = nil }
            Button("Cancel", role: .cancel) { asking = nil }
        } message: {
            Text("What \(asking.map { state.title(of: $0) } ?? "") has now is replaced with the \(what) of this Mac. The Mac itself does not change.")
        }
    }
}

private extension View {
    func profileBarPlace() -> some View {
        padding(.horizontal, 24).padding(.top, 2).padding(.bottom, 8).frame(maxWidth: .infinity)
    }
}

/// The dashed "+" pill that adds something to a profile: a menu of profiles, or a plain button in simple mode
/// (where it disappears once the item is saved).
struct AddPill: View {
    @EnvironmentObject var state: AppState
    /// Profiles it can still be added to.
    let targets: [String]
    /// Profiles that can ignore it instead (the menu then ends with "Ignore in…").
    var ignoreTargets: [String] = []
    /// "+ Add" instead of a bare "+".
    var labelled = false
    /// Orange: it is not saved anywhere yet.
    var highlight = false
    var help = "Add to a profile"
    let add: (String) -> Void
    var ignore: ((String) -> Void)?

    var body: some View {
        AddPillFace(looks: state.looks, simple: state.simpleMode, mainProfile: state.mainProfile, targets: targets,
                    ignoreTargets: ignoreTargets, labelled: labelled, highlight: highlight, help: help, add: add, ignore: ignore)
    }
}

/// `AddPill` drawn from plain values (the profiles' looks), for lists whose rows do not watch the app's state.
struct AddPillFace: View {
    let looks: [String: ProfileLook]
    let simple: Bool
    let mainProfile: String
    let targets: [String]
    var ignoreTargets: [String] = []
    var labelled = false
    var highlight = false
    var help = "Add to a profile"
    let add: (String) -> Void
    var ignore: ((String) -> Void)?

    private var canIgnore: Bool { ignore != nil && !ignoreTargets.isEmpty }

    var body: some View {
        if simple {
            if !targets.isEmpty {
                Button { add(mainProfile) } label: { pill }
                    .buttonStyle(.plain).fixedSize()
                    .help("Save it, so Apply sets it up on a Mac restored from your backup")
            }
        } else {
            Menu {
                if canIgnore, let ignore {
                    Section("Include") { includeItems }
                    Section("Ignore") {
                        ForEach(ignoreTargets, id: \.self) { name in
                            Button { ignore(name) } label: { profileLabel(name) }
                        }
                    }
                } else {
                    includeItems
                }
            } label: { pill }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(targets.isEmpty && !canIgnore)
            .opacity(targets.isEmpty && !canIgnore ? 0.4 : 1)
            .help(targets.isEmpty && !canIgnore ? "Every profile already has it" : help)
        }
    }

    @ViewBuilder
    private var includeItems: some View {
        ForEach(targets, id: \.self) { name in
            Button { add(name) } label: { profileLabel(name) }
        }
    }

    @ViewBuilder
    private func profileLabel(_ name: String) -> some View {
        if let look = looks[name] {
            Label(look.onMac ? look.label : "\(look.label) (not on this Mac)", systemImage: look.symbol)
        } else {
            Text(name)
        }
    }

    private var pill: some View {
        HStack(spacing: 3) {
            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
            if labelled || simple { Text(simple ? "Save" : "Add").font(.caption2.weight(.semibold)) }
        }
        .padding(.horizontal, labelled || simple ? 9 : 8).padding(.vertical, 3)
        .background((highlight ? Color.orange : Color.secondary).opacity(0.15), in: .capsule)
        .overlay(Capsule().strokeBorder((highlight ? Color.orange : Color.secondary).opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .foregroundStyle(highlight ? Color.orange : Color.secondary)
        .contentShape(.capsule)
    }
}
