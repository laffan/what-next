#if os(Linux) || os(macOS)
import XCTest
@testable import WhatNextCore

/// Two devices syncing through the real PHP server. Skipped where PHP is not installed.
final class ServerTests: XCTestCase {
    private var server: Process!
    private var directory: URL!
    private var url: URL!
    private let password = "correct horse battery"

    override func setUpWithError() throws {
        let php = ["/usr/bin/php", "/opt/homebrew/bin/php", "/usr/local/bin/php"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let php else { throw XCTSkip("PHP is not installed") }
        let root = fixtures.appendingPathComponent("../../server").standardized
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("whatnext-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = URL(string: "http://127.0.0.1:\(Int.random(in: 20000...40000))")!
        let config = directory.appendingPathComponent("config.php")
        try "<?php return ['base_url' => '\(url!)', 'data_dir' => '\(directory.path)/data'];".write(to: config, atomically: true, encoding: .utf8)
        func process(_ arguments: [String]) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: php)
            process.arguments = arguments
            process.environment = ["WHATNEXT_CONFIG": config.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            return process
        }
        let setup = process([root.appendingPathComponent("bin/whatnext").path, "password"])
        let input = Pipe()
        setup.standardInput = input
        try setup.run()
        input.fileHandleForWriting.write(Data("\(password)\n".utf8))
        try input.fileHandleForWriting.close()
        setup.waitUntilExit()
        XCTAssertEqual(setup.terminationStatus, 0)
        server = process(["-S", String(url.absoluteString.dropFirst(7)), root.appendingPathComponent("public/index.php").path])
        try server.run()
        Thread.sleep(forTimeInterval: 0.5)
    }

    override func tearDown() {
        server?.terminate()
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testTwoDevices() async throws {
        do {
            _ = try await SyncClient.signIn(url: url, password: "wrong", device: "X")
            XCTFail("Signed in with a wrong password")
        } catch let error as SyncError {
            XCTAssertEqual(error, .server(status: 401, message: "That password is not right."))
        }
        let phone = try temporaryLibrary(), mac = try temporaryLibrary()
        let phoneSync = SyncClient(library: phone), macSync = SyncClient(library: mac)
        let phoneConnection = try await SyncClient.signIn(url: url, password: password, device: "Phone")
        let macConnection = try await SyncClient.signIn(url: url, password: password, device: "Mac")

        // More than one page in each direction, written before the first sync.
        try phone.save((0..<1100).map { n in var i = Item(.todo, title: "Item \(n)"); i.position = Double(n) + 0.5; return i })
        var shared = Item(.todo, title: "Shared")
        shared.rule = RepeatRule(unit: .week, weekdays: [1])
        try phone.save([shared])
        _ = try await phoneSync.sync(phoneConnection)
        let received = try await macSync.sync(macConnection)
        XCTAssertEqual(received.changed.count, 1101)
        XCTAssertEqual(try mac.live().sorted { $0.id < $1.id }, try phone.live().sorted { $0.id < $1.id })

        // Both edit the same to-do offline: different fields merge, the later title wins, whoever syncs first.
        var onPhone = shared, onMac = shared
        onPhone.title = "Earlier"
        onPhone.deadline = Day("2027-01-31")
        try phone.save([onPhone])
        onMac.title = "Later"
        onMac.notes = "Note"
        try mac.save([onMac], now: Date().addingTimeInterval(1))
        _ = try await macSync.sync(macConnection)
        _ = try await phoneSync.sync(phoneConnection)
        _ = try await macSync.sync(macConnection)
        for library in [phone, mac] {
            let item = try XCTUnwrap(library.item(shared.id))
            XCTAssertEqual([item.title, item.notes, item.deadline?.description], ["Later", "Note", "2027-01-31"])
            XCTAssertEqual(item.rule, shared.rule)
            XCTAssertEqual(try library.pendingChanges(), [])
        }

        // Deleting reaches the other device; restoring there brings everything back.
        var deleted = try XCTUnwrap(phone.item(shared.id))
        deleted.deleted = true
        let before = try phone.save([deleted])
        _ = try await phoneSync.sync(phoneConnection)
        _ = try await macSync.sync(macConnection)
        XCTAssertNil(try mac.item(shared.id))
        _ = try phone.undo(before: before, after: [deleted])
        _ = try await phoneSync.sync(phoneConnection)
        _ = try await macSync.sync(macConnection)
        XCTAssertEqual(try mac.item(shared.id)?.title, "Later")

        // Without a server, sync fails and nothing local is lost.
        server.terminate()
        server.waitUntilExit()
        let connectionWasDropped = await { do { _ = try await phoneSync.sync(phoneConnection); return false } catch { return true } }()
        XCTAssertTrue(connectionWasDropped)
        XCTAssertEqual(try phone.live().count, 1101)
    }

    func testMovingToAnEmptyServer() async throws {
        let library = try temporaryLibrary()
        try library.save([Item(.todo, title: "Kept")])
        // As if this device had synced with some other server before.
        try library.merge(sent: library.pendingChanges(), incoming: [], position: .init(epoch: "other", cursor: 42))
        XCTAssertEqual(try library.pendingChanges(), [])
        let connection = try await SyncClient.signIn(url: url, password: password, device: "Phone")
        _ = try await SyncClient(library: library).sync(connection)
        let fresh = try temporaryLibrary()
        _ = try await SyncClient(library: fresh).sync(connection)
        XCTAssertEqual(try fresh.live().map(\.title), ["Kept"])
    }

    func testDisconnectedDevice() async throws {
        let library = try temporaryLibrary()
        let connection = try await SyncClient.signIn(url: url, password: password, device: "Phone")
        let client = SyncClient(library: library)
        await client.signOut(connection)
        do {
            _ = try await client.sync(connection)
            XCTFail("Synced after signing out")
        } catch let error as SyncError {
            XCTAssertEqual(error, .signedOut)
        }
    }
}
#endif
