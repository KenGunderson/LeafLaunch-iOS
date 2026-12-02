//
//  PushNotificationService.swift
//  LeafLaunch
//
//  Created by Sako Hovaguimian on 7/13/24.
//

import Combine
@preconcurrency import UserNotifications
import UIKit

final class PushNotificationService: NSObject, UNUserNotificationCenterDelegate, PushNotificationServiceProtocol {

    internal let loggerName: String = "PUSH_NOTIFICATIONS_SERVICE"
    internal let loggerEmoji: String = "🔔"

    private let marketingPushService: MarketingPushService
    private let storeSessionService: StoreSessionServiceProtocol
    private let tabBarNavigationService: TabBarNavigationService
    private let apiService: APIServiceProtocol

    private weak var navigationService: NavigationService?
    private var campaignSubscriptions: Set<AnyCancellable> = []
    private var pendingTaps: [MarketingPushPayload] = []
    private var pendingDestination: MarketingPushPayload?
    private var campaignNavigationTask: Task<Void, Never>?
    private var presentedCampaigns: [String: Date] = [:]
    private var openedCampaigns: [String: Date] = [:]

    init(marketingPushService: MarketingPushService,
         storeSessionService: StoreSessionServiceProtocol,
         tabBarNavigationService: TabBarNavigationService,
         apiService: APIServiceProtocol) {

        self.marketingPushService = marketingPushService
        self.storeSessionService = storeSessionService
        self.tabBarNavigationService = tabBarNavigationService
        self.apiService = apiService
        super.init()

        self.logInit()

    }

    isolated deinit {

        self.campaignNavigationTask?.cancel()
        self.logDeinit()

    }

    func setup(navigationService: NavigationService) {

        self.navigationService = navigationService
        guard self.campaignSubscriptions.isEmpty else { return }

        self.marketingPushService.$preferences
            .map(\.catalog)
            .removeDuplicates()
            .receiveOnMain()
            .sink { [weak self] _ in self?.processCampaignTaps() }
            .store(in: &self.campaignSubscriptions)

        self.storeSessionService.statePublisher
            .receiveOnMain()
            .sink { [weak self] _ in self?.processCampaignTaps() }
            .store(in: &self.campaignSubscriptions)

    }

    func campaignPresentation(for notification: UNNotification) async -> UNNotificationPresentationOptions {

        guard let payload = campaignPayload(from: notification),
              self.marketingPushService.allowsLocally(payload),
              await self.marketingPushService.hasCurrentOSAuthorization(),
              !Task.isCancelled,
              self.marketingPushService.allowsLocally(payload) else { return [] }

        let now = Date.now
        self.presentedCampaigns = self.presentedCampaigns.filter { $0.value > now }
        guard self.presentedCampaigns[payload.campaignId] == nil else { return [] }

        self.presentedCampaigns[payload.campaignId] = payload.expiresAt

        return [.banner, .list, .sound]

    }

    func handleCampaignTap(_ notification: UNNotification) async {

        guard let payload = campaignPayload(from: notification),
              payload.isCurrent(),
              await self.marketingPushService.hasCurrentOSAuthorization(),
              !Task.isCancelled else { return }

        self.pendingTaps.append(payload)
        self.marketingPushService.refresh()
        processCampaignTaps()

    }

    private func campaignPayload(from notification: UNNotification) -> MarketingPushPayload? {

        guard notification.request.trigger is UNPushNotificationTrigger else { return nil }

        return MarketingPushPayload(data: notification.request.content.userInfo)

    }

    private func processCampaignTaps() {

        guard self.marketingPushService.preferences.catalog != nil else { return }

        let now = Date.now
        self.openedCampaigns = self.openedCampaigns.filter { $0.value > now }

        for payload in self.pendingTaps
        where self.marketingPushService.allowsLocally(payload) && self.openedCampaigns[payload.campaignId] == nil {

            self.openedCampaigns[payload.campaignId] = payload.expiresAt
            self.marketingPushService.recordTap(payload)
            self.pendingDestination = payload
            self.campaignNavigationTask?.cancel()

        }

        self.pendingTaps.removeAll()
        navigatePendingCampaign()

    }

    private func navigatePendingCampaign() {

        guard self.navigationService != nil,
              self.storeSessionService.state == .store,
              let payload = self.pendingDestination,
              let activeLocationId = self.storeSessionService.locationDetails?.location.id else { return }

        self.pendingDestination = nil
        guard self.marketingPushService.allowsLocally(payload) else { return }

        let isTargetLocation = self.marketingPushService.enabledLocations(for: payload)
            .contains { $0.id == activeLocationId.lowercased() }
        let apiService = self.apiService

        self.campaignNavigationTask = Task { @MainActor [weak self] in

            defer {

                if !Task.isCancelled {
                    self?.campaignNavigationTask = nil
                }

            }

            guard await self?.marketingPushService.hasCurrentOSAuthorization() == true,
                  !Task.isCancelled else { return }

            var action: CampaignDestination?

            if isTargetLocation, let destination = payload.destination {

                do {

                    action = try await CampaignDestination.resolve(
                        destination,
                        storeId: payload.storeId,
                        locationId: activeLocationId,
                        apiService: apiService
                    )

                } catch {

                    guard !Task.isCancelled else { return }
                    action = nil

                }

            }

            guard !Task.isCancelled,
                  let self,
                  self.marketingPushService.allowsLocally(payload),
                  self.storeSessionService.state == .store,
                  let currentLocationId = self.storeSessionService.locationDetails?.location.id else { return }

            let canOpenDestination = currentLocationId == activeLocationId
                && self.marketingPushService.enabledLocations(for: payload).contains { $0.id == currentLocationId.lowercased() }
            navigateToStore(action: canOpenDestination ? action : nil)

        }

    }

    private func navigateToStore(action: CampaignDestination?) {

        self.navigationService?.dismissFullScreenCover()
        let navigation = self.tabBarNavigationService.tab1NavigationService
        self.tabBarNavigationService.currentNavigationService().dismissFullScreenCover()
        self.tabBarNavigationService.select(.tab1)
        navigation.dismissFullScreenCover()
        navigation.dismissSheet()
        navigation.popToRoot()

        switch action {
        case .route(let route):

            navigation.push(.customer(route))

        case .website(let url):

            UIApplication.shared.open(url)

        case nil: break
        }

    }

    func parsePushNotification(_ pushNotification: UNNotification?,
                               isTapped: Bool) {

        guard let pushNotification else { return }

        guard pushNotification.request.trigger is UNPushNotificationTrigger else { return }

        parseRemoteNotification(
            pushNotification,
            isTapped: isTapped
        )

    }

    func parseRemoteNotification(_ pushNotification: UNNotification,
                                 isTapped: Bool) {

        let data = pushNotification.request.content.userInfo
        guard !MarketingPushPayload.isCampaign(data), let push = notification(from: data) else { return }

        self.log(message: "Did parse remote push notification \(push)")

        if isTapped {
            self.handleRemoteNotificationTapped(push)
        }
        else {
            self.handleRemoteNotificationReceived(push)
        }

    }

    private func notification(from payload: [AnyHashable: Any],
                              delivery: PushNotification.Delivery? = nil) -> PushNotification? {

        var type: PushNotification.PushNotificationType = .generic

        if let typeString = payload["type"] as? String,
           let notificationType = PushNotification.PushNotificationType(rawValue: typeString) {
            type = notificationType
        }

        var alert: [String: Any]?

        if let aps = payload["aps"] as? [String: Any] {

            if let _alert = aps["alert"] as? [String: Any] {
                alert = _alert
            } else if let _alert = aps["alert"] as? String {
                alert = ["body": _alert]
            }

        }

        var info = payload
        info["aps"] = nil
        info["title"] = nil
        info["body"] = nil

        var notification = PushNotification(
            type: type,
            alert: alert,
            info: info
        )

        if let delivery = delivery {
            notification.delivery = delivery
        }

        return notification

    }

    private func handleRemoteNotificationReceived(_ notification: PushNotification) {

        self.log(message: "remote push received: \(notification.type.rawValue)")
        self.handleNavigationForRemoteNotification(notification)

    }

    private func handleRemoteNotificationTapped(_ notification: PushNotification) {

        self.log(message: "remote push tapped: \(notification.type.rawValue)")
        self.handleNavigationForRemoteNotification(notification)

    }

    private func handleNavigationForRemoteNotification(_ notification: PushNotification) {

        switch notification.type {
        case .test:

            print("TEST PUSH")

        case .generic:

            print("THIS IS A GENERIC PUSH")
        }

    }

}
