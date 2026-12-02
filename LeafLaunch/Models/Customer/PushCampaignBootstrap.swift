//
//  PushCampaignBootstrap.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Foundation

nonisolated struct PushCampaignBootstrap: Codable, Equatable, Sendable {

    private enum CodingKeys: String, CodingKey {

        case available
        case storeTopic = "store_topic"

    }

    let available: Bool
    let storeTopic: String?

}
