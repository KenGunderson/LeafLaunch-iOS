//
//  MarketingPushPayload.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Foundation

nonisolated struct MarketingPushPayload: Sendable {

    enum Audience: String, Sendable {

        case allLocations = "ALL_LOCATIONS"
        case selectedLocations = "SELECTED_LOCATIONS"

    }

    enum Destination: Sendable {

        case product(String)
        case promotion(String)
        case event(String)

    }

    let campaignId: String
    let storeId: String
    let appKey: String
    let audience: Audience
    let locationIds: Set<String>
    let sentAt: Date
    let expiresAt: Date
    let destination: Destination?
    let receipt: String

    static func isCampaign(_ data: [AnyHashable: Any]) -> Bool {
        [
            "leaflaunch_push_version", "campaign_id", "open_receipt", "audience_mode",
            "sent_at_ms", "expires_at_ms", "deep_link_type", "target_id", "destination_type", "destination_id"
        ].contains { data[$0] != nil }
    }

    init?(data: [AnyHashable: Any]) {

        guard data["leaflaunch_push_version"] as? String == "2",
              let campaignId = Self.canonicalID(data["campaign_id"]),
              let storeId = Self.canonicalID(data["store_id"]),
              let appKey = Self.canonicalID(data["app_key"]),
              let audienceMode = data["audience_mode"] as? String,
              let audience = Audience(rawValue: audienceMode),
              let locationIDsJSON = data["location_ids"] as? String,
              let locations = try? JSONDecoder().decode([String].self, from: Data(locationIDsJSON.utf8)),
              let sent = Self.milliseconds(data["sent_at_ms"]),
              let expires = Self.milliseconds(data["expires_at_ms"]),
              expires > sent, expires - sent <= 3_600_000,
              let receipt = data["open_receipt"] as? String,
              Self.isOpaqueNonce(receipt),
              let aps = data["aps"] as? [String: Any],
              let alert = aps["alert"] as? [String: Any],
              let title = alert["title"] as? String, !title.isEmpty,
              let body = alert["body"] as? String, !body.isEmpty else { return nil }

        let locationIds = Set(locations.compactMap { Self.canonicalID($0) })
        guard locationIds.count == locations.count else { return nil }

        switch audience {
        case .allLocations:

            guard locationIds.isEmpty else { return nil }

        case .selectedLocations:

            guard (1...5).contains(locationIds.count) else { return nil }
        }

        let destination: Destination?

        if data["deep_link_type"] != nil || data["target_id"] != nil {

            guard let type = data["deep_link_type"] as? String,
                  let targetId = Self.canonicalID(data["target_id"]) else { return nil }

            switch type {
            case "product": destination = .product(targetId)
            case "promotion": destination = .promotion(targetId)
            case "event": destination = .event(targetId)
            default: return nil
            }

        } else {
            destination = nil
        }

        self.campaignId = campaignId
        self.storeId = storeId
        self.appKey = appKey
        self.audience = audience
        self.locationIds = locationIds
        self.sentAt = Date(timeIntervalSince1970: Double(sent) / 1_000)
        self.expiresAt = Date(timeIntervalSince1970: Double(expires) / 1_000)
        self.destination = destination
        self.receipt = receipt

    }

    func isCurrent(at date: Date = .now) -> Bool {
        self.sentAt <= date.addingTimeInterval(60) && date < self.expiresAt
    }

    static func canonicalID(_ value: Any?) -> String? {

        guard let value = value as? String, value.utf8.count == 36 else { return nil }
        return UUID(uuidString: value)?.uuidString.lowercased()

    }

    static func isOpaqueNonce(_ value: String) -> Bool {

        guard value.utf8.count == 43,
              let bytes = Data(base64Encoded: value.replacingOccurrences(of: "-", with: "+")
                  .replacingOccurrences(of: "_", with: "/") + "="),
              bytes.count == 32 else { return false }
        return base64URL(bytes) == value

    }

    static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func milliseconds(_ value: Any?) -> Int64? {

        guard let value = value as? String,
              !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int64(value)

    }

}
