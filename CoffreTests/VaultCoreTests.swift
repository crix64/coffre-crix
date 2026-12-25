// CoffreTests/VaultCoreTests.swift
import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import Coffre

private final class MemoryStore: SecretStore {
    var values: [String: Data] = [:]
    func read(_ name: String) throws -> Data? { values[name] }
    func write(_ data: Data, for name: String) throws { values[name] = data }
    func delete(_ name: String) throws { values[name] = nil }
}

final class VaultCoreTests: XCTestCase {
    private var folder: URL!
    private var now: TimeInterval = 1000

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        now = 1000
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func makeAuth(_ store: MemoryStore) -> VaultAuth { VaultAuth(store: store, iterations: 10) { self.now } }
    private func makeStore(_ name: String = "vault") throws -> VaultStore {
        try VaultStore(root: folder.appendingPathComponent(name), cipher: VaultCipher(masterKey: SymmetricKey(size: .bits256)))
    }
    private func makeFile(_ data: Data, _ name: String = "source.bin") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }
    private func assertThrows(_ expected: VaultError, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? VaultError, expected, line: line) }
    }

    // MARK: Code

    func testPBKDF2KnownVector() throws {
        // Vecteur public PBKDF2-HMAC-SHA256 (password / salt / 4096)
        let out = try KeyDerivation.pbkdf2(password: Data("password".utf8), salt: Data("salt".utf8), iterations: 4096)
        XCTAssertEqual(out.map { String(format: "%02x", $0) }.joined(), "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a")
    }

    func testRightAndWrongCode() throws {
        let auth = makeAuth(MemoryStore())
        XCTAssertFalse(try auth.exists())
        let key = try auth.create(code: "482916")
        XCTAssertTrue(try auth.exists())
        XCTAssertEqual(try auth.unlock(code: "482916"), key)
        assertThrows(.wrongCode) { _ = try auth.unlock(code: "482961") }
        XCTAssertEqual(try auth.attemptState().triesLeft, 2)
        XCTAssertEqual(try auth.unlock(code: "482916"), key)
        XCTAssertEqual(try auth.attemptState().triesLeft, 3)
    }

    func testLockoutAppliesEvenToRightCode() throws {
        let auth = makeAuth(MemoryStore())
        _ = try auth.create(code: "482916")
        for _ in 0..<3 { assertThrows(.wrongCode) { _ = try auth.unlock(code: "111112") } }
        assertThrows(.lockedOut(seconds: 30)) { _ = try auth.unlock(code: "482916") }
        now += 29
        assertThrows(.lockedOut(seconds: 1)) { _ = try auth.unlock(code: "482916") }
        now += 1
        assertThrows(.wrongCode) { _ = try auth.unlock(code: "111112") }
        XCTAssertEqual(try auth.lockoutRemaining(), 60)
        now += 60
        XCTAssertNoThrow(try auth.unlock(code: "482916"))
    }

    func testRebootDoesNotShortenLockout() throws {
        let auth = makeAuth(MemoryStore())
        _ = try auth.create(code: "482916")
        for _ in 0..<3 { _ = try? auth.unlock(code: "111112") }
        now = 5
        XCTAssertEqual(try auth.lockoutRemaining(), 25)
        now = 31
        XCTAssertEqual(try auth.lockoutRemaining(), 0)
    }

    func testChangeCodeKeepsKey() throws {
        let auth = makeAuth(MemoryStore())
        let key = try auth.create(code: "482916")
        try auth.setCode("730518", for: key)
        XCTAssertEqual(try auth.unlock(code: "730518"), key)
        assertThrows(.wrongCode) { _ = try auth.unlock(code: "482916") }
    }

    func testCodeIsUselessWithoutDeviceSecret() throws {
        // Deux iPhones, même code : les clés d'enveloppe diffèrent.
        let a = MemoryStore(), b = MemoryStore()
        _ = try makeAuth(a).create(code: "482916")
        _ = try makeAuth(b).create(code: "482916")
        XCTAssertNotEqual(a.values, b.values)
    }

    func testWeakCodes() {
        for code in ["000000", "123456", "654321", "890123", "121212", "123123", "12345", ""] { XCTAssertTrue(PasscodeRules.isWeak(code), code) }
        for code in ["482916", "730518", "112233"] { XCTAssertFalse(PasscodeRules.isWeak(code), code) }
    }

    // MARK: Fichiers

    func testRoundTripAtChunkBoundaries() throws {
        let store = try makeStore()
        let c = VaultCipher.chunkSize
        for size in [0, 1, c - 1, c, c + 1, 2 * c, 2 * c + 77] {
            let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let item = try store.add(file: makeFile(data), name: "a.pdf", thumbnail: nil)
            XCTAssertEqual(try store.data(item), data, "taille \(size)")
            let out = folder.appendingPathComponent("out")
            try store.decrypt(item, to: out)
            XCTAssertEqual(try Data(contentsOf: out), data)
        }
    }

    func testNothingReadableOnDisk() throws {
        let store = try makeStore()
        let secret = Data("MON-SECRET-TRES-VISIBLE".utf8)
        _ = try store.add(file: makeFile(secret), name: "passeport-crix.pdf", thumbnail: secret)
        let all = try FileManager.default.subpathsOfDirectory(atPath: store.root.path)
        for path in all {
            XCTAssertFalse(path.contains("passeport"))
            if let data = try? Data(contentsOf: store.root.appendingPathComponent(path)) {
                XCTAssertNil(data.range(of: secret))
                XCTAssertNil(data.range(of: Data("passeport".utf8)))
            }
        }
    }

    func testTamperingAndTruncationAreDetected() throws {
        let store = try makeStore()
        let size = VaultCipher.chunkSize * 2 + 10
        let item = try store.add(file: makeFile(Data(count: size)), name: "v.mov", thumbnail: nil)
        let url = store.url(item.id, "bin")
        let good = try Data(contentsOf: url)
        var bad = good
        bad[bad.count / 2] ^= 1
        try bad.write(to: url)
        assertThrows(.corrupted) { _ = try store.data(item) }
        // Coupe juste après le 2e bloc complet
        try good.prefix(4 + 2 * (VaultCipher.chunkSize + VaultCipher.overhead)).write(to: url)
        assertThrows(.corrupted) { _ = try store.data(item) }
        try good.write(to: url)
        XCTAssertEqual(try store.data(item).count, size)
    }

    func testListRenameDeleteAndDamage() throws {
        let store = try makeStore()
        let a = try store.add(file: makeFile(Data([1])), name: "photo.HEIC", thumbnail: Data([9]))
        let b = try store.add(file: makeFile(Data([2])), name: "film.mov", thumbnail: nil)
        XCTAssertEqual(a.kind, .photo)
        XCTAssertEqual(b.kind, .video)
        XCTAssertEqual(store.thumbnail(a), Data([9]))
        XCTAssertEqual(try store.rename(a, to: "vacances.heic").name, "vacances.heic")
        // Réouverture avec la même clé
        let again = try VaultStore(root: store.root, cipher: store.cipher)
        XCTAssertEqual(Set(try again.loadItems().items.map(\.name)), ["vacances.heic", "film.mov"])
        try Data([0]).write(to: store.url(b.id, "info"))
        let result = try store.loadItems()
        XCTAssertEqual(result.items.map(\.id), [a.id])
        XCTAssertEqual(result.damaged, 1)
        try store.delete(a)
        XCTAssertTrue(try store.loadItems().items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(a.id, "bin").path))
    }

    func testFailedAddLeavesNothing() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.add(file: folder.appendingPathComponent("absent"), name: "x", thumbnail: nil))
        XCTAssertTrue(try store.loadItems().items.isEmpty)
    }

    // MARK: Sauvegarde

    func testBackupToAnotherVault() throws {
        let store = try makeStore("a"), other = try makeStore("b")
        let big = Data(repeating: 7, count: VaultCipher.chunkSize + 5)
        let x = try store.add(file: makeFile(big), name: "film.mov", thumbnail: Data([1, 2]))
        _ = try store.add(file: makeFile(Data()), name: "vide.txt", thumbnail: nil)
        let file = folder.appendingPathComponent("s.coffre")
        try VaultBackup.export(store, password: "mot de passe long", to: file, iterations: 10)

        assertThrows(.wrongBackupPassword) { _ = try VaultBackup.restore(from: file, password: "autre", into: other) }
        XCTAssertEqual(try VaultBackup.restore(from: file, password: "mot de passe long", into: other).added, 2)
        let restored = try XCTUnwrap(try other.loadItems().items.first { $0.id == x.id })
        XCTAssertEqual(restored.name, "film.mov")
        XCTAssertEqual(try other.data(restored), big)
        XCTAssertEqual(other.thumbnail(restored), Data([1, 2]))
        let second = try VaultBackup.restore(from: file, password: "mot de passe long", into: other)
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(second.skipped, 2)
    }

    func testBadBackups() throws {
        let store = try makeStore()
        _ = try store.add(file: makeFile(Data([1, 2, 3])), name: "a.txt", thumbnail: nil)
        let file = folder.appendingPathComponent("s.coffre")
        assertThrows(.shortPassword) { try VaultBackup.export(store, password: "court", to: file, iterations: 10) }
        try VaultBackup.export(store, password: "mot de passe long", to: file, iterations: 10)
        try Data(contentsOf: file).dropLast().write(to: file)
        assertThrows(.badBackup) { _ = try VaultBackup.restore(from: file, password: "mot de passe long", into: store) }
        try Data("n'importe quoi".utf8).write(to: file)
        assertThrows(.badBackup) { _ = try VaultBackup.restore(from: file, password: "mot de passe long", into: store) }
    }
}
