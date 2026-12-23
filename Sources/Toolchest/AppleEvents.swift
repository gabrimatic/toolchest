import AppKit
import Carbon

/// Asks another app a question or tells it one thing, through Apple events.
///
/// Every call runs off the main thread with a time limit of its own, so an app that hangs can hold up
/// nothing here. The caller checks first that the app is running: an event would start it.
enum AppleEvents {
    enum Failure: Error, Equatable {
        case notPermitted, notRunning
        case failed(Int)
    }

    /// What to ask for, from the inside out: a property of an element of the app.
    indirect enum Object: Sendable {
        case app
        case property(String, of: Object)
        /// The nth element of a class, counted from 1.
        case element(String, Int, of: Object)

        fileprivate var descriptor: NSAppleEventDescriptor {
            func specifier(_ want: String, _ form: String, _ key: NSAppleEventDescriptor, _ container: Object) -> NSAppleEventDescriptor {
                let record = NSAppleEventDescriptor.record()
                record.setDescriptor(NSAppleEventDescriptor(typeCode: AppleEvents.code(want)), forKeyword: AppleEvents.code("want"))
                record.setDescriptor(NSAppleEventDescriptor(enumCode: AppleEvents.code(form)), forKeyword: AppleEvents.code("form"))
                record.setDescriptor(key, forKeyword: AppleEvents.code("seld"))
                record.setDescriptor(container.descriptor, forKeyword: AppleEvents.code("from"))
                return record.coerce(toDescriptorType: AppleEvents.code("obj ")) ?? record
            }
            switch self {
            case .app: return .null()
            case .property(let name, let container):
                return specifier("prop", "prop", NSAppleEventDescriptor(typeCode: AppleEvents.code(name)), container)
            case .element(let name, let index, let container):
                return specifier(name, "indx", NSAppleEventDescriptor(int32: Int32(index)), container)
            }
        }
    }

    /// The value of something, `as` a type when the app can convert it.
    static func get(_ object: Object, from bundleID: String, as type: String? = nil, timeout: TimeInterval = 2) async -> Result<NSAppleEventDescriptor, Failure> {
        await get(object.descriptor, from: bundleID, as: type, timeout: timeout)
    }

    /// The same for an object the app itself handed out.
    static func get(_ property: String, ofReturned object: NSAppleEventDescriptor, from bundleID: String, timeout: TimeInterval = 2) async -> Result<NSAppleEventDescriptor, Failure> {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(property)), forKeyword: code("seld"))
        record.setDescriptor(object, forKeyword: code("from"))
        return await get(record.coerce(toDescriptorType: code("obj ")) ?? record, from: bundleID, as: nil, timeout: timeout)
    }

    private static func get(_ object: NSAppleEventDescriptor, from bundleID: String, as type: String?, timeout: TimeInterval) async -> Result<NSAppleEventDescriptor, Failure> {
        var parameters = ["----": object]
        if let type { parameters["rtyp"] = NSAppleEventDescriptor(typeCode: code(type)) }
        return await send("core", "getd", parameters, to: bundleID, timeout: timeout)
    }

    static func set(_ object: Object, to value: NSAppleEventDescriptor, in bundleID: String, timeout: TimeInterval = 3) async -> Result<NSAppleEventDescriptor, Failure> {
        await send("core", "setd", ["----": object.descriptor, "data": value], to: bundleID, timeout: timeout)
    }

    static func send(_ suite: String, _ event: String, _ parameters: [String: NSAppleEventDescriptor], to bundleID: String,
                     timeout: TimeInterval) async -> Result<NSAppleEventDescriptor, Failure> {
        guard isRunning(bundleID) else { return .failure(.notRunning) }
        let message = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(event), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        for (key, value) in parameters { message.setParam(value, forKeyword: code(key)) }
        // Handed to one thread, used there alone, and its answer handed back once.
        nonisolated(unsafe) let event = message
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                nonisolated(unsafe) let result = deliver(event, timeout: timeout)
                continuation.resume(returning: result)
            }
        }
    }

    private static func deliver(_ event: NSAppleEventDescriptor, timeout: TimeInterval) -> Result<NSAppleEventDescriptor, Failure> {
        do {
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: timeout)
            if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 { return .failure(failure(Int(number))) }
            return .success(reply.paramDescriptor(forKeyword: code("----")) ?? .null())
        } catch {
            return .failure(failure((error as NSError).code))
        }
    }

    private static func failure(_ number: Int) -> Failure {
        switch number {
        case Int(errAEEventNotPermitted), Int(errAEEventWouldRequireUserConsent): .notPermitted
        case Int(procNotFound), Int(connectionInvalid): .notRunning
        default: .failed(number)
        }
    }

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    fileprivate static func code(_ name: String) -> FourCharCode { name.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}

extension NSAppleEventDescriptor {
    /// The items of a list, or the value itself when an app answers with a single one.
    var items: [NSAppleEventDescriptor] {
        guard descriptorType == 0x6C69_7374 /* 'list' */ else { return descriptorType == 0x6E75_6C6C /* 'null' */ ? [] : [self] }
        return numberOfItems > 0 ? (1...numberOfItems).compactMap { atIndex($0) } : []
    }

    /// The file this value stands for: an alias, a file reference or the text of a file URL.
    var file: URL? {
        if let url = fileURLValue ?? coerce(toDescriptorType: 0x6675_726C /* 'furl' */)?.fileURLValue { return url.standardizedFileURL }
        return stringValue.flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0.standardizedFileURL : nil }
    }
}
