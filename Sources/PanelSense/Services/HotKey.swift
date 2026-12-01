import Carbon.HIToolbox
import AppKit

/// Global hotkeys via Carbon. They need no permissions.
@MainActor
final class HotKey {
    static let shared = HotKey(id: 1)          // open / close the panel
    static let settings = HotKey(id: 2)        // ⌘, while the panel is open
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var installed = false

    let id: UInt32
    private var ref: EventHotKeyRef?
    var onPress: (() -> Void)? { didSet { HotKey.handlers[id] = onPress } }

    private init(id: UInt32) { self.id = id }

    func register(code: Int, modifiers: Int) {
        unregister()
        if !HotKey.installed {
            HotKey.installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.handlers[hk.id]?() } }
                return noErr
            }, 1, &spec, nil, nil)
        }
        let hid = EventHotKeyID(signature: OSType(0x50534E53), id: id)
        RegisterEventHotKey(UInt32(code), UInt32(modifiers), hid, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
    }
}
