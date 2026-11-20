import SwiftUI
import AppKit
import IgnitionCore

/// What this Mac has that the setup does not list yet, grouped the way the capture sheet shows it.
struct CaptureCandidates {
    var software: [(ref: PackageRef, comment: String?)] = []
    /// Of `software`: apps from the web that Homebrew can install (saved as Homebrew apps, so Apply installs them).
    var viaHomebrew = 0
    var settings: [PreferenceDef] = []
    var dock: [DockItem] = []
    var sidebar: [SidebarItem]?
    var dotfiles: [String] = []

    var isEmpty: Bool { software.isEmpty && settings.isEmpty && dock.isEmpty && (sidebar ?? []).isEmpty && dotfiles.isEmpty }
}

extension AppState {
    /// Opens "Back Up This Mac". Nothing is created until something is saved, so Cancel leaves no trace.
    func beginCapture() { navigate(to: .capture) }

    /// Works out what "Back Up This Mac" can add. Software comes from the store (refreshed by the caller).
    func captureCandidates(store: BrewStore) -> CaptureCandidates {
        var c = CaptureCandidates()
        let saved = viewEffective
        func missing(_ ref: PackageRef) -> Bool { !ref.isIgnitionTool && !ref.contains(in: saved.packages) }
        for p in store.installed where missing(p.ref) { c.software.append((p.ref, p.desc)) }
        for m in store.masEntries where missing(.mas(m.id, m.name)) { c.software.append((.mas(m.id, m.name), nil)) }
        for app in store.otherApps {
            if let cask = store.otherMatches[app.name], missing(cask.ref) {
                c.software.append((cask.ref, cask.desc)); c.viaHomebrew += 1
            } else if store.otherMatches[app.name] == nil, missing(.manual(app.name)) {
                c.software.append((.manual(app.name), nil))
            }
        }
        for ext in store.vscodeInstalled.sorted() where missing(.vscode(ext)) { c.software.append((.vscode(ext), nil)) }
        c.settings = unplannedSettings
        let dock = Setup.currentDock()
        if saved.dock != dock { c.dock = dock }
        if let sidebar = Setup.currentSidebar(), saved.finderSidebar != sidebar, !sidebar.isEmpty { c.sidebar = sidebar }
        c.dotfiles = Dotfiles.suggestions(tracked: Set(Dotfiles.trackedPaths(profiles: layers)))
        return c
    }

    /// Saves the chosen parts into `profile` in one write. Dotfiles are copied (the files in the home folder stay as they are).
    func capture(_ c: CaptureCandidates, parts: Set<CapturePart>, loginItems: [String], into name: String) {
        if profiles[name] == nil { createProfile(name); reloadProfiles() }
        guard var p = profiles[name] else { return }
        if parts.contains(.software) { for item in c.software where !item.ref.contains(in: p.packages) { item.ref.add(to: &p.packages, comment: item.comment) } }
        if parts.contains(.settings) { for def in c.settings { if let v = live[def.id] { p.preferences[def.id] = v } } }
        if parts.contains(.dock), !c.dock.isEmpty { p.dock = c.dock }
        if parts.contains(.sidebar), let s = c.sidebar { p.finderSidebar = s }
        if parts.contains(.loginItems) {
            for app in loginItems where !p.startup.apps.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) { p.startup.apps.append(app) }
        }
        var copied: [String] = []
        if parts.contains(.dotfiles) {
            for rel in c.dotfiles {
                let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(rel)
                if let done = try? Dotfiles.adopt(url, into: name, copy: true) { copied += done }
            }
            for rel in copied where !p.copyFiles.contains(rel) { p.copyFiles.append(rel) }
        }
        profiles[name] = p
        persist(name)
        refreshLive()
    }
}

enum CapturePart: String, CaseIterable, Identifiable {
    case software, settings, dock, sidebar, loginItems, dotfiles
    var id: String { rawValue }
}

/// "Back Up This Mac": shows what this Mac has that is not saved yet, saves the chosen parts, then the backup file.
struct CaptureView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var store: BrewStore
    @State private var candidates: CaptureCandidates?
    @State private var parts = Set(CapturePart.allCases)
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Text("Ignition looked at this Mac and found the things below that are not saved yet. Choose what to keep, then save them to a backup file.")
                        .foregroundStyle(.secondary)
                }
                if let c = candidates {
                    if c.isEmpty {
                        Section { Label("Everything on this Mac is already saved.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    } else {
                        Section("Found on this Mac") {
                            row(.software, "Apps and tools", "square.grid.2x2", count: c.software.count, detail: softwareDetail(c))
                            row(.settings, "Settings", "slider.horizontal.3", count: c.settings.count,
                                detail: "Changed from the macOS defaults, for example in the Dock, Finder or keyboard.")
                            row(.dock, "Dock layout", "dock.rectangle", count: c.dock.isEmpty ? 0 : c.dock.count,
                                detail: "The apps, folders and spacers in your Dock, in their order.")
                            row(.sidebar, "Finder favorites", "sidebar.left", count: c.sidebar?.count ?? 0,
                                detail: "The folders in the Finder sidebar.")
                            row(.loginItems, "Login items", "power", count: nil,
                                detail: "Apps that open when you log in. macOS may ask whether Ignition can read them.")
                            row(.dotfiles, "Configuration files", "doc.text", count: c.dotfiles.count,
                                detail: c.dotfiles.prefix(4).map { "~/" + $0 }.joined(separator: ", ") + (c.dotfiles.count > 4 ? "…" : ""))
                        }
                    }
                } else {
                    Section { HStack { ProgressView().controlSize(.small); Text("Looking at this Mac…").foregroundStyle(.secondary) } }
                }
                Section {
                    Label {
                        Text("Your documents, photos, projects and other personal files are not part of the backup. Copy them separately, for example with Time Machine or iCloud Drive.")
                    } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .font(.callout)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { leave() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    save()
                } label: {
                    if saving { ProgressView().controlSize(.small) } else { Text(state.usesGitHub ? "Save" : "Save and Back Up…") }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(candidates == nil || saving || (candidates?.isEmpty == true && state.usesGitHub))
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            .background(.bar)
        }
        .navigationTitle("Back Up This Mac")
        .task {
            // Fresh lists, and the Homebrew catalog to recognise apps Homebrew can reinstall.
            async let catalog: Void = store.loadCatalog()
            await store.refreshEverything()
            await catalog
            store.updateOtherMatches()
            candidates = state.captureCandidates(store: store)
        }
    }

    private func softwareDetail(_ c: CaptureCandidates) -> String {
        let manual = c.software.filter { if case .manual = $0.ref { return true } else { return false } }.count
        var text = "Homebrew and App Store apps, command line tools and VS Code extensions."
        if c.viaHomebrew > 0 { text += " \(c.viaHomebrew) app\(c.viaHomebrew == 1 ? " was" : "s were") installed by hand but can be installed with Homebrew." }
        if manual > 0 { text += " \(manual) can only be installed by hand; Apply lists them as a reminder." }
        return text
    }

    private func row(_ part: CapturePart, _ title: String, _ symbol: String, count: Int?, detail: String) -> some View {
        let empty = count == 0
        return Toggle(isOn: Binding(get: { parts.contains(part) && !empty }, set: { on in
            if on { parts.insert(part) } else { parts.remove(part) }
        })) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                        if let count { Text(empty ? "nothing new" : "\(count)").font(.caption).foregroundStyle(.secondary) }
                    }
                    if !empty, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(empty)
    }

    private func save() {
        guard let c = candidates else { return }
        saving = true
        let target = !state.hasConfig || state.simpleMode ? state.mainProfile : (state.layers.last ?? state.mainProfile)
        let wantsLogin = parts.contains(.loginItems)
        Task {
            let login = wantsLogin ? await Task.detached { Setup.systemLoginItems() }.value : []
            state.capture(c, parts: parts, loginItems: login, into: target)
            saving = false
            leave()
            if !state.usesGitHub {
                try? await Task.sleep(nanoseconds: 300_000_000)
                state.saveBackupToZip(ask: true)
            }
        }
    }

    /// Back to where the user came from (the Overview on the first launch).
    private func leave() {
        if state.canGoBack { state.goBack() } else { state.navigate(to: .overview) }
    }
}
