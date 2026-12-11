import Foundation

/// Reads the server name a client asks for in its TLS hello. Only a hello that fits in the first TLS record is read.
enum TLSClientHello {
    enum ServerName: Equatable {
        /// The first record hasn't fully arrived.
        case incomplete
        case found(String)
        /// Not a TLS hello, or one without a server name.
        case missing
    }

    static let maxRecordLength = 16_384

    static func serverName(in data: Data) -> ServerName {
        let bytes = [UInt8](data)
        guard bytes.count >= 5 else {
            return .incomplete
        }
        let length = Int(bytes[3]) << 8 | Int(bytes[4])
        guard bytes[0] == 0x16, length <= maxRecordLength else {
            return .missing
        }
        guard bytes.count >= 5 + length else {
            return .incomplete
        }
        var hello = ByteReader(bytes[5 ..< 5 + length])
        guard hello.byte() == 0x01,
              hello.skip(3 + 2 + 32),
              hello.vector(lengthBytes: 1) != nil,
              hello.vector(lengthBytes: 2) != nil,
              hello.vector(lengthBytes: 1) != nil,
              var extensions = hello.vector(lengthBytes: 2).map(ByteReader.init)
        else {
            return .missing
        }
        while let type = extensions.number(bytes: 2), let body = extensions.vector(lengthBytes: 2) {
            if type == 0 {
                return name(in: body)
            }
        }
        return .missing
    }

    /// The server_name extension: a list holding one host name.
    static func name(in body: ArraySlice<UInt8>) -> ServerName {
        var reader = ByteReader(body)
        guard var list = reader.vector(lengthBytes: 2).map(ByteReader.init),
              list.byte() == 0x00,
              let name = list.vector(lengthBytes: 2),
              let text = String(bytes: name, encoding: .ascii)
        else {
            return .missing
        }
        return .found(text.lowercased())
    }
}

struct ByteReader {
    var bytes: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) {
        self.bytes = bytes
    }

    mutating func byte() -> UInt8? {
        bytes.popFirst()
    }

    mutating func skip(_ count: Int) -> Bool {
        guard bytes.count >= count else {
            return false
        }
        bytes = bytes.dropFirst(count)
        return true
    }

    mutating func number(bytes count: Int) -> Int? {
        guard bytes.count >= count else {
            return nil
        }
        let value = bytes.prefix(count).reduce(0) { $0 << 8 | Int($1) }
        bytes = bytes.dropFirst(count)
        return value
    }

    /// A length of `lengthBytes` bytes, then that many bytes.
    mutating func vector(lengthBytes: Int) -> ArraySlice<UInt8>? {
        guard let length = number(bytes: lengthBytes), bytes.count >= length else {
            return nil
        }
        let value = bytes.prefix(length)
        bytes = bytes.dropFirst(length)
        return value
    }
}
