import Foundation
import Network
import XCTest
import os
@testable import GigaAMNative

final class ModelDownloadTests: XCTestCase {
    func testProgressArrivesBeforeFileCompletesAndTemporaryFileSurvivesCallback() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        defer { server.stop() }
        let intermediate = expectation(description: "Progress before the entire file arrives")
        let updates = OSAllocatedUnfairLock(initialState: [Int64]())
        let transfer = Task {
            try await ModelDownload.download(from: base.appendingPathComponent("file")) { bytes in
                updates.withLock { values in
                    if bytes > 0, bytes < DownloadServer.size, !values.contains(where: { $0 > 0 && $0 < DownloadServer.size }) {
                        intermediate.fulfill()
                    }
                    values.append(bytes)
                }
            }
        }
        await fulfillment(of: [intermediate], timeout: 10)
        let (file, response) = try await transfer.value
        defer { try? FileManager.default.removeItem(at: file) }
        await Task.yield()
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(try Data(contentsOf: file), Data(repeating: 120, count: Int(DownloadServer.size)))
        let values = updates.withLock { $0 }
        XCTAssertTrue(values.contains { $0 > 0 && $0 < DownloadServer.size })
        XCTAssertEqual(values.last, DownloadServer.size)
        XCTAssertEqual(values, values.sorted())
    }

    func testRedirectPreservesProgressAndResponse() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        defer { server.stop() }
        let intermediate = OSAllocatedUnfairLock(initialState: false)
        let (file, response) = try await ModelDownload.download(from: base.appendingPathComponent("redirect")) { bytes in
            if bytes > 0 && bytes < DownloadServer.size { intermediate.withLock { $0 = true } }
        }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(response.url?.lastPathComponent, "file")
        XCTAssertTrue(intermediate.withLock { $0 })
    }

    func testCancellationDuringDownload() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        defer { server.stop() }
        let started = expectation(description: "First bytes received")
        let seen = OSAllocatedUnfairLock(initialState: false)
        let transfer = Task {
            try await ModelDownload.download(from: base.appendingPathComponent("file")) { bytes in
                seen.withLock { value in
                    if bytes > 0 && !value {
                        value = true
                        started.fulfill()
                    }
                }
            }
        }
        await fulfillment(of: [started], timeout: 10)
        transfer.cancel()
        do {
            let (file, _) = try await transfer.value
            try? FileManager.default.removeItem(at: file)
            XCTFail("A cancelled transfer must not return a completed file")
        } catch is CancellationError {
            // Expected: cancellation also terminates the underlying URLSession task.
        }
    }

    func testCancellationBeforeStarting() async throws {
        let transfer = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ModelDownload.download(from: URL(string: "http://127.0.0.1:1/unused")!) { _ in
                XCTFail("A pre-cancelled task must not publish progress")
            }
        }
        do {
            let (file, _) = try await transfer.value
            try? FileManager.default.removeItem(at: file)
            XCTFail("Expected cancellation before creating a session")
        } catch is CancellationError {
        }
    }

    func testInterruptedResponseThrowsInsteadOfReturningPartialFile() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        defer { server.stop() }
        do {
            let (file, _) = try await ModelDownload.download(from: base.appendingPathComponent("truncated")) { _ in }
            try? FileManager.default.removeItem(at: file)
            XCTFail("An incomplete HTTP response must fail")
        } catch {
            XCTAssertEqual((error as NSError).domain, NSURLErrorDomain)
        }
    }

    func testHTTPErrorIsReturnedForModelStoreValidation() async throws {
        let server = try DownloadServer()
        let base = try await server.start()
        defer { server.stop() }
        let (file, response) = try await ModelDownload.download(from: base.appendingPathComponent("error")) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 503)
    }
}

/// Loopback-only, throttled HTTP fixture. No model, external server, or Python needed.
final class DownloadServer: @unchecked Sendable {
    static let size: Int64 = 32 * 65_536
    static let modelSize: Int64 = 128 * 65_536
    private let requests = OSAllocatedUnfairLock(initialState: [String]())
    var requestPaths: [String] { requests.withLock { $0 } }
    private let queue = DispatchQueue(label: "dictation.tests.http")
    private let listener: NWListener
    // Accessed exclusively on queue.
    private var connections: [NWConnection] = []
    private var resolved = false

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [self] state in
                guard !resolved else { return }
                switch state {
                case .ready:
                    resolved = true
                    continuation.resume(returning: URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")!)
                case .failed(let error):
                    resolved = true
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [self] connection in
                connections.append(connection)
                connection.start(queue: queue)
                receive(connection, header: Data())
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        queue.async { [self] in
            listener.cancel()
            connections.forEach { $0.cancel() }
            connections = []
            listener.newConnectionHandler = nil
            listener.stateUpdateHandler = nil
        }
    }

    private func receive(_ connection: NWConnection, header: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { [self] data, _, ended, error in
            let header = header + (data ?? Data())
            guard error == nil, header.count < 16_384 else { connection.cancel(); return }
            guard let request = String(data: header, encoding: .utf8), request.contains("\r\n\r\n") else {
                if ended { connection.cancel() } else { receive(connection, header: header) }
                return
            }
            let path = request.split(separator: " ").dropFirst().first ?? "/"
            requests.withLock { $0.append(String(path)) }
            if path == "/redirect" {
                sendFinal(connection, "HTTP/1.1 302 Found\r\nLocation: /file\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            } else if path == "/error" {
                sendFinal(connection, "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            } else {
                let size: Int64
                switch path {
                case "/config.json": size = 2_826
                case "/e2e_tokenizer.model": size = 14_686
                case "/LICENSE": size = 1_061
                case "/model.safetensors": size = Self.modelSize
                default: size = Self.size
                }
                let response = "HTTP/1.1 200 OK\r\nContent-Length: \(size)\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { [self] error in
                    if error != nil { connection.cancel(); return }
                    sendChunk(connection, remaining: path == "/truncated" ? 65_536 : Int(size))
                })
            }
        }
    }

    private func sendFinal(_ connection: NWConnection, _ response: String) {
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func sendChunk(_ connection: NWConnection, remaining: Int) {
        guard remaining > 0 else { connection.cancel(); return }
        let count = min(65_536, remaining)
        connection.send(content: Data(repeating: 120, count: count), completion: .contentProcessed { [self] error in
            guard error == nil else { connection.cancel(); return }
            queue.asyncAfter(deadline: .now() + .milliseconds(20)) { [self] in
                sendChunk(connection, remaining: remaining - count)
            }
        })
    }
}
