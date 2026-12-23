import CommonCrypto
import CryptoKit
import Foundation

/// Hashes, signatures and the inner AES layer of BYD's cloud protocol.
/// Ported from pyBYD (MIT, github.com/jkaberg/pyBYD), `_crypto/hashing.py`, `signing.py` and `aes.py`.
enum BYDCrypto {
    enum Failure: Error, Equatable { case badKey, badHex, cipher(Int32), notText }

    /// MD5 of the UTF-8 text, as upper-case hex.
    static func md5Hex(_ text: String) -> String {
        hex(Insecure.MD5.hash(data: Data(text.utf8)), uppercase: true)
    }

    /// The AES key BYD derives from the account password for the login exchange.
    static func loginKey(password: String) -> String { md5Hex(md5Hex(password)) }

    /// SHA-1 with alternating-case hex digits, dropping a "0" at even positions, as BYD's app does.
    static func sha1Mixed(_ text: String) -> String {
        var mixed = ""
        for (index, byte) in Insecure.SHA1.hash(data: Data(text.utf8)).enumerated() {
            let pair = String(format: "%02x", byte)
            mixed += index % 2 == 0 ? pair.uppercased() : pair
        }
        var filtered = ""
        for (index, character) in mixed.enumerated() where !(character == "0" && index % 2 == 0) {
            filtered.append(character)
        }
        return filtered
    }

    /// The "checkcode" field: MD5 of the compact JSON text, its four 8-digit groups reordered.
    static func checkcode(json: String) -> String {
        let digest = hex(Insecure.MD5.hash(data: Data(json.utf8)), uppercase: false)
        let chars = Array(digest)
        func part(_ from: Int) -> String { String(chars[from..<from + 8]) }
        return part(24) + part(8) + part(16) + part(0)
    }

    /// Fields sorted by key, joined as `key=value&…`, then `&password=<key>`.
    static func signString(_ fields: [String: String], key: String) -> String {
        let sorted = fields.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        return sorted.map { "\($0)=\(fields[$0]!)" }.joined(separator: "&") + "&password=\(key)"
    }

    /// AES-CBC with a zero IV and PKCS#7 padding, returned as upper-case hex.
    static func encryptHex(_ plaintext: String, keyHex: String) throws -> String {
        hex(try crypt(CCOperation(kCCEncrypt), Data(plaintext.utf8), keyHex: keyHex), uppercase: true)
    }

    static func decryptHex(_ cipherHex: String, keyHex: String) throws -> String {
        guard let cipher = bytes(hex: cipherHex) else { throw Failure.badHex }
        let plain = try crypt(CCOperation(kCCDecrypt), cipher, keyHex: keyHex)
        guard let text = String(data: plain, encoding: .utf8) else { throw Failure.notText }
        return text
    }

    private static func crypt(_ operation: CCOperation, _ input: Data, keyHex: String) throws -> Data {
        guard let key = bytes(hex: keyHex), [16, 24, 32].contains(key.count) else { throw Failure.badKey }
        let iv = Data(count: kCCBlockSizeAES128)
        var output = Data(count: input.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        let status = output.withUnsafeMutableBytes { out in
            input.withUnsafeBytes { inp in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, key.count, v.baseAddress, inp.baseAddress, input.count,
                                out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        guard Int(status) == kCCSuccess else { throw Failure.cipher(status) }
        return output.prefix(written)
    }

    static func hex<S: Sequence>(_ bytes: S, uppercase: Bool) -> String where S.Element == UInt8 {
        bytes.map { String(format: uppercase ? "%02X" : "%02x", $0) }.joined()
    }

    static func bytes(hex: String) -> Data? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("0x") || text.hasPrefix("0X") { text.removeFirst(2) }
        guard !text.isEmpty, text.count % 2 == 0 else { return nil }
        var data = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    /// 32 random hex digits, upper case, like the app's `random` field.
    static func randomHex() -> String {
        var generator = SystemRandomNumberGenerator()
        return hex((0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }, uppercase: true)
    }
}

/// A JSON object of strings (or null) that keeps its key order, written the way Python's
/// `json.dumps(…, separators=(",", ":"))` writes it. BYD's checkcode is a hash of this exact text,
/// so the order and escaping have to match the official client byte for byte.
struct OrderedJSON: Equatable, Sendable {
    private(set) var pairs: [(key: String, value: String?)] = []

    init(_ pairs: [(String, String?)] = []) {
        for (key, value) in pairs { self[key] = value }
    }

    static func == (lhs: OrderedJSON, rhs: OrderedJSON) -> Bool {
        lhs.pairs.map(\.key) == rhs.pairs.map(\.key) && lhs.pairs.map(\.value) == rhs.pairs.map(\.value)
    }

    /// Setting an existing key replaces its value in place, as a Python dict does.
    subscript(key: String) -> String? {
        get { pairs.first { $0.key == key }?.value ?? nil }
        set {
            if let index = pairs.firstIndex(where: { $0.key == key }) { pairs[index].value = newValue }
            else { pairs.append((key, newValue)) }
        }
    }

    var dictionary: [String: String] {
        var result: [String: String] = [:]
        for (key, value) in pairs { result[key] = value ?? "null" }
        return result
    }

    func merging(_ other: OrderedJSON) -> OrderedJSON {
        var merged = self
        for (key, value) in other.pairs { merged[key] = value }
        return merged
    }

    /// `asciiOnly` matches Python's default `ensure_ascii=True`.
    func encoded(asciiOnly: Bool = true) -> String {
        "{" + pairs.map { pair in
            Self.quote(pair.key, asciiOnly: asciiOnly) + ":" + (pair.value.map { Self.quote($0, asciiOnly: asciiOnly) } ?? "null")
        }.joined(separator: ",") + "}"
    }

    static func quote(_ text: String, asciiOnly: Bool) -> String {
        var out = "\""
        for unit in text.unicodeScalars {
            switch unit {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                let value = unit.value
                if value < 0x20 || (asciiOnly && value > 0x7E) {
                    if value > 0xFFFF {
                        let shifted = value - 0x10000
                        out += String(format: "\\u%04x\\u%04x", 0xD800 + (shifted >> 10), 0xDC00 + (shifted & 0x3FF))
                    } else {
                        out += String(format: "\\u%04x", value)
                    }
                } else {
                    out.unicodeScalars.append(unit)
                }
            }
        }
        return out + "\""
    }
}
