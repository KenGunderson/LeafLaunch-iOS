//
//  MarketingPushState.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Foundation

nonisolated struct MarketingPushState {

    struct Location: Codable, Identifiable, Equatable {

        let id: String
        let name: String
        let topic: String

    }

    struct Catalog: Codable, Equatable {

        let storeTopic: String?
        let locations: [Location]

        var isAvailable: Bool { self.storeTopic != nil }

        init?(bootstrap: CustomerBootstrap) {

            if bootstrap.state != .available || bootstrap.pushCampaigns?.available == false {

                self.storeTopic = nil
                self.locations = []
                return

            }

            guard let storeTopic = bootstrap.pushCampaigns?.storeTopic,
                  Self.isValidTopic(storeTopic) else { return nil }

            var locations: [Location] = []

            for location in bootstrap.locations {

                let hasTimezone = Self.hasContent(location.timezone)
                let hasCurrency = Self.hasContent(location.currencyCode)

                if !hasTimezone || !hasCurrency {

                    guard location.pushTopic == nil else { return nil }
                    continue

                }

                guard let id = MarketingPushPayload.canonicalID(location.id),
                      let topic = location.pushTopic,
                      Self.isValidTopic(topic) else { return nil }
                locations.append(.init(
                    id: id,
                    name: location.name,
                    topic: topic
                ))

            }

            guard (1...1_999).contains(locations.count),
                  Set(locations.map(\.id)).count == locations.count,
                  Set(locations.map(\.topic) + [storeTopic]).count == locations.count + 1 else { return nil }

            self.storeTopic = storeTopic
            self.locations = locations

        }

        private static func hasContent(_ value: String?) -> Bool {
            value?.isEmpty == false
        }

        private static func isValidTopic(_ value: String) -> Bool {
            value.range(of: #"\A[a-zA-Z0-9_.~%\-]{1,900}\z"#, options: .regularExpression) != nil
        }

    }

    struct Receipt: Codable, Equatable, Sendable {

        let campaignId: String
        let storeId: String
        let openReceipt: String

    }

    struct Preferences: Codable, Equatable {

        var catalog: Catalog?
        var hasOfferedOptIn = false
        var masterEnabled = false
        var mutedLocationIds: Set<String> = []

        var enabledLocations: [Location] {
            (self.catalog?.locations ?? []).filter { !self.mutedLocationIds.contains($0.id) }
        }

    }

    struct Journal: Codable, Equatable {

        var appliedTopics: Set<String> = []
        var topicsToVerify: Set<String> = []
        var topicsInDoubt: Set<String> = []
        var lastMessagingToken: String?
        var apnsToken: Data?

    }

}
