import CSystemd
import Foundation
@_spi(Shell) import LarkspurKit

/// A value as D-Bus knows them.
public indirect enum BusValue: Equatable {
    case byte(UInt8), bool(Bool), int16(Int16), uint16(UInt16), int32(Int32), uint32(UInt32), int64(Int64), uint64(UInt64)
    case double(Double), string(String), path(String), signature(String)
    /// With the signature of an element, as an array may be empty.
    case array(String, [BusValue])
    /// An array of bytes, such as a picture.
    case bytes(Data)
    case structure([BusValue])
    case entry(BusValue, BusValue)
    case variant(BusValue)
    /// An open file. Who gets one has to close it.
    case handle(Int32)

    public var type: String {
        switch self {
        case .byte: "y"
        case .bool: "b"
        case .int16: "n"
        case .uint16: "q"
        case .int32: "i"
        case .uint32: "u"
        case .int64: "x"
        case .uint64: "t"
        case .double: "d"
        case .string: "s"
        case .path: "o"
        case .signature: "g"
        case .array(let element, _): "a" + element
        case .bytes: "ay"
        case .structure(let fields): "(" + fields.map(\.type).joined() + ")"
        case .entry(let key, let value): "{" + key.type + value.type + "}"
        case .variant: "v"
        case .handle: "h"
        }
    }

    /// The value without the variant around it.
    public var plain: BusValue { if case .variant(let value) = self { value.plain } else { self } }
    public var string: String? {
        switch plain { case .string(let s), .path(let s), .signature(let s): s; default: nil }
    }
    public var bool: Bool? { if case .bool(let b) = plain { b } else { nil } }
    public var number: Double? { if case .double(let d) = plain { d } else { int.map(Double.init) } }
    public var int: Int? {
        switch plain {
        case .byte(let n): Int(n)
        case .int16(let n): Int(n)
        case .uint16(let n): Int(n)
        case .int32(let n): Int(n)
        case .uint32(let n): Int(n)
        case .int64(let n): Int(n)
        case .uint64(let n): Int(clamping: n)
        default: nil
        }
    }
    /// The elements of an array or the fields of a structure.
    public var items: [BusValue] {
        switch plain {
        case .array(_, let items), .structure(let items): items
        case .bytes(let data): data.map(BusValue.byte)
        default: []
        }
    }
    public var data: Data? { if case .bytes(let data) = plain { data } else { nil } }
    /// The entries of a dictionary with text as keys.
    public var dictionary: [String: BusValue] {
        var out: [String: BusValue] = [:]
        for case .entry(let key, let value) in items { if let key = key.string { out[key] = value.plain } }
        return out
    }
}

public struct BusError: Error { public var name: String, message: String }

/// A message that arrived.
public struct BusMessage {
    public var sender: String, path: String, interface: String, member: String
    public var arguments: [BusValue]
}

/// A connection to D-Bus that works within the app's event loop. Nothing here
/// waits for an answer.
public final class Bus {
    public static let session = Bus(isSystem: false), system = Bus(isSystem: true)

    private var bus: OpaquePointer?
    private var loop: EventLoop { Application.shared.loop }
    private var isScheduled = false

    private init(isSystem: Bool) {
        var bus: OpaquePointer?
        let result = isSystem ? sd_bus_open_system(&bus) : sd_bus_open_user(&bus)
        guard result >= 0, let bus else {
            FileHandle.standardError.write(Data("No \(isSystem ? "system" : "session") bus: \(String(cString: strerror(-result)))\n".utf8))
            return
        }
        self.bus = bus
        loop.whenReadable(sd_bus_get_fd(bus)) { [unowned self] in process() }
        process()
    }

    private func process() {
        guard let bus else { return }
        while true {
            let result = sd_bus_process(bus, nil)
            if result > 0 { continue }
            if result < 0 {
                // The bus is gone for good. Menus then come from us alone.
                loop.stopReading(sd_bus_get_fd(bus))
                sd_bus_unref(bus)
                self.bus = nil
            }
            return
        }
    }
    /// Sends what is waiting, and handles what came meanwhile.
    private func processSoon() {
        guard !isScheduled else { return }
        isScheduled = true
        loop.schedule(after: 0) { [self] in
            isScheduled = false
            process()
        }
    }

    // MARK: Calls

    private final class Call {
        let done: (Result<[BusValue], BusError>) -> Void
        init(_ done: @escaping (Result<[BusValue], BusError>) -> Void) { self.done = done }
    }

    public func call(_ destination: String, _ path: String, _ interface: String, _ member: String, _ arguments: [BusValue] = [],
              timeout: Double = 3, canAsk: Bool = false, starts: Bool = true, _ done: @escaping (Result<[BusValue], BusError>) -> Void = { _ in }) {
        var message: OpaquePointer?
        guard let bus, sd_bus_message_new_method_call(bus, &message, destination, path, interface, member) >= 0, let message else {
            return done(.failure(BusError(name: "larkspur.NotSent", message: "cannot call \(member)")))
        }
        defer { sd_bus_message_unref(message) }
        if canAsk { sd_bus_message_set_allow_interactive_authorization(message, 1) }
        // Opening a menu must not start an app that has just ended.
        sd_bus_message_set_auto_start(message, starts && !destination.hasPrefix(":") ? 1 : 0)
        for argument in arguments where Self.append(argument, to: message) < 0 {
            return done(.failure(BusError(name: "larkspur.NotSent", message: "bad argument for \(member)")))
        }
        let call = Unmanaged.passRetained(Call(done))
        let result = sd_bus_call_async(bus, nil, message, { reply, data, _ in
            let call = Unmanaged<Call>.fromOpaque(data!).takeRetainedValue()
            if let error = sd_bus_message_get_error(reply) {
                call.done(.failure(BusError(name: Bus.text(error.pointee.name), message: Bus.text(error.pointee.message))))
            } else {
                call.done(Bus.read(reply).map { .success($0) } ?? .failure(BusError(name: "larkspur.BadReply", message: "")))
            }
            return 0
        }, call.toOpaque(), UInt64(timeout * 1e6))
        guard result >= 0 else {
            call.release()
            return done(.failure(BusError(name: "larkspur.NotSent", message: Self.text(strerror(-result)))))
        }
        processSoon()
        loop.schedule(after: timeout + 0.01) { [self] in process() }
    }

    // MARK: Signals

    /// Keeps a subscription going for as long as it exists.
    public final class Subscription {
        fileprivate var slot: OpaquePointer?
        fileprivate let received: (BusMessage) -> Void
        fileprivate init(_ received: @escaping (BusMessage) -> Void) { self.received = received }
        deinit { sd_bus_slot_unref(slot) }
    }

    public func subscribe(_ sender: String?, _ path: String?, _ interface: String, _ member: String,
                   _ received: @escaping (BusMessage) -> Void) -> Subscription {
        let out = Subscription(received)
        guard let bus else { return out }
        sd_bus_match_signal_async(bus, &out.slot, sender, path, interface, member, { message, data, _ in
            let target = Unmanaged<Subscription>.fromOpaque(data!).retain()
            defer { target.release() }
            if let message = Bus.message(message) { target.takeUnretainedValue().received(message) }
            return 0
        }, nil, Unmanaged.passUnretained(out).toOpaque())
        processSoon()
        return out
    }

    // MARK: Serving

    private final class Server {
        let handle: (BusMessage) -> [BusValue]?
        init(_ handle: @escaping (BusMessage) -> [BusValue]?) { self.handle = handle }
    }

    /// Offers an object under a name. `handle` answers calls, or returns nil
    /// for those it does not know.
    public func serve(_ name: String, _ path: String, _ handle: @escaping (BusMessage) -> [BusValue]?) {
        guard let bus else { return }
        let server = Unmanaged.passRetained(Server(handle)).toOpaque()
        sd_bus_add_object(bus, nil, path, { message, data, _ in
            let server = Unmanaged<Server>.fromOpaque(data!).takeUnretainedValue()
            guard let call = Bus.message(message), let answer = server.handle(call) else { return 0 }
            var reply: OpaquePointer?
            guard sd_bus_message_new_method_return(message, &reply) >= 0 else { return -1 }
            defer { sd_bus_message_unref(reply) }
            for value in answer { _ = Bus.append(value, to: reply!) }
            return sd_bus_message_send(reply) < 0 ? -1 : 1
        }, server)
        claim(name)
    }
    /// Takes a name on the bus. If another program still has it, it comes to us
    /// when that ends.
    public func claim(_ name: String) {
        guard let bus else { return }
        sd_bus_request_name_async(bus, nil, name, UInt64(SD_BUS_NAME_QUEUE), { _, _, _ in 0 }, nil)
        processSoon()
    }

    /// What a call gets, now or later. One that is forgotten is refused.
    public final class Reply {
        private var call: OpaquePointer?
        fileprivate init(_ call: OpaquePointer?) { self.call = sd_bus_message_ref(call) }
        deinit { if call != nil { refuse("org.freedesktop.DBus.Error.Failed", "No answer") } }

        public func answer(_ values: [BusValue] = []) {
            guard let call else { return }
            self.call = nil
            defer { sd_bus_message_unref(call) }
            var reply: OpaquePointer?
            guard sd_bus_message_new_method_return(call, &reply) >= 0 else { return }
            defer { sd_bus_message_unref(reply) }
            for value in values { _ = Bus.append(value, to: reply!) }
            sd_bus_message_send(reply)
        }
        public func refuse(_ name: String, _ text: String) {
            guard let call else { return }
            self.call = nil
            defer { sd_bus_message_unref(call) }
            name.withCString { name in text.withCString { text in
                var error = sd_bus_error(name: name, message: text, _need_free: 0)
                sd_bus_reply_method_error(call, &error)
            } }
        }
    }
    private final class Desk {
        let handle: (BusMessage, Reply) -> Bool
        init(_ handle: @escaping (BusMessage, Reply) -> Bool) { self.handle = handle }
    }
    /// Offers an object without a name of its own, for a program that was told
    /// where it is. `handle` returns false for calls that it does not know.
    public func offer(_ path: String, _ handle: @escaping (BusMessage, Reply) -> Bool) {
        guard let bus else { return }
        withdraw(path)
        let desk = Desk(handle)
        var slot: OpaquePointer?
        sd_bus_add_object(bus, &slot, path, { message, data, _ in
            let desk = Unmanaged<Desk>.fromOpaque(data!).takeUnretainedValue()
            guard let call = Bus.message(message), call.interface != "org.freedesktop.DBus.Introspectable", call.interface != "org.freedesktop.DBus.Peer" else { return 0 }
            let reply = Reply(message)
            if !desk.handle(call, reply) { reply.refuse("org.freedesktop.DBus.Error.UnknownMethod", "Unknown method") }
            return 1
        }, Unmanaged.passUnretained(desk).toOpaque())
        if let slot { offered[path] = (slot, desk) }
    }
    private var offered: [String: (slot: OpaquePointer, desk: Desk)] = [:]
    /// The object is gone from now on.
    public func withdraw(_ path: String) {
        guard let (slot, desk) = offered.removeValue(forKey: path) else { return }
        // Perhaps it is being called right now.
        loop.schedule(after: 0) { sd_bus_slot_unref(slot); _ = desk }
    }

    /// Tells everyone who listens, or only one of them.
    public func emit(_ path: String, _ interface: String, _ member: String, _ arguments: [BusValue] = [], to receiver: String? = nil) {
        var message: OpaquePointer?
        guard let bus, sd_bus_message_new_signal(bus, &message, path, interface, member) >= 0, let message else { return }
        defer { sd_bus_message_unref(message) }
        if let receiver { sd_bus_message_set_destination(message, receiver) }
        for argument in arguments where Self.append(argument, to: message) < 0 { return }
        sd_bus_send(bus, message, nil)
        processSoon()
    }

    // MARK: Reading and writing

    private static func text(_ s: UnsafePointer<CChar>?) -> String { s.map { String(cString: $0) } ?? "" }

    private static func message(_ m: OpaquePointer?) -> BusMessage? {
        guard let arguments = read(m) else { return nil }
        return BusMessage(sender: text(sd_bus_message_get_sender(m)), path: text(sd_bus_message_get_path(m)),
                          interface: text(sd_bus_message_get_interface(m)), member: text(sd_bus_message_get_member(m)), arguments: arguments)
    }

    /// All values that remain in a message or in the container entered last.
    private static func read(_ m: OpaquePointer?) -> [BusValue]? {
        var out: [BusValue] = []
        while true {
            var type: CChar = 0, contents: UnsafePointer<CChar>?
            let more = sd_bus_message_peek_type(m, &type, &contents)
            if more < 0 { return nil }
            if more == 0 { return out }
            let letter = Character(UnicodeScalar(UInt8(bitPattern: type)))
            if "avre".contains(letter) {
                // The contents' signature lives in the message until it is left.
                let inner = text(contents)
                if letter == "a", inner == "y" {
                    var bytes: UnsafeRawPointer?, count = 0
                    guard sd_bus_message_read_array(m, CChar(UInt8(ascii: "y")), &bytes, &count) >= 0 else { return nil }
                    out.append(.bytes(bytes.map { Data(bytes: $0, count: count) } ?? Data()))
                    continue
                }
                guard sd_bus_message_enter_container(m, type, contents) >= 0, let values = read(m),
                      sd_bus_message_exit_container(m) >= 0 else { return nil }
                switch letter {
                case "a": out.append(.array(inner, values))
                case "v": if let value = values.first { out.append(.variant(value)) }
                case "e": if values.count == 2 { out.append(.entry(values[0], values[1])) }
                default: out.append(.structure(values))
                }
                continue
            }
            func basic<T: BitwiseCopyable>(_ empty: T, _ make: (T) -> BusValue) -> Bool {
                var value = empty
                guard sd_bus_message_read_basic(m, type, &value) >= 0 else { return false }
                out.append(make(value))
                return true
            }
            let none: UnsafePointer<CChar>? = nil
            let isRead = switch letter {
            case "y": basic(UInt8(0)) { .byte($0) }
            case "b": basic(Int32(0)) { .bool($0 != 0) }
            case "n": basic(Int16(0)) { .int16($0) }
            case "q": basic(UInt16(0)) { .uint16($0) }
            case "i": basic(Int32(0)) { .int32($0) }
            case "u": basic(UInt32(0)) { .uint32($0) }
            case "x": basic(Int64(0)) { .int64($0) }
            case "t": basic(UInt64(0)) { .uint64($0) }
            case "d": basic(Double(0)) { .double($0) }
            case "s": basic(none) { .string(text($0)) }
            case "o": basic(none) { .path(text($0)) }
            case "g": basic(none) { .signature(text($0)) }
            // It belongs to the message, which goes away.
            case "h": basic(Int32(-1)) { .handle(fcntl($0, F_DUPFD_CLOEXEC, 0)) }
            default: sd_bus_message_skip(m, nil) >= 0
            }
            if !isRead { return nil }
        }
    }

    private static func append(_ value: BusValue, to m: OpaquePointer) -> Int32 {
        func basic<T>(_ type: Character, _ value: T) -> Int32 {
            withUnsafePointer(to: value) { sd_bus_message_append_basic(m, CChar(type.asciiValue!), $0) }
        }
        func text(_ type: Character, _ value: String) -> Int32 {
            value.withCString { sd_bus_message_append_basic(m, CChar(type.asciiValue!), $0) }
        }
        func container(_ type: Character, _ contents: String, _ values: [BusValue]) -> Int32 {
            let opened = sd_bus_message_open_container(m, CChar(type.asciiValue!), contents)
            if opened < 0 { return opened }
            for value in values {
                let result = append(value, to: m)
                if result < 0 { return result }
            }
            return sd_bus_message_close_container(m)
        }
        switch value {
        case .byte(let v): return basic("y", v)
        case .bool(let v): return basic("b", Int32(v ? 1 : 0))
        case .int16(let v): return basic("n", v)
        case .uint16(let v): return basic("q", v)
        case .int32(let v): return basic("i", v)
        case .uint32(let v): return basic("u", v)
        case .int64(let v): return basic("x", v)
        case .uint64(let v): return basic("t", v)
        case .double(let v): return basic("d", v)
        case .handle(let v): return basic("h", v)
        case .string(let v): return text("s", v)
        case .path(let v): return text("o", v)
        case .signature(let v): return text("g", v)
        case .array(let element, let values): return container("a", element, values)
        case .bytes(let data): return data.withUnsafeBytes { sd_bus_message_append_array(m, CChar(UInt8(ascii: "y")), $0.baseAddress, data.count) }
        case .structure(let values): return container("r", values.map(\.type).joined(), values)
        case .entry(let key, let value): return container("e", key.type + value.type, [key, value])
        case .variant(let value): return container("v", value.type, [value])
        }
    }
}
