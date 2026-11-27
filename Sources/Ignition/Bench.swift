import SwiftUI
import AppKit
import IgnitionCore

/// Measures how Apps & Tools responds (scripts/bench/run.sh). Does nothing unless `IGNITION_BENCH` names the file to
/// write the results to; it runs on a made-up Mac (screenshot mode, see Demo.swift), never on this Mac's setup.
///
/// Each step does what a person would (open the page, switch tabs, take an app out of a profile…) or what arrives in
/// the background while they work, then waits until the main thread is quiet. The result is how long the main thread
/// was busy: while it is, the window does not respond.
@MainActor
enum Bench {
    nonisolated static let output: String? = ProcessInfo.processInfo.environment["IGNITION_BENCH"].flatMap { $0.isEmpty ? nil : $0 }
    nonisolated static let isOn = output != nil

    /// View bodies counted per name while a step runs (only in a benchmark run).
    private static var bodies: [String: Int] = [:]
    nonisolated static func count(_ name: String) {
        guard isOn else { return }
        MainActor.assumeIsolated { bodies[name, default: 0] += 1 }
    }

    // MARK: Main thread watch

    private struct Pass { let start: Double; let duration: Double }
    private static var passes: [Pass] = []
    private static var passStart = CFAbsoluteTimeGetCurrent()
    private static var observer: CFRunLoopObserver?

    private static func watchMainThread() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { _, activity in
            let now = CFAbsoluteTimeGetCurrent()
            MainActor.assumeIsolated {
                if activity == .afterWaiting { passStart = now }
                else { passes.append(Pass(start: passStart, duration: now - passStart)); passStart = now }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Waits until the main thread had nothing longer than a few milliseconds to do for `quiet` seconds.
    private static func settle(quiet: Double = 0.6, timeout: Double = 20) async {
        let begin = CFAbsoluteTimeGetCurrent()
        while CFAbsoluteTimeGetCurrent() - begin < timeout {
            try? await Task.sleep(nanoseconds: 50_000_000)
            let now = CFAbsoluteTimeGetCurrent()
            let lastBusy = passes.last { $0.duration > 0.004 }.map { $0.start + $0.duration } ?? 0
            if now - lastBusy > quiet, now - begin > quiet { return }
        }
    }

    // MARK: Steps

    private static var results: [String] = []

    private static func step(_ name: String, settleQuiet: Double = 0.6, _ action: () -> Void) async {
        await settle()
        bodies = [:]
        let t0 = CFAbsoluteTimeGetCurrent()
        let from = passes.count
        action()
        await settle(quiet: settleQuiet)
        let mine = passes[from...].filter { $0.duration > 0.002 }
        let busy = mine.reduce(0) { $0 + $1.duration }
        let worst = mine.map(\.duration).max() ?? 0
        let firstFrame = mine.first.map { $0.start + $0.duration - t0 } ?? 0
        let settled = mine.last.map { $0.start + $0.duration - t0 } ?? 0
        let counts = bodies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let line = String(format: "%-34@ busy %6.0f ms  worst %5.0f ms  first %5.0f ms  settled %6.0f ms  passes>16ms %2d  %@",
                          name as NSString, busy * 1000, worst * 1000, firstFrame * 1000, settled * 1000,
                          mine.filter { $0.duration > 0.016 }.count, counts as NSString)
        results.append(line)
        FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
    }

    static func start(state: AppState, store: BrewStore, memory: InstalledMemory) {
        guard isOn else { return }
        watchMainThread()
        Task { @MainActor in
            // Let the app load what it loads on launch (the made-up Mac's software, the catalog, git).
            await settle(quiet: 2, timeout: 60)
            let work = state.profiles["work"]?.packages
            let cask = work?.casks.first { name in !(state.profiles["base"]?.packages.casks.contains { $0.name == name.name } ?? false) }
            let ref = PackageRef.cask(cask?.name ?? "")

            // IGNITION_BENCH_HAMMER=n: open the page, then only an unrelated change of the app's state, n times (to sample).
            if let hammer = Int(ProcessInfo.processInfo.environment["IGNITION_BENCH_HAMMER"] ?? "") {
                await step("open Apps & Tools (This Mac)") { state.navigate(to: .brewInstalled) }
                let edits = ProcessInfo.processInfo.environment["IGNITION_BENCH_HAMMER_KIND"] == "edit"
                if edits {
                    memory.scope = "~saved"; memory.profile = "work"
                    await settle()
                }
                let work = state.profiles["work"]?.packages.casks.first { c in !(state.profiles["base"]?.packages.casks.contains { $0.name == c.name } ?? false) }
                let ref = PackageRef.cask(work?.name ?? "")
                for i in 1...hammer {
                    if ProcessInfo.processInfo.environment["IGNITION_BENCH_HAMMER_KIND"] == "tabs" {
                        await step("tab \(i)", settleQuiet: 0.3) {
                            memory.scope = "~saved"; memory.profile = i % 2 == 1 ? "work" : "base"
                        }
                    } else if edits {
                        await step("edit \(i)", settleQuiet: 0.3) {
                            if i % 2 == 1 { store.remove(ref, from: "work", state: state) } else { store.add(ref, to: "work", state: state) }
                        }
                    } else {
                        await step("background change \(i)", settleQuiet: 0.15) { state.changeCount += 1 }
                    }
                }
                let text = results.joined(separator: "\n") + "\n"
                if let output { try? text.write(toFile: output, atomically: true, encoding: .utf8) }
                NSApp.terminate(nil)
                return
            }
            // IGNITION_BENCH_SHOT=1: show the pages one by one for screenshots (run.sh captures the window when told).
            if !(ProcessInfo.processInfo.environment["IGNITION_BENCH_SHOT"] ?? "").isEmpty {
                @MainActor func shot(_ name: String) async {
                    await settle(quiet: 1.5)
                    guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
                    FileHandle.standardError.write("SHOT \(window.windowNumber) \(name)\n".data(using: .utf8)!)
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                }
                for window in NSApp.windows where window.canBecomeMain {
                    window.alphaValue = 1
                    window.level = .normal
                    window.order(.below, relativeTo: 0)
                }
                let page = ProcessInfo.processInfo.environment["IGNITION_BENCH_SHOT"] ?? ""
                let pages: [String: Destination] = ["dotfiles": .dotfiles, "general": .pref(.general), "wallpaper": .wallpaper, "wallpaper-profile": .wallpaper]
                if let destination = pages[page] {
                    if page.hasSuffix("-profile") { state.workspaceThisMac = false }
                    state.navigate(to: destination)
                    await shot(page)
                    NSApp.terminate(nil)
                    return
                }
                state.navigate(to: .brewInstalled)
                await shot("this-mac")
                memory.scope = "~saved"; memory.profile = "work"
                await shot("work")
                memory.profile = nil
                await shot("any-profile")
                NSApp.terminate(nil)
                return
            }
            let rounds = Int(ProcessInfo.processInfo.environment["IGNITION_BENCH_ROUNDS"] ?? "") ?? 1
            for round in 1...max(1, rounds) {
            if round > 1 { await step("round \(round): Overview") { state.navigate(to: .overview) } }
            await step("open Apps & Tools (This Mac)") { state.navigate(to: .brewInstalled) }
            await step("search \"a\"") { memory.query = "a" }
            await step("search cleared") { memory.query = "" }
            await step("tab: In a profile (any)") { memory.profile = nil; memory.scope = "~saved" }
            await step("profile: Work") { memory.profile = "work" }
            await step("profile: Base") { memory.profile = "base" }
            await step("profile: Work again") { memory.profile = "work" }
            await step("remove app from Work") { store.remove(ref, from: "work", state: state) }
            await step("add it back to Work") { store.add(ref, to: "work", state: state) }
            await step("ignore it in Work") { store.setIgnored(ref, true, in: "work", state: state) }
            await step("include it in Work again") { store.add(ref, to: "work", state: state) }
            await step("background: app state changes") { state.changeCount += 1 }
            await step("background: install progress") { store.working.insert("cask:bench"); store.logs["cask:bench"] = ["…"] }
            await step("background: install done") { store.working.remove("cask:bench") }
            await step("tab: This Mac") { memory.scope = nil; memory.profile = nil }
            await step("tab: No profile") { memory.needsProfileOnly = true }
            await step("tab: This Mac again") { memory.needsProfileOnly = false }
            await step("Mac read again (refresh)") { Task { await store.refreshEverything() } }
            }

            let text = results.joined(separator: "\n") + "\n"
            if let output { try? text.write(toFile: output, atomically: true, encoding: .utf8) }
            NSApp.terminate(nil)
        }
    }

    /// The window stays out of the way (practically invisible, clicks go through, no Dock icon, never in front of
    /// the app you use) but is on screen, so it draws as it would for a person.
    static func hideWindow() {
        guard isOn else { return }
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            for window in NSApp.windows where window.canBecomeMain {
                window.alphaValue = 0.01
                window.ignoresMouseEvents = true
                window.level = .floating
                window.setFrame(NSRect(x: 40, y: 40, width: 1200, height: 800), display: true)
                window.orderFrontRegardless()
            }
        }
    }
}
