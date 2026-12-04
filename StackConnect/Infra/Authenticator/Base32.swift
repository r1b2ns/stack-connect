import Foundation

/// RFC 4648 Base32 decoding of two-factor setup keys.
///
/// Lenient on what people type or copy: case-insensitive, spaces, hyphens and
/// trailing `=` padding are ignored. Anything else outside the alphabet
/// (`A–Z`, `2–7`) is refused, never skipped, so a mistyped key fails instead
/// of silently producing wrong codes.
enum Base32 {

    enum DecodingError: Error, Equatable {
        /// Nothing left once spaces and padding are removed.
        case empty
        /// A character outside the Base32 alphabet.
        case invalidCharacter(Character)
        /// A length no Base32 encoder produces (1, 3 or 6 trailing symbols).
        case invalidLength
    }

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    private static let values: [Character: UInt8] = {
        var map: [Character: UInt8] = [:]
        for (index, character) in alphabet.enumerated() {
            map[character] = UInt8(index)
        }
        return map
    }()

    /// The key without separators, padding or case differences.
    static func normalized(_ string: String) -> String {
        var cleaned = string.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        while cleaned.hasSuffix("=") {
            cleaned.removeLast()
        }
        return cleaned
    }

    static func decode(_ string: String) throws -> Data {
        let cleaned = normalized(string)
        guard !cleaned.isEmpty else { throw DecodingError.empty }

        // 8 symbols carry 5 bytes; a final group of 1, 3 or 6 symbols can't
        // come out of an encoder.
        guard ![1, 3, 6].contains(cleaned.count % 8) else { throw DecodingError.invalidLength }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(cleaned.count * 5 / 8)
        var buffer: UInt32 = 0
        var bitsInBuffer = 0

        for character in cleaned {
            guard let value = values[character] else { throw DecodingError.invalidCharacter(character) }
            buffer = (buffer << 5) | UInt32(value)
            bitsInBuffer += 5
            if bitsInBuffer >= 8 {
                bitsInBuffer -= 8
                bytes.append(UInt8((buffer >> UInt32(bitsInBuffer)) & 0xFF))
            }
        }
        return Data(bytes)
    }

    static func encode(_ data: Data) -> String {
        var output = ""
        var buffer: UInt32 = 0
        var bitsInBuffer = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bitsInBuffer += 8
            while bitsInBuffer >= 5 {
                bitsInBuffer -= 5
                output.append(alphabet[Int((buffer >> UInt32(bitsInBuffer)) & 0x1F)])
            }
        }
        if bitsInBuffer > 0 {
            output.append(alphabet[Int((buffer << UInt32(5 - bitsInBuffer)) & 0x1F)])
        }
        return output
    }
}
