//
//  CampaignDestination.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Foundation

nonisolated enum CampaignDestination: Sendable {

    case route(Route.CustomerRoute)
    case website(URL)

    static func resolve(_ destination: MarketingPushPayload.Destination,
                        storeId: String,
                        locationId: String,
                        apiService: APIServiceProtocol) async throws -> Self? {

        switch destination {
        case .product(let id):

            guard let product = try await apiService.getCampaignProduct(
                locationId: locationId,
                storeProductId: id
            ) else { return nil }

            return .route(.product(locationId: locationId, productId: product.id))

        case .promotion(let id):

            let promotion = try await apiService.getCampaignPromotion(locationId: locationId, promotionId: id)
            guard promotion.id.lowercased() == id, promotion.storeId.lowercased() == storeId else { return nil }

            return action(for: promotion, locationId: locationId)

        case .event(let id):

            let event = try await apiService.getCampaignEvent(locationId: locationId, eventId: id)
            guard event.id.lowercased() == id, event.storeId.lowercased() == storeId else { return nil }

            return .route(.event(locationId: locationId, event: event))

        }

    }

    private static func action(for promotion: Promotion, locationId: String) -> Self? {

        switch promotion.kind {
        case .general:

            return nil

        case .sale, .newProduct:

            guard !promotion.linkedProducts.isEmpty else { return nil }

            if promotion.linkedProducts.count == 1 {

                guard let listing = promotion.linkedProducts.first?.locationProductListingId else { return nil }
                return .route(.product(locationId: locationId, productId: listing))

            }

            return .route(.promotionProducts(
                locationId: locationId,
                promotionId: promotion.id,
                title: promotion.title,
                products: promotion.linkedProducts
            ))

        case .link:

            guard let address = promotion.url,
                  let components = URLComponents(string: address),
                  components.scheme?.lowercased() == "https",
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil,
                  let url = components.url else { return nil }

            return .website(url)

        }

    }

}
