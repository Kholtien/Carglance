import Foundation

/// The outer "Bangcle" envelope around every BYD request and response: white-box AES-CBC with a zero IV,
/// base64, prefixed with "F". Ported line for line from pyBYD's reference cipher (`_crypto/_bangcle_block.py`).
///
/// The tables come from pyBYD's `data/bangcle_tables.bin`, which its authors extracted from BYD's Android app.
/// They are BYD's, not covered by Carglance's MIT licence: keep this provider in a private build.
final class BangcleCodec: Sendable {
    enum Failure: Error, Equatable { case missingTables, badTables(String), badEnvelope(String) }

    private let invRoundTable: [UInt8], invXorTable: [UInt8], invFirstTable: [UInt8]
    private let roundTable: [UInt8], xorTable: [UInt8], finalTable: [UInt8]
    private let permDecrypt: [UInt8], permEncrypt: [UInt8]

    private static let sizes = [0x28000, 0x3C000, 0x1000, 0x28000, 0x3C000, 0x1000, 8, 8]

    /// Loads the bundled tables. Throws rather than crashing when the resource is missing.
    static func bundled() throws -> BangcleCodec {
        guard let url = Bundle.module.url(forResource: "bangcle_tables", withExtension: "bin") else {
            throw Failure.missingTables
        }
        return try BangcleCodec(tables: Data(contentsOf: url))
    }

    init(tables data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 + 8 * 8, Array(bytes[0..<4]) == [0x42, 0x47, 0x54, 0x42] else { throw Failure.badTables("magic") }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        guard u16(4) == 1 else { throw Failure.badTables("version") }
        guard u16(6) == Self.sizes.count else { throw Failure.badTables("count") }
        var tables: [[UInt8]] = []
        for (index, size) in Self.sizes.enumerated() {
            let offset = u32(8 + index * 8), length = u32(12 + index * 8)
            guard length == size, offset + length <= bytes.count else { throw Failure.badTables("table \(index)") }
            tables.append(Array(bytes[offset..<offset + length]))
        }
        invRoundTable = tables[0]
        invXorTable = tables[1]
        invFirstTable = tables[2]
        roundTable = tables[3]
        xorTable = tables[4]
        finalTable = tables[5]
        permDecrypt = tables[6]
        permEncrypt = tables[7]
    }

    func encode(_ plaintext: String) -> String {
        var data = [UInt8](plaintext.utf8)
        let pad = 16 - data.count % 16
        data += [UInt8](repeating: UInt8(pad), count: pad)
        var previous = [UInt8](repeating: 0, count: 16)
        var output: [UInt8] = []
        output.reserveCapacity(data.count)
        for start in stride(from: 0, to: data.count, by: 16) {
            var block = Array(data[start..<start + 16])
            for i in 0..<16 { block[i] ^= previous[i] }
            previous = encryptBlock(block)
            output += previous
        }
        return "F" + Data(output).base64EncodedString()
    }

    func decode(_ envelope: String) throws -> Data {
        var text = envelope.filter { !" \t\r\n".contains($0) }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard text.first == "F" else { throw Failure.badEnvelope("prefix") }
        text.removeFirst()
        if text.count % 4 != 0 { text += String(repeating: "=", count: 4 - text.count % 4) }
        guard let cipher = Data(base64Encoded: text).map([UInt8].init), !cipher.isEmpty, cipher.count % 16 == 0 else {
            throw Failure.badEnvelope("length")
        }
        var previous = [UInt8](repeating: 0, count: 16)
        var output: [UInt8] = []
        output.reserveCapacity(cipher.count)
        for start in stride(from: 0, to: cipher.count, by: 16) {
            let block = Array(cipher[start..<start + 16])
            var plain = decryptBlock(block)
            for i in 0..<16 { plain[i] ^= previous[i] }
            output += plain
            previous = block
        }
        // pyBYD keeps the data as it is when the padding doesn't check out.
        if let pad = output.last, (1...16).contains(Int(pad)), output.count >= Int(pad),
           output.suffix(Int(pad)).allSatisfy({ $0 == pad }) {
            output.removeLast(Int(pad))
        }
        return Data(output)
    }

    // MARK: Block cipher

    private static func load(_ block: [UInt8]) -> [UInt8] {
        var state = [UInt8](repeating: 0, count: 32)
        for col in 0..<4 { for row in 0..<4 { state[col * 8 + row] = block[col + row * 4] } }
        return state
    }

    private static func store(_ state: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: 16)
        for col in 0..<4 { for row in 0..<4 { output[col + row * 4] = state[col * 8 + row] } }
        return output
    }

    /// One round: four word lookups per column, then the nibble XOR chains.
    private func applyRound(_ state: inout [UInt8], number: Int, words: [UInt8], perm: [UInt8], pages: [UInt8]) {
        var temp = [UInt8](repeating: 0, count: 64)
        let base4 = number * 4
        for i in 0..<4 {
            let shift = Int(perm[i * 2])
            for j in 0..<4 {
                let column = (shift + j) & 3
                let index = (Int(state[i * 8 + column]) + (i + (base4 + column) * 4) * 256) * 4
                for k in 0..<4 { temp[i * 16 + j * 4 + k] = words[index + k] }
            }
        }
        var page = 1
        for row in 0..<4 {
            var offset = row
            for col in 0..<4 {
                let first = temp[offset]
                var low = Int(first & 0x0F)
                var high = Int(first & 0xF0)
                let base = col * 0x18 + number * 0x60
                var step = page
                for operand in [temp[offset + 0x10], temp[offset + 0x20], temp[offset + 0x30]] {
                    let value = Int(operand)
                    let lowIndex = low | ((value << 4) & 0xFF)
                    high = ((high >> 4) | ((value >> 4) << 4)) & 0xFF
                    low = Int(pages[(base + step - 1) * 0x100 + lowIndex] & 0x0F)
                    high = Int(pages[(base + step) * 0x100 + high] & 0x0F) << 4
                    step += 2
                }
                state[col + row * 8] = UInt8((high | low) & 0xFF)
                offset += 4
            }
            page += 6
        }
    }

    func encryptBlock(_ block: [UInt8]) -> [UInt8] {
        var state = Self.load(block)
        for number in 0..<9 { applyRound(&state, number: number, words: roundTable, perm: permEncrypt, pages: xorTable) }
        let temp = state
        for row in 0..<4 {
            let r0 = row & 3, r1 = (1 + row) & 3, r2 = (2 + row) & 3, r3 = (3 + row) & 3
            state[row] = finalTable[Int(temp[r0]) + r0 * 0x400]
            state[8 + row] = finalTable[Int(temp[8 + r1]) + r1 * 0x400 + 0x100]
            state[0x10 + row] = finalTable[Int(temp[0x10 + r2]) + r2 * 0x400 + 0x200]
            state[0x18 + row] = finalTable[Int(temp[0x18 + r3]) + r3 * 0x400 + 0x300]
        }
        return Self.store(state)
    }

    func decryptBlock(_ block: [UInt8]) -> [UInt8] {
        var state = Self.load(block)
        for number in stride(from: 9, through: 1, by: -1) {
            applyRound(&state, number: number, words: invRoundTable, perm: permDecrypt, pages: invXorTable)
        }
        let temp = state
        for row in 0..<4 {
            let r1 = (3 + row) & 3, r2 = (2 + row) & 3, r3 = (1 + row) & 3
            state[row] = invFirstTable[Int(temp[row]) + row * 0x400]
            state[8 + row] = invFirstTable[Int(temp[8 + r1]) + r1 * 0x400 + 0x100]
            state[0x10 + row] = invFirstTable[Int(temp[0x10 + r2]) + r2 * 0x400 + 0x200]
            state[0x18 + row] = invFirstTable[Int(temp[0x18 + r3]) + r3 * 0x400 + 0x300]
        }
        return Self.store(state)
    }
}
