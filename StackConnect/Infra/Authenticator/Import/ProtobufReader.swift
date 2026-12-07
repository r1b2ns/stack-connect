import Foundation

/// A minimal protocol buffers (proto3 wire format) reader: enough to decode
/// Google Authenticator's `MigrationPayload` without a package dependency.
///
/// Reads `(field number, value)` pairs in order. Varints and length-delimited
/// fields are returned; fixed 32/64-bit fields are read and returned as raw
/// bytes, so unknown fields of any supported wire type can be skipped.
/// Groups (wire types 3 and 4, deprecated) are refused.
struct ProtobufReader {

    enum ReadError: Error, Equatable {
        /// The data ends in the middle of a field.
        case truncated
        /// A varint longer than 10 bytes.
        case malformedVarint
        case unsupportedWireType(Int)
        /// Field number 0, which no encoder produces.
        case invalidFieldNumber
    }

    enum Value: Equatable {
        case varint(UInt64)
        case lengthDelimited(Data)
        case fixed(Data)
    }

    struct Field: Equatable {
        let number: Int
        let value: Value
    }

    private let bytes: [UInt8]
    private var index = 0

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var isAtEnd: Bool { index >= bytes.count }

    /// Every field of the message, in order.
    static func fields(of data: Data) throws -> [Field] {
        var reader = ProtobufReader(data)
        var fields: [Field] = []
        while !reader.isAtEnd {
            fields.append(try reader.nextField())
        }
        return fields
    }

    mutating func nextField() throws -> Field {
        let key = try readVarint()
        let number = Int(truncatingIfNeeded: key >> 3)
        guard number > 0 else { throw ReadError.invalidFieldNumber }
        switch Int(key & 0x7) {
        case 0:
            return Field(number: number, value: .varint(try readVarint()))
        case 1:
            return Field(number: number, value: .fixed(try readBytes(count: 8)))
        case 2:
            let length = try readVarint()
            guard length <= UInt64(bytes.count - index) else { throw ReadError.truncated }
            return Field(number: number, value: .lengthDelimited(try readBytes(count: Int(length))))
        case 5:
            return Field(number: number, value: .fixed(try readBytes(count: 4)))
        case let wireType:
            throw ReadError.unsupportedWireType(wireType)
        }
    }

    mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard index < bytes.count else { throw ReadError.truncated }
            guard shift < 64 else { throw ReadError.malformedVarint }
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
    }

    private mutating func readBytes(count: Int) throws -> Data {
        guard count >= 0, count <= bytes.count - index else { throw ReadError.truncated }
        defer { index += count }
        return Data(bytes[index..<(index + count)])
    }
}

extension ProtobufReader.Value {
    var varintValue: UInt64? {
        if case .varint(let value) = self { return value }
        return nil
    }

    var dataValue: Data? {
        if case .lengthDelimited(let data) = self { return data }
        return nil
    }

    /// A UTF-8 string field (invalid UTF-8 gives `nil`).
    var stringValue: String? {
        dataValue.flatMap { String(data: $0, encoding: .utf8) }
    }
}
