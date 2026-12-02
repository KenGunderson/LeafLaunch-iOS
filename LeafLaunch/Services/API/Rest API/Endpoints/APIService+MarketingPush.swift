//
//  APIService+MarketingPush.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Foundation

extension APIService {

    nonisolated private struct MarketingPushOpenResponse: Decodable {

        let recorded: Bool

    }

    @concurrent
    func recordMarketingPushOpen(_ receipt: MarketingPushState.Receipt, installationNonce: String) async throws {

        let data = try await buildRequest(
            method: .post,
            apiPath: .init(path: .customerPublic("push-campaigns/\(receipt.campaignId)/opened")),
            parameters: [
                "store_id": receipt.storeId,
                "installation_nonce": installationNonce,
                "open_receipt": receipt.openReceipt
            ],
            headers: ["x-app-key": await BusinessConfig.appKey],
            requiresAuthentication: false,
            logsBody: false
        )
        let response: MarketingPushOpenResponse = try await parseData(data: data)
        try Task.checkCancellation()

        guard response.recorded else { throw APIError.decodingError }

    }

    @concurrent
    func getCampaignProduct(locationId: String, storeProductId: String) async throws -> Product? {

        let data = try await buildRequest(
            method: .get,
            apiPath: .init(path: .customerPublic("locations/\(locationId)/products")),
            queryParameters: [
                "store_id": await BusinessConfig.businessId,
                "store_product_id": storeProductId,
                "limit": "10"
            ],
            headers: await customerHeaders(),
            requiresAuthentication: false
        )
        let page: CustomerPage<Product> = try await parseData(data: data)
        try Task.checkCancellation()

        return page.data.first {
            $0.storeLocationId.lowercased() == locationId.lowercased()
                && $0.storeProductId.lowercased() == storeProductId
        }

    }

    @concurrent
    func getCampaignPromotion(locationId: String, promotionId: String) async throws -> Promotion {

        let data = try await buildRequest(
            method: .get,
            apiPath: .init(path: .customerPublic("locations/\(locationId)/promotions/\(promotionId)")),
            queryParameters: ["store_id": await BusinessConfig.businessId],
            headers: await customerHeaders(),
            requiresAuthentication: false
        )
        let promotion: Promotion = try await parseData(data: data)
        try Task.checkCancellation()

        return promotion

    }

    @concurrent
    func getCampaignEvent(locationId: String, eventId: String) async throws -> StoreEvent {

        let data = try await buildRequest(
            method: .get,
            apiPath: .init(path: .customerPublic("locations/\(locationId)/events/\(eventId)")),
            queryParameters: ["store_id": await BusinessConfig.businessId],
            headers: await customerHeaders(),
            requiresAuthentication: false
        )
        let event: StoreEvent = try await parseData(data: data)
        try Task.checkCancellation()

        return event

    }

}
