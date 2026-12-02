//
//  PushNotificationServiceProtocol.swift
//  LeafLaunch
//
//  Created by Sako Hovaguimian on 7/13/24.
//

import UserNotifications
import Combine
import UIKit

protocol PushNotificationServiceProtocol: AnyObject, Loggable {

    func parsePushNotification(_ pushNotification: UNNotification?,
                               isTapped: Bool)

    func parseRemoteNotification(_ pushNotification: UNNotification,
                                 isTapped: Bool)

    func campaignPresentation(for notification: UNNotification) async -> UNNotificationPresentationOptions
    func handleCampaignTap(_ notification: UNNotification) async

    func setup(navigationService: NavigationService)

}
