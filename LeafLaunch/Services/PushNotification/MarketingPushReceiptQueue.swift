//
//  MarketingPushReceiptQueue.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Foundation

@MainActor
final class MarketingPushReceiptQueue {

    private let apiService: APIServiceProtocol
    private let storage: MarketingPushStorage
    private var pending: [MarketingPushState.Receipt] = []
    private var hasLoaded = false
    private var needsSave = false
    private var task: Task<Void, Never>?

    init(apiService: APIServiceProtocol, storage: MarketingPushStorage) {

        self.apiService = apiService
        self.storage = storage

    }

    isolated deinit {
        self.task?.cancel()
    }

    func enqueue(_ payload: MarketingPushPayload) {

        guard !self.pending.contains(where: { $0.campaignId == payload.campaignId }) else { return }

        self.pending.append(.init(
            campaignId: payload.campaignId,
            storeId: payload.storeId,
            openReceipt: payload.receipt
        ))
        self.needsSave = true
        try? restoreAndSave()
        flush()

    }

    func flush() {

        guard self.task == nil,
              !self.hasLoaded || self.needsSave || !self.pending.isEmpty else { return }

        let policy = APIRetryPolicy.default

        self.task = Task { [weak self] in

            defer {

                if !Task.isCancelled {
                    self?.task = nil
                }

            }

            var failures = 0

            while !Task.isCancelled {

                do {

                    guard let receipt = try self?.next(), let apiService = self?.apiService else { return }

                    try await apiService.recordMarketingPushOpen(receipt.entry, installationNonce: receipt.nonce)
                    guard !Task.isCancelled else { return }

                    self?.finishFirst()
                    failures = 0

                } catch {

                    guard !Task.isCancelled else { return }

                    if case APIError.serverError(let statusCode, _) = error,
                       (400..<500).contains(statusCode), statusCode != 408, statusCode != 426, statusCode != 429 {

                        self?.finishFirst()
                        failures = 0
                        continue

                    }

                    failures += 1
                    guard failures < policy.maxAttempts else { return }
                    try? await Task.sleep(for: .seconds(policy.delay(for: failures)))

                }

            }

        }

    }

    private func next() throws -> (entry: MarketingPushState.Receipt, nonce: String)? {

        try restoreAndSave()
        guard let receipt = self.pending.first else { return nil }

        return (receipt, try self.storage.installationNonce())

    }

    private func finishFirst() {

        self.pending.removeFirst()
        self.needsSave = true
        try? restoreAndSave()

    }

    private func restoreAndSave() throws {

        if !self.hasLoaded {

            let persisted = try self.storage.loadReceipts()
            let existingIds = Set(persisted.map(\.campaignId))
            self.pending = persisted + self.pending.filter { !existingIds.contains($0.campaignId) }
            self.hasLoaded = true

        }

        if self.needsSave {

            try self.storage.saveReceipts(self.pending)
            self.needsSave = false

        }

    }

}
