import AppKit
import Carbon.HIToolbox

/// System-wide keys registered through Carbon, so no accessibility permission is needed.
/// Each key can be switched on and off independently.
final class HotKeys {
    private struct Entry {
        var keyCode: Int
        var modifiers: Int
        let action: () -> Void
        var ref: EventHotKeyRef?
    }

    private var entries: [UInt32: Entry] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { keys.entries[id.id]?.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Returns a token for `setEnabled`.
    @discardableResult
    func add(keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> UInt32 {
        let id = nextID
        nextID += 1
        entries[id] = Entry(keyCode: keyCode, modifiers: modifiers, action: action)
        return id
    }

    /// Registers or releases the keys. Returns false if the system refused one of them,
    /// for instance because another app already owns that combination.
    @discardableResult
    func setEnabled(_ enabled: Bool, _ tokens: [UInt32]) -> Bool {
        var ok = true
        for token in tokens {
            guard var entry = entries[token] else { continue }
            if enabled, entry.ref == nil {
                let id = EventHotKeyID(signature: OSType(0x4E4F4F4D), id: token)
                let status = RegisterEventHotKey(UInt32(entry.keyCode), UInt32(entry.modifiers), id,
                                                 GetApplicationEventTarget(), 0, &entry.ref)
                if status != noErr { ok = false }
            } else if !enabled, let ref = entry.ref {
                UnregisterEventHotKey(ref)
                entry.ref = nil
            }
            entries[token] = entry
        }
        return ok
    }

    /// Gives a key back to the system for good.
    func remove(_ token: UInt32) {
        setEnabled(false, [token])
        entries[token] = nil
    }

    /// Moves a key to another combination, keeping it registered if it was.
    @discardableResult
    func rebind(_ token: UInt32, keyCode: Int, modifiers: Int) -> Bool {
        guard var entry = entries[token] else { return false }
        if entry.keyCode == keyCode, entry.modifiers == modifiers, entry.ref != nil { return true }
        let wasOn = entry.ref != nil
        if let ref = entry.ref { UnregisterEventHotKey(ref) }
        entry.ref = nil
        entry.keyCode = keyCode
        entry.modifiers = modifiers
        entries[token] = entry
        return wasOn ? setEnabled(true, [token]) : true
    }
}
