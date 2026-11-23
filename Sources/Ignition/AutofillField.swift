import SwiftUI
import AppKit

/// A text or secure field that tells macOS what it is (username or password), so Passwords and other password
/// managers offer the saved login on the username field too and fill both fields together. SwiftUI's own
/// `textContentType` only reached the password field.
struct AutofillField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var secure = false
    var focusOnAppear = false
    /// What Return does. Nil: the window's default button gets it, as with a SwiftUI field.
    var onSubmit: (() -> Void)?

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = secure ? NSSecureTextField() : NSTextField()
        field.contentType = secure ? .password : .username
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .left
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if focusOnAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { field.window?.makeFirstResponder(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AutofillField
        init(_ parent: AutofillField) { self.parent = parent }

        // Also fires when a password manager fills the field.
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if let field = notification.object as? NSTextField, parent.text != field.stringValue { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)), let submit = parent.onSubmit { submit(); return true }
            return false
        }
    }
}
