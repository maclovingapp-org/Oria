import Foundation
import Testing
@testable import OriaCohere

@Suite struct SentencePieceModelTests {
    /// One `SentencePiece` message: text, score and type.
    private func piece(_ text: String, type: UInt8 = 1) -> Data {
        var body = Data([0x0A, UInt8(text.utf8.count)]) + Data(text.utf8)
        body += Data([0x15, 0, 0, 0x80, 0x3F, 0x18, type])
        return Data([0x0A, UInt8(body.count)]) + body
    }

    private var model: Data { piece("<unk>", type: 2) + piece("▁hello") + piece("▁world") }

    @Test func readsPieces() throws {
        let parsed = try SentencePieceModel(data: model)
        #expect(parsed.pieces.map(\.text) == ["<unk>", "▁hello", "▁world"])
        #expect(parsed[1]?.score == 1)
        #expect(parsed[0]?.pieceType == .unknown)
    }

    /// A download cut short at any byte gives an error or fewer pieces, never a crash.
    @Test func everyTruncationIsHandled() throws {
        let whole = model
        for length in 0..<whole.count {
            let count = (try? SentencePieceModel(data: whole.prefix(length)))?.count ?? 0
            #expect(count < 3)
        }
    }

    @Test func damagedBytesAreHandled() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            var bytes = model
            for _ in 0..<4 { bytes[Int.random(in: 0..<bytes.count, using: &generator)] = .random(in: 0...255, using: &generator) }
            _ = try? SentencePieceModel(data: bytes)
        }
        // A length of -1, and one that overflows when added to the offset.
        let huge = Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01])
        #expect(throws: SentencePieceModelError.self) { try SentencePieceModel(data: huge) }
        #expect(throws: SentencePieceModelError.self) {
            try SentencePieceModel(data: Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F]))
        }
    }

    @Test func slicesWork() throws {
        let padded = Data([1, 2, 3]) + model
        #expect(try SentencePieceModel(data: padded.dropFirst(3)).count == 3)
    }
}
