import Foundation
import XCTest
@testable import GigaAMNative

final class SentencePieceTests: XCTestCase {
    func testWordsPunctuationAndControlTokens() throws {
        let tokenizer = try tokenizer([
            ("<unk>", 2), ("<s>", 3), ("▁Привет", 1), (",", 1),
            ("▁Swift", 1), ("!", 1), ("▁", 1)
        ])
        XCTAssertEqual(try tokenizer.decode([1, 2, 3, 4, 5], final: true), "Привет, Swift!")
        XCTAssertEqual(try tokenizer.decode([2, 6, 6, 4], final: true), "Привет   Swift")
        XCTAssertEqual(try tokenizer.decode([], final: true), "")
        XCTAssertThrowsError(try tokenizer.decode([99], final: true))
    }

    func testUTF8BytesAreNotPublishedUntilComplete() throws {
        let tokenizer = try tokenizer([("<0xD0>", 6), ("<0xAF>", 6)])
        XCTAssertEqual(try tokenizer.decode([0], final: false), "")
        XCTAssertEqual(try tokenizer.decode([0, 1], final: false), "Я")
        XCTAssertEqual(try tokenizer.decode([0], final: true), "�")
    }

    func testMalformedProtobufIsRejected() {
        for data in [Data(), Data([0]), Data([10, 100, 1]), Data([128]),
                     Data([10, 2, 10, 255]), Data(repeating: 255, count: 20)] {
            XCTAssertThrowsError(try SentencePiece(data: data))
        }
    }

    private func tokenizer(_ pieces: [(String, UInt8)]) throws -> SentencePiece {
        var data = Data()
        for (text, type) in pieces {
            let bytes = Array(text.utf8)
            let entry = [UInt8(10), UInt8(bytes.count)] + bytes + [24, type]
            data.append(contentsOf: [10, UInt8(entry.count)] + entry)
        }
        return try SentencePiece(data: data)
    }
}
