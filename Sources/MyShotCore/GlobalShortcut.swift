import Carbon

@MainActor
final class GlobalShortcut {
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var action: (() -> Void)?
    private var hotKeyID: EventHotKeyID?

    func register(keyCode: UInt32 = UInt32(kVK_ANSI_A), modifiers: UInt32 = UInt32(cmdKey | shiftKey),
                  id: UInt32 = 1, action: @escaping () -> Void) -> Bool {
        unregister()
        let registeredID = EventHotKeyID(signature: 0x4D595348, id: id)
        hotKeyID = registeredID
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(target, { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            var eventID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &eventID)
            return MainActor.assumeIsolated {
                guard status == noErr, eventID.signature == shortcut.hotKeyID?.signature,
                      eventID.id == shortcut.hotKeyID?.id else { return OSStatus(eventNotHandledErr) }
                shortcut.action?()
                return OSStatus(noErr)
            }
        }, 1, &event, context, &handler)
        guard installStatus == noErr else { return false }

        let status = RegisterEventHotKey(keyCode, modifiers, registeredID, target, 0, &hotKey)
        guard status == noErr else {
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return false
        }
        self.action = action
        return true
    }

    isolated deinit {
        unregister()
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        action = nil
        hotKeyID = nil
    }
}
