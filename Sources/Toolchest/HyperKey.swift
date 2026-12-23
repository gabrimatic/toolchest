import CoreGraphics
import Foundation
import IOKit.hid
import IOKit.hidsystem
import os

/// Caps Lock → F18 at the HID level, so the event tap can turn F18 into the Hyper chord.
///
/// The mapping is a per-keyboard `UserKeyMapping` property, set through the public IOHID event
/// system client (the same thing `hidutil property --set` does). Toolchest only adds and removes its own
/// entry and keeps any other mappings the user has. The property does not survive a reboot. Toolchest
/// removes its entry when the tool goes off, while the screen is locked or another user has the Mac, and
/// when it quits; HyperGuard removes it when Toolchest crashes or is killed.
enum HyperMapping {
    static let capsLock: UInt64 = 0x7_0000_0039
    static let f18: UInt64 = 0x7_0000_006D
    static let srcKey = "HIDKeyboardModifierMappingSrc"
    static let dstKey = "HIDKeyboardModifierMappingDst"

    /// Existing mappings plus Caps Lock → F18 (replacing any other Caps Lock mapping).
    static func adding(to existing: [[String: UInt64]]) -> [[String: UInt64]] {
        existing.filter { $0[srcKey] != capsLock } + [[srcKey: capsLock, dstKey: f18]]
    }

    /// Existing mappings minus Toolchest's own Caps Lock → F18 entry.
    static func removing(from existing: [[String: UInt64]]) -> [[String: UInt64]] {
        existing.filter { !($0[srcKey] == capsLock && $0[dstKey] == f18) }
    }

    static func contains(_ existing: [[String: UInt64]]) -> Bool {
        existing.contains { $0[srcKey] == capsLock && $0[dstKey] == f18 }
    }

    private static let log = Logger(subsystem: "info.gabrimatic.toolchest", category: "hyper")

    /// Runs `body` with the current keyboard services. The services belong to the client, so the
    /// client must outlive every use of them (a fresh client also sees newly attached keyboards).
    private static func withKeyboards<T>(_ body: ([IOHIDServiceClient]) -> T) -> T {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        return withExtendedLifetime(client) {
            let services = (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient]) ?? []
            return body(services.filter {
                IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0
            })
        }
    }

    private static func mapping(of service: IOHIDServiceClient) -> [[String: UInt64]] {
        guard let raw = IOHIDServiceClientCopyProperty(service, "UserKeyMapping" as CFString) as? [[String: Any]] else { return [] }
        return raw.compactMap { entry in
            guard let src = (entry[srcKey] as? NSNumber)?.uint64Value, let dst = (entry[dstKey] as? NSNumber)?.uint64Value else { return nil }
            return [srcKey: src, dstKey: dst]
        }
    }

    private static func setMapping(_ mapping: [[String: UInt64]], on service: IOHIDServiceClient) -> Bool {
        let value = mapping.map { entry in entry.mapValues { NSNumber(value: $0) } } as NSArray
        return IOHIDServiceClientSetProperty(service, "UserKeyMapping" as CFString, value)
    }

    /// Applies Caps Lock → F18 to every keyboard. Returns false if no keyboard accepted it.
    @discardableResult
    static func apply() -> Bool {
        let applied = withKeyboards { keyboards in
            keyboards.reduce(0) { count, keyboard in
                let current = mapping(of: keyboard)
                if contains(current) { return count + 1 }
                return setMapping(adding(to: current), on: keyboard) ? count + 1 : count
            }
        }
        if applied == 0 { log.error("no keyboard accepted the Caps Lock mapping") }
        return applied > 0
    }

    /// Removes Toolchest's entry from every keyboard; leaves other mappings alone.
    static func revert() {
        withKeyboards { keyboards in
            for keyboard in keyboards {
                let current = mapping(of: keyboard)
                guard contains(current) else { continue }
                _ = setMapping(removing(from: current), on: keyboard)
            }
        }
    }

    /// Switches capitals off. While Caps Lock is a Hyper key nobody could: it would stay on for good.
    static func turnOffCapitals() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else { return }
        defer { IOServiceClose(connection) }
        var on = false
        guard IOHIDGetModifierLockState(connection, Int32(kIOHIDCapsLockState), &on) == KERN_SUCCESS, on else { return }
        IOHIDSetModifierLockState(connection, Int32(kIOHIDCapsLockState), false)
    }
}

/// Gives Caps Lock back when Toolchest cannot do it itself, because it crashed or was killed.
///
/// While the Hyper key is on, a second copy of the program sleeps with one end of a pipe. When Toolchest
/// goes away without saying so, macOS closes the other end; the copy wakes, removes the mapping, lets go
/// of the four modifiers and ends. It does nothing else, and it never outlives Toolchest.
@MainActor
final class HyperGuard {
    nonisolated static let argument = "--give-back-caps-lock"
    private var helper: Process?
    private var pipe: Pipe?

    func start() {
        guard helper?.isRunning != true, let program = Bundle.main.executableURL else { return }
        let pipe = Pipe(), helper = Process()
        helper.executableURL = program
        helper.arguments = [Self.argument]
        helper.standardInput = pipe
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        // Writing to a copy that is already gone must fail, not end the app.
        signal(SIGPIPE, SIG_IGN)
        guard (try? helper.run()) != nil else { return }
        self.helper = helper
        self.pipe = pipe
    }

    /// Toolchest has put Caps Lock back itself, so the copy just ends.
    func stop() {
        guard let pipe else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: Data([1]))
        try? pipe.fileHandleForWriting.close()
        self.pipe = nil
        helper = nil
    }

    /// The copy’s whole life. It starts before anything else of the app does.
    nonisolated static func run() -> Never {
        signal(SIGINT, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        var byte: UInt8 = 0
        var count: Int
        repeat { count = read(STDIN_FILENO, &byte, 1) } while count < 0 && errno == EINTR
        if count != 1 {
            HyperMapping.revert()
            if CGEventSource.flagsState(.hidSystemState).isSuperset(of: Synth.hyperFlags) { Synth.postHyperModifiers(down: false) }
        }
        exit(0)
    }
}

/// Says when a keyboard is plugged in or reconnects over Bluetooth, so the mapping gets there too.
@MainActor
final class KeyboardWatcher {
    private var manager: IOHIDManager?
    var onKeyboardAdded: (() -> Void)?

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, _ in
            guard let context else { return }
            let watcher = Unmanaged<KeyboardWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                // The new service appears a moment after the device.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { watcher.onKeyboardAdded?() }
            }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // Opening is not needed for matching callbacks, and would need Input Monitoring.
        self.manager = manager
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = nil
    }
}
