import Foundation

/// JSON that may hold `//` comments and trailing commas, read as JSON5.
public enum JSONC {
    public static func read<Value: Decodable>(_ type: Value.Type, from file: URL) throws -> Value {
        try decode(type, from: Data(contentsOf: file))
    }

    public static func write(_ value: some Encodable, to file: URL) throws {
        try encode(value).write(to: file, options: .atomic)
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(type, from: data)
    }

    /// Pretty, with sorted keys, for files people edit by hand.
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
