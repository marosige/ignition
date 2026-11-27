import SwiftUI
import AppKit
import UniformTypeIdentifiers
import IgnitionCore

/// The wallpaper: what this Mac shows, and the picture each profile keeps. Apply puts the profile's picture on every
/// display, and keeps it there when a display is connected later.
struct WallpaperView: View {
    @EnvironmentObject var state: AppState
    /// Showing this Mac instead of a profile (as on the Dock, Finder and login pages).
    private var thisMac: Bool { pageThisMac ?? state.workspaceThisMac ?? false }
    @State private var pageThisMac: Bool?
    /// The picture of each display (nil: not read yet).
    @State private var live: [String]?
    /// Bumped when a profile's picture changed (files, not profile data, so nothing else tells the page).
    @State private var revision = 0

    private var profile: String { state.device.editingProfile }
    private func saved(_ name: String) -> URL? { let _ = revision; return Wallpaper.file(of: name) }

    /// This Mac's pictures, once each, with how many displays show it.
    private var pictures: [(url: URL, displays: Int)] {
        var order: [String] = []
        var count: [String: Int] = [:]
        for path in live ?? [] {
            if count[path] == nil { order.append(path) }
            count[path, default: 0] += 1
        }
        return order.map { (URL(fileURLWithPath: $0), count[$0] ?? 1) }
    }

    /// The picture most displays show.
    private var main: URL? { pictures.max { $0.displays < $1.displays }?.url }

    /// The file This Mac would save for it (the picture, or macOS's copy when the picture was deleted).
    private var savable: URL? { main.flatMap { Wallpaper.savableFile(for: $0.path) } }

    var body: some View {
        List {
            PageIntro(thisMac
                ? "The picture on this Mac's displays. Save it, and Apply puts it on every display of a Mac with that profile."
                : "Apply puts this picture on every display, and on displays you connect later.")
            if thisMac { liveRows } else { savedRows }
        }
        .cardList()
        .thisMacBar(selection: Binding(
            get: { thisMac ? nil : profile },
            set: { name in
                pageThisMac = nil
                state.workspaceThisMac = name == nil
                if let name { state.device.editingProfile = name; state.saveDevice() }
            }), count: { name in name.map { saved($0) == nil ? 0 : 1 } ?? (savable == nil ? 0 : 1) })
        .navigationTitle("Wallpaper")
        .onAppear { if state.workspaceThisMac == nil { pageThisMac = saved(profile) == nil } }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await load() }
        }
        .toolbar { PageToolbar {
            if thisMac {
                ToolbarItem(placement: .primaryAction) {
                    SaveThisMacButton(what: "wallpaper", empty: savable == nil,
                                      same: { name in
                                          guard let pic = savable, let have = saved(name) else { return false }
                                          return Wallpaper.same(pic, have)
                                      },
                                      replaces: { name in saved(name) != nil }) { name in
                        guard let pic = savable, let main else { return }
                        change { try Wallpaper.save(pic, to: name, name: main.lastPathComponent) }
                        state.device.editingProfile = name
                        state.saveDevice()
                        pageThisMac = false
                    }
                }
            } else {
                ToolbarItem(placement: .primaryAction) {
                    Button { choose() } label: { Label("Choose Picture…", systemImage: "photo.badge.plus") }
                        .labelStyle(.titleAndIcon)
                        .help("Pick the picture \(state.title(of: profile)) puts on every display")
                }
            }
        } }
    }

    // MARK: This Mac

    @ViewBuilder
    private var liveRows: some View {
        Section {
            if live == nil {
                ProgressView().frame(maxWidth: .infinity).cardRow()
            } else if pictures.isEmpty {
                EmptyRow(symbol: "photo", title: "No wallpaper found", hint: "macOS did not say which picture the displays show.")
            }
            ForEach(pictures, id: \.url) { picture in
                let file = Wallpaper.savableFile(for: picture.url.path)
                let gone = file != nil && file != picture.url
                pictureCard(picture.url, caption: picture.displays == 1 ? "On 1 display" : "On \(picture.displays) displays",
                            note: !Wallpaper.isImage(picture.url) ? "A built-in macOS wallpaper that is not a picture file: it cannot be saved."
                                : file == nil ? "The file was deleted, and macOS has no copy of it: it cannot be saved."
                                : gone ? "The file was deleted since; macOS still keeps a copy of it, and that is what gets saved." : nil,
                            preview: file)
                    .cardRow()
            }
        } header: {
            Text("This Mac").listTitle()
        }
    }

    // MARK: A profile

    @ViewBuilder
    private var savedRows: some View {
        Section {
            if let pic = saved(profile) {
                pictureCard(pic, caption: "Every display, also displays connected later", note: nil)
                    .contextMenu { removeButton }
                    .cardRow()
                HStack {
                    Button { choose() } label: { Label("Choose Another Picture…", systemImage: "photo.badge.plus") }
                    Spacer()
                    removeButton
                }
                .buttonStyle(.borderless)
                .cardRow()
            } else {
                EmptyRow(symbol: "photo", title: "No wallpaper saved",
                         hint: "Save this Mac's wallpaper from This Mac, or choose a picture.")
            }
        } header: {
            Text("Saved wallpaper").listTitle()
        }
    }

    private var removeButton: some View {
        Button(role: .destructive) { change { try Wallpaper.remove(from: profile) } } label: {
            Label("Remove from \(state.title(of: profile))", systemImage: "minus.circle")
        }
    }

    // MARK: Parts

    private func pictureCard(_ url: URL, caption: String, note: String?, preview: URL? = nil) -> some View {
        HStack(alignment: .top, spacing: 16) {
            WallpaperThumb(url: preview ?? url)
            VStack(alignment: .leading, spacing: 4) {
                Text(url.lastPathComponent).font(.headline)
                Text(caption).font(.caption).foregroundStyle(.secondary)
                if let note { Text(note).font(.caption).foregroundStyle(.orange) }
                Text(url.deletingLastPathComponent().path.replacingOccurrences(of: AppPaths.home, with: "~"))
                    .font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        live = await Task.detached { Wallpaper.current() }.value
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.message = "Choose the picture \(state.title(of: profile)) puts on every display"
        if panel.runModal() == .OK, let url = panel.url { change { try Wallpaper.save(url, to: profile) } }
    }

    /// Changes a profile's picture, then lets Save & Sync and Apply see it.
    private func change(_ body: () throws -> Void) {
        do { try body() } catch { state.errorMessage = error.localizedDescription }
        revision += 1
        state.refreshChanges()
        Task { if state.hasConfig { _ = await state.computeApplyPlan() } }
    }
}

/// A wallpaper as a small picture, read in the background (wallpapers are big files).
private struct WallpaperThumb: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").font(.title).foregroundStyle(.secondary)
            }
        }
        .frame(width: 240, height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, lineWidth: 0.5))
        .task(id: url) {
            let path = url.path
            image = await Task.detached { () -> NSImage? in
                guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceThumbnailMaxPixelSize: 720,
                      ] as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
        }
    }
}
