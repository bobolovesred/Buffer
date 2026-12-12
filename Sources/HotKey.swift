import Carbon.HIToolbox

// Carbon требует C-функцию, поэтому действие держим в глобальной переменной.
private var hotKeyAction: (() -> Void)?

private func hotKeyEventHandler(
    _ call: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    hotKeyAction?()
    return noErr
}

/// Глобальный хоткей через Carbon — работает без разрешения Accessibility
/// и позволяет регистрировать сочетание заново без перезапуска приложения.
final class HotKey {
    private let action: () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var handlerInstalled = false

    init(action: @escaping () -> Void) {
        self.action = action
    }

    deinit {
        unregister()
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        hotKeyAction = action

        if !handlerInstalled {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            InstallEventHandler(
                GetApplicationEventTarget(),
                hotKeyEventHandler,
                1,
                &eventType,
                nil,
                &handlerRef
            )
            handlerInstalled = true
        }

        unregister()

        let hotKeyID = EventHotKeyID(signature: OSType(0x4255_4646), id: 1) // 'BUFF'
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        if status != noErr {
            hotKeyRef = nil
            NSLog("Buffer: сочетание занято, код ошибки \(status)")
            return false
        }
        return true
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }
}
