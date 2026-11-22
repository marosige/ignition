import SwiftUI
import AppKit

/// The one Add button of the app: plus icon and "Add", the same control and size on every page. With several things to
/// add it opens a menu. (A SwiftUI Menu in a toolbar is drawn a little smaller than a button, so the menu is a native
/// one opened from the same button instead.)
struct AddButton: View {
    struct Choice {
        let title: String
        let symbol: String
        let action: () -> Void
    }

    let help: String
    private let action: () -> Void

    init(help: String, action: @escaping () -> Void) {
        self.help = help
        self.action = action
    }

    init(help: String, choices: [Choice]) {
        self.help = help
        self.action = { Self.popUp(choices) }
    }

    var body: some View {
        Button(action: action) { Label("Add", systemImage: "plus") }
            .labelStyle(.titleAndIcon)
            .help(help)
    }

    /// Opens the menu just under the toolbar, where the button was clicked. (Also used by "Copy from…".)
    static func popUp(_ choices: [Choice]) {
        let menu = NSMenu()
        for choice in choices { menu.addItem(ChoiceItem(choice)) }
        let mouse = NSEvent.mouseLocation
        guard let window = NSApp.keyWindow else { menu.popUp(positioning: nil, at: mouse, in: nil); return }
        let top = window.convertPoint(toScreen: NSPoint(x: 0, y: window.contentLayoutRect.maxY)).y
        // Opened from the keyboard the pointer can be anywhere: then the menu goes to the right edge, near the button.
        let x = window.frame.contains(mouse) && mouse.y > top ? mouse.x - 24 : window.frame.maxX - 260
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: top - 4), in: nil)
    }

    private final class ChoiceItem: NSMenuItem {
        private let run: () -> Void

        init(_ choice: Choice) {
            run = choice.action
            super.init(title: choice.title, action: #selector(fire), keyEquivalent: "")
            target = self
            image = NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil)
        }

        @available(*, unavailable)
        required init(coder: NSCoder) { fatalError("not used") }

        @objc private func fire() { run() }
    }
}
