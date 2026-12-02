//
//  MarketingPushStorage.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import CryptoKit
import Foundation
import Security

@MainActor
struct MarketingPushStorage {

    private let scope: String
    private let defaults = UserDefaults.standard

    init(scope: String) {
        self.scope = scope
    }

    func loadPreferences() throws -> MarketingPushState.Preferences {

        let directory = try directory()
        let key = try installationKey(in: directory)

        // A restored defaults value can only be read by the original installation.
        guard let storedPreferences = self.defaults.data(forKey: self.scope),
              let sealed = try? AES.GCM.SealedBox(combined: storedPreferences),
              let data = try? AES.GCM.open(sealed, using: key) else { return .init() }

        return try JSONDecoder().decode(MarketingPushState.Preferences.self, from: data)

    }

    func savePreferences(_ preferences: MarketingPushState.Preferences) throws {

        let key = try installationKey(in: directory())
        let data = try JSONEncoder().encode(preferences)
        let encrypted = try AES.GCM.seal(data, using: key)

        guard let combined = encrypted.combined else { throw CocoaError(.fileWriteUnknown) }
        self.defaults.set(combined, forKey: self.scope)

    }

    func loadJournal() throws -> MarketingPushState.Journal {
        try read("campaign-journal", defaultValue: .init())
    }

    func saveJournal(_ journal: MarketingPushState.Journal) throws {
        try write(journal, fileName: "campaign-journal")
    }

    func loadReceipts() throws -> [MarketingPushState.Receipt] {
        try read("pending-receipts", defaultValue: [])
    }

    func saveReceipts(_ receipts: [MarketingPushState.Receipt]) throws {
        try write(receipts, fileName: "pending-receipts")
    }

    func installationNonce() throws -> String {

        let url = try directory().appendingPathComponent("installation-nonce")
        let bytes = try installationBytes(at: url)

        return MarketingPushPayload.base64URL(bytes)

    }

    private func installationKey(in directory: URL) throws -> SymmetricKey {

        let bytes = try installationBytes(at: directory.appendingPathComponent("installation-key"))
        return SymmetricKey(data: bytes)

    }

    private func installationBytes(at url: URL) throws -> Data {

        if FileManager.default.fileExists(atPath: url.path) {

            let bytes = try Data(contentsOf: url)
            guard bytes.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
            return bytes

        }

        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in

            guard let address = buffer.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)

        }
        guard status == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }

        try write(bytes, to: url)

        return bytes

    }

    private func read<Value: Decodable>(_ fileName: String, defaultValue: Value) throws -> Value {

        let url = try directory().appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return defaultValue }
        let data = try Data(contentsOf: url)

        return try JSONDecoder().decode(Value.self, from: data)

    }

    private func write(_ value: some Encodable, fileName: String) throws {

        let data = try JSONEncoder().encode(value)
        let url = try directory().appendingPathComponent(fileName)
        try write(data, to: url)

    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func directory() throws -> URL {

        var directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent(self.scope, isDirectory: true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)

        return directory

    }

}
