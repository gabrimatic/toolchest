import Carbon.HIToolbox
import Foundation

/// Which key types which letter in the user's keyboard layout. Shortcuts go by letter, so ⌘Q is the key
/// that types Q while ⌘ is held, wherever the layout has it.
///
/// Key codes stay in their US names everywhere else; this translates on the way in and out.
struct KeyLayout: Sendable, Equatable {
    private var toUS: [Int64: Int64] = [:]
    private var fromUS: [Int64: Int64] = [:]

    /// The US name of a key: the code of the key that types the same letter on a US keyboard.
    func usCode(_ code: Int64) -> Int64 { toUS[code] ?? code }
    /// The key that types what `code` types on a US keyboard.
    func key(_ code: Int) -> Int64 { fromUS[Int64(code)] ?? Int64(code) }

    private static let letters: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G,
        "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N,
        "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U,
        "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
    ]

    /// The layout in use now. macOS answers this on the main thread only.
    @MainActor static var current: KeyLayout {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return KeyLayout() }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var layout = KeyLayout()
        data.withUnsafeBytes { buffer in
            guard let keys = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<50 {
                var dead: UInt32 = 0, length = 0
                var typed = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(keys, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &typed)
                guard status == noErr, length == 1, let letter = String(utf16CodeUnits: typed, count: 1).lowercased().first,
                      let us = letters[letter] else { continue }
                layout.toUS[Int64(code)] = Int64(us)
                if layout.fromUS[Int64(us)] == nil { layout.fromUS[Int64(us)] = Int64(code) }
            }
        }
        // A layout without Latin letters keeps the US places.
        return layout.fromUS.count == letters.count ? layout : KeyLayout()
    }
}
