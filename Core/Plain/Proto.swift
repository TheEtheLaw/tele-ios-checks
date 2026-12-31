import Foundation

/// Just enough of protobuf's wire format for Android TV's remote (polo.proto and remotemessage.proto, as Home
/// Assistant's androidtvremote2 has them): the few messages it has, each sent with its length in front. Like protobuf
/// itself, zeros and empty strings aren't written; a message field always is, even an empty one.
enum Proto {

    /// A message being written.
    struct Out {
        private(set) var bytes = [UInt8]()

        func num(_ field: Int, _ v: Int) -> Out {
            guard v != 0 else { return self }
            var o = self
            o.bytes += Proto.varint(UInt64(field) << 3)
            o.bytes += Proto.varint(UInt64(bitPattern: Int64(v)))
            return o
        }

        func data(_ field: Int, _ v: [UInt8]) -> Out { v.isEmpty ? self : part(field, v) }

        func str(_ field: Int, _ s: String) -> Out { data(field, Array(s.utf8)) }

        func msg(_ field: Int, _ m: Out) -> Out { part(field, m.bytes) }

        private func part(_ field: Int, _ v: [UInt8]) -> Out {
            var o = self
            o.bytes += Proto.varint(UInt64(field) << 3 | 2)
            o.bytes += Proto.varint(UInt64(v.count))
            o.bytes += v
            return o
        }

        /// As it's sent: its length, then it.
        var framed: [UInt8] { Proto.varint(UInt64(bytes.count)) + bytes }
    }

    /// A message read: its fields by number.
    struct In {
        enum Value {
            case number(UInt64)
            case data([UInt8])
        }

        private var fields = [Int: Value]()

        /// Reads a message; throws if it isn't one.
        init(_ b: [UInt8]) throws {
            var at = 0
            while at < b.count {
                let key = try Proto.readVarint(b, &at), field = Int(truncatingIfNeeded: key >> 3)
                switch key & 7 {
                case 0:
                    fields[field] = .number(try Proto.readVarint(b, &at))
                case 2:
                    let n = try Proto.readVarint(b, &at)
                    guard n <= UInt64(b.count - at) else { throw AtvError.odd("a length past its message") }
                    fields[field] = .data(Array(b[at..<(at + Int(n))]))
                    at += Int(n)
                case 1, 5:
                    let n = key & 7 == 1 ? 8 : 4
                    guard at + n <= b.count else { throw AtvError.odd("a number cut off") }
                    fields[field] = .number((0..<n).reversed().reduce(0) { $0 << 8 | UInt64(b[at + $1]) })
                    at += n
                default:
                    throw AtvError.odd("wire type \(key & 7)")
                }
            }
        }

        func has(_ field: Int) -> Bool { fields[field] != nil }

        func num(_ field: Int) -> Int {
            if case .number(let v)? = fields[field] { return Int(truncatingIfNeeded: v) }
            return 0
        }

        func bool(_ field: Int) -> Bool { num(field) != 0 }

        func data(_ field: Int) -> [UInt8] {
            if case .data(let d)? = fields[field] { return d }
            return []
        }

        func str(_ field: Int) -> String { String(decoding: data(field), as: UTF8.self) }

        /// A message field (an empty message if it isn't there).
        func msg(_ field: Int) throws -> In { try In(data(field)) }
    }

    /// Takes messages out of what comes over a connection, however it's cut up.
    struct Reader {
        private var waiting = [UInt8]()

        mutating func add(_ b: [UInt8]) { waiting += b }

        /// The next whole message, or nil until more comes. At most 1 MB.
        mutating func next() throws -> In? {
            var n: UInt64 = 0, at = 0
            while true {
                guard at < waiting.count else { return nil }
                let b = waiting[at]
                n |= UInt64(b & 0x7f) << UInt64(7 * at)
                at += 1
                if b & 0x80 == 0 { break }
                if at > 4 { throw AtvError.odd("a length too long") }
            }
            guard n <= 1 << 20 else { throw AtvError.odd("a message too long") }
            guard waiting.count - at >= Int(n) else { return nil }
            let m = Array(waiting[at..<(at + Int(n))])
            waiting.removeFirst(at + Int(n))
            return try In(m)
        }
    }

    static func varint(_ v: UInt64) -> [UInt8] {
        var o = [UInt8](), v = v
        while v & ~0x7f != 0 {
            o.append(UInt8(v & 0x7f) | 0x80)
            v >>= 7
        }
        o.append(UInt8(v))
        return o
    }

    private static func readVarint(_ b: [UInt8], _ at: inout Int) throws -> UInt64 {
        var v: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard at < b.count else { throw AtvError.odd("a number cut off") }
            let x = b[at]
            at += 1
            v |= UInt64(x & 0x7f) << shift
            if x & 0x80 == 0 { return v }
        }
        throw AtvError.odd("a number too long")
    }
}
