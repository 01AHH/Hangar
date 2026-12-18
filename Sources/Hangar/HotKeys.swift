import Carbon
import Foundation

/// ⌃⌥⌘ then a number opens that agent; add ⇧ for People. (⌃⌥ and ⌃⌥⇧ are
/// Wings' own, so Hangar adds ⌘ to stay out of its way.) Carbon hot keys need
/// no permission. Handler gets 1–9 for Agents, 101–109 for People.
final class HotKeys {
    static var handler: ((Int) -> Void)?
    private var refs: [EventHotKeyRef] = []
    private var installed = false
    /// How many of the nine combinations another app already holds.
    private(set) var taken = 0

    func setEnabled(_ on: Bool) {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        taken = 0
        guard on else { return }
        installHandler()
        let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                     kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (base, mods) in [(0, controlKey | optionKey | cmdKey), (100, controlKey | optionKey | cmdKey | shiftKey)] {
            for (i, code) in codes.enumerated() {
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: OSType(0x48414E47), id: UInt32(base + i + 1))   // 'HANG'
                let status = RegisterEventHotKey(UInt32(code), UInt32(mods), id, GetApplicationEventTarget(), 0, &ref)
                if status == noErr, let ref { refs.append(ref) } else { taken += 1 }
            }
        }
    }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            let n = Int(key.id)
            DispatchQueue.main.async { HotKeys.handler?(n) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
