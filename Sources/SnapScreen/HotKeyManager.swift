import Carbon.HIToolbox
import Foundation

@MainActor
final class HotKeyManager {
    enum RegistrationError: Error, LocalizedError {
        case eventHandlerInstallFailed(OSStatus)
        case hotKeyRegisterFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .eventHandlerInstallFailed(let status):
                return "Could not install hotkey handler (OSStatus \(status))."
            case .hotKeyRegisterFailed(let status):
                return "Could not register global shortcut ⌘⇧X (OSStatus \(status)). Another app may already be using it."
            }
        }
    }

    private static let signature: OSType = 0x534E4150 // 'SNAP'
    private static let hotKeyIDValue: UInt32 = 1

    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    private var onHotKeyPressed: (@MainActor () -> Void)?

    var isRegistered: Bool {
        hotKeyRef != nil
    }

    /// Registers global `Cmd + Shift + X` using Carbon `RegisterEventHotKey`,
    /// which works system-wide across all apps without requiring Accessibility permission.
    func registerCmdShiftX(handler: @escaping @MainActor () -> Void) throws {
        unregister()
        onHotKeyPressed = handler

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventCallback,
            1,
            &eventType,
            selfPointer,
            &eventHandlerRef
        )
        guard installStatus == noErr else {
            unregister()
            throw RegistrationError.eventHandlerInstallFailed(installStatus)
        }

        let hotKeyID = EventHotKeyID(
            signature: Self.signature,
            id: Self.hotKeyIDValue
        )
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_X),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            unregister()
            throw RegistrationError.hotKeyRegisterFailed(registerStatus)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        onHotKeyPressed = nil
    }

    fileprivate func handleCarbonHotKey(signature: OSType, id: UInt32) -> OSStatus {
        guard signature == Self.signature, id == Self.hotKeyIDValue else {
            return OSStatus(eventNotHandledErr)
        }

        onHotKeyPressed?()
        return noErr
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}

private func hotKeyEventCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return OSStatus(eventNotHandledErr) }

    let signature = hotKeyID.signature
    let id = hotKeyID.id
    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    return MainActor.assumeIsolated {
        manager.handleCarbonHotKey(signature: signature, id: id)
    }
}
