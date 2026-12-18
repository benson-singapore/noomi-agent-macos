import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A button that shows a shortcut; click it, then press the new combination.
struct ShortcutRecorder: View {
    @Binding var code: Int
    @Binding var modifiers: Int
    @Binding var label: String
    var placeholder = "点击设置"
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        HStack(spacing: 8) {
            Button(recording ? "请按下新的快捷键…" : (label.isEmpty ? placeholder : label)) { recording ? stop() : start() }
                .frame(minWidth: 120)
                .buttonStyle(.bordered)
                .tint(recording ? .accentColor : nil)
            if let hint {
                Text(hint).font(.footnote).foregroundStyle(.orange)
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        hint = "按 Esc 取消"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        hint = nil
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { return stop() }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mask = 0
        var shown = ""
        if flags.contains(.control) { mask |= controlKey; shown += "⌃" }
        if flags.contains(.option) { mask |= optionKey; shown += "⌥" }
        if flags.contains(.shift) { mask |= shiftKey; shown += "⇧" }
        if flags.contains(.command) { mask |= cmdKey; shown += "⌘" }
        let key = Self.name(for: event)
        // Without ⌃ ⌥ or ⌘ it would swallow ordinary typing everywhere.
        guard mask & (controlKey | optionKey | cmdKey) != 0 else {
            hint = "需要带上 ⌃、⌥ 或 ⌘"
            return
        }
        code = Int(event.keyCode)
        modifiers = mask
        label = shown + key
        stop()
    }

    private static func name(for event: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = special[Int(event.keyCode)] { return name }
        return (event.charactersIgnoringModifiers ?? "?").uppercased()
    }
}
