import AppKit
import Carbon.HIToolbox
import Observation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = AppModel()
    private(set) lazy var windows = WindowManager(model: model)
    private var widget: WidgetController?
    private var island: IslandController?
    private var statusItem: NSStatusItem?
    private let hotKeys = HotKeys()
    private var openToken: UInt32 = 0
    private var wardrobeToken: UInt32 = 0
    private var fullScreenToken: UInt32 = 0
    /// One key per web page that has a shortcut.
    private var webKeys: [UUID: (token: UInt32, code: Int, modifiers: Int)] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.showMedia = { [windows] items, index in windows.showMedia(items, at: index) }
        let widget = WidgetController(model: model, windows: windows, hotKeys: hotKeys)
        self.widget = widget
        island = IslandController(model: model) { [weak widget] in widget?.openInput() }
        // The menu bar icon is the way back if the character is hidden.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let face = NSImage(named: "MenuBarIcon")
        face?.size = NSSize(width: 18, height: 18)
        face?.isTemplate = false
        item.button?.image = face ?? NSImage(systemSymbolName: "face.smiling", accessibilityDescription: "Noomi")
        item.button?.image?.accessibilityDescription = "Noomi"
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item

        let prefs = model.settings.prefs
        openToken = hotKeys.add(keyCode: prefs.hotKeyCode, modifiers: prefs.hotKeyModifiers) { [weak widget] in
            widget?.toggleInput(rich: true)
        }
        wardrobeToken = hotKeys.add(keyCode: prefs.wardrobeKeyCode, modifiers: prefs.wardrobeKeyModifiers) { [weak widget] in
            widget?.toggleWardrobe()
        }
        fullScreenToken = hotKeys.add(keyCode: prefs.fullScreenKeyCode, modifiers: prefs.fullScreenKeyModifiers) { [model] in
            model.toggleFullScreenVisible()
        }
        observeHotKey()
        observeFullScreenKey()
        observeWardrobeKey()
        observeWebKeys()
    }

    private func observeFullScreenKey() {
        withObservationTracking {
            let prefs = model.settings.prefs
            hotKeys.rebind(fullScreenToken, keyCode: prefs.fullScreenKeyCode, modifiers: prefs.fullScreenKeyModifiers)
            let ok = hotKeys.setEnabled(prefs.fullScreenHotKey, [fullScreenToken])
            DispatchQueue.main.async { [model] in
                if model.fullScreenKeyConflict == ok { model.fullScreenKeyConflict = !ok }
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeFullScreenKey() }
        }
    }

    private func observeWardrobeKey() {
        withObservationTracking {
            let prefs = model.settings.prefs
            hotKeys.rebind(wardrobeToken, keyCode: prefs.wardrobeKeyCode, modifiers: prefs.wardrobeKeyModifiers)
            let ok = hotKeys.setEnabled(prefs.wardrobeHotKey, [wardrobeToken])
            DispatchQueue.main.async { [model] in
                if model.wardrobeKeyConflict == ok { model.wardrobeKeyConflict = !ok }
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeWardrobeKey() }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let fresh = widget?.menu() else { return }
        menu.removeAllItems()
        for item in fresh.items {
            fresh.removeItem(item)
            menu.addItem(item)
        }
    }

    private func observeHotKey() {
        withObservationTracking {
            let prefs = model.settings.prefs
            hotKeys.rebind(openToken, keyCode: prefs.hotKeyCode, modifiers: prefs.hotKeyModifiers)
            let ok = hotKeys.setEnabled(prefs.globalHotKey, [openToken])
            // Observation callbacks must not write what they read in the same pass.
            DispatchQueue.main.async { [model] in
                if model.hotKeyConflict == ok { model.hotKeyConflict = !ok }
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeHotKey() }
        }
    }

    /// Keeps the registered keys in step with the pages in the settings.
    private func observeWebKeys() {
        withObservationTracking {
            let entries = model.settings.webPanels
            let wanted = Dictionary(uniqueKeysWithValues: entries.filter(\.hasHotKey).map { ($0.id, $0) })
            for (id, key) in webKeys where wanted[id] == nil {
                hotKeys.remove(key.token)
                webKeys[id] = nil
            }
            var refused: Set<UUID> = []
            for (id, entry) in wanted {
                if let key = webKeys[id] {
                    if key.code != entry.hotKeyCode || key.modifiers != entry.hotKeyModifiers {
                        hotKeys.rebind(key.token, keyCode: entry.hotKeyCode, modifiers: entry.hotKeyModifiers)
                        webKeys[id] = (key.token, entry.hotKeyCode, entry.hotKeyModifiers)
                    }
                } else {
                    let token = hotKeys.add(keyCode: entry.hotKeyCode, modifiers: entry.hotKeyModifiers) { [weak self] in
                        self?.widget?.toggleWebPanel(id)
                    }
                    webKeys[id] = (token, entry.hotKeyCode, entry.hotKeyModifiers)
                }
                if let token = webKeys[id]?.token, !hotKeys.setEnabled(true, [token]) { refused.insert(id) }
            }
            DispatchQueue.main.async { [model] in
                if model.webHotKeyConflicts != refused { model.webHotKeyConflicts = refused }
            }
        } onChange: {
            Task { @MainActor [weak self] in self?.observeWebKeys() }
        }
    }
}
