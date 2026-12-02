//
//  MarketingPushService.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import Combine
import UserNotifications

@MainActor
final class MarketingPushService: ObservableObject, Loggable {

    let loggerName = "MARKETING_PUSH_SERVICE"
    let loggerEmoji = "🔔"

    @Published private(set) var preferences = MarketingPushState.Preferences()
    @Published private(set) var canOfferOptIn = false
    @Published private(set) var authorization: UNAuthorizationStatus?
    @Published private(set) var isPending = false

    private let storage: MarketingPushStorage?
    private let topicSync: MarketingPushTopicSync?
    private let receipts: MarketingPushReceiptQueue?
    private var hasLoadedPreferences = false
    private var preferencesNeedSave = false
    private var deferredCatalog: MarketingPushState.Catalog?
    private var hasEnteredStore = false
    private var hasConnectedAppDelegate = false
    private var shouldRequestPermission = false
    private var authorizationTask: Task<Void, Never>?

    var expectsAPNsToken: Bool {
        self.topicSync?.expectsAPNsToken == true
    }

    private var hasEnabledLocations: Bool {
        self.preferences.masterEnabled && !self.preferences.enabledLocations.isEmpty
    }

    private var desiredTopics: Set<String>? {

        guard self.hasLoadedPreferences else { return nil }
        guard self.hasEnabledLocations, let storeTopic = self.preferences.catalog?.storeTopic else { return [] }
        guard let authorization, !self.preferencesNeedSave else { return nil }

        guard Self.isAuthorized(authorization) else { return [] }

        return Set(self.preferences.enabledLocations.map(\.topic) + [storeTopic])

    }

    init(apiService: APIServiceProtocol, isLocal: Bool = false) {

        let scope = "marketing-push.\(BusinessConfig.businessId.lowercased()).\(BusinessConfig.appKey.lowercased())"
        let storage = isLocal ? nil : MarketingPushStorage(scope: scope)
        self.storage = storage
        self.topicSync = storage.map { MarketingPushTopicSync(storage: $0) }
        self.receipts = storage.map { MarketingPushReceiptQueue(apiService: apiService, storage: $0) }
        self.topicSync?.pendingDidChange = { [weak self] in self?.updatePending() }

        loadPreferences()

    }

    isolated deinit {
        self.authorizationTask?.cancel()
    }

    func updateCatalog(from bootstrap: CustomerBootstrap) {

        guard let catalog = MarketingPushState.Catalog(bootstrap: bootstrap) else { return }

        self.deferredCatalog = catalog
        applyDeferredCatalog()
        syncTopics()
        refresh()

    }

    func enterStore() {

        self.hasEnteredStore = true
        updateOffer()

    }

    func claimOptInOffer() -> Bool {

        guard self.canOfferOptIn else { return false }

        self.preferences.hasOfferedOptIn = true
        self.preferencesNeedSave = true
        savePreferences()
        updateOffer()

        return true

    }

    func setMasterEnabled(_ enabled: Bool) {

        guard loadPreferences(),
              !enabled || self.preferences.catalog?.isAvailable == true else { return }

        self.preferences.masterEnabled = enabled
        self.preferences.hasOfferedOptIn = true
        self.shouldRequestPermission = enabled
        self.preferencesNeedSave = true
        savePreferences()
        updateOffer()

        if !enabled {
            self.topicSync?.unregisterFromAPNs()
        }

        syncTopics()
        refresh()

    }

    func setLocationEnabled(_ enabled: Bool, id: String) {

        guard self.preferences.catalog?.locations.contains(where: { $0.id == id }) == true else { return }

        if enabled {
            self.preferences.mutedLocationIds.remove(id)
        } else {
            self.preferences.mutedLocationIds.insert(id)
        }

        self.shouldRequestPermission = enabled && self.preferences.masterEnabled
        self.preferencesNeedSave = true
        savePreferences()
        syncTopics()
        refresh()

    }

    func refresh() {

        self.receipts?.flush()

        guard loadPreferences() else { return }

        applyDeferredCatalog()
        savePreferences()
        updateOffer()

        guard self.storage != nil else {

            self.authorization = self.preferences.masterEnabled ? .authorized : .notDetermined
            return

        }

        guard self.authorizationTask == nil else { return }

        self.authorizationTask = Task { [weak self] in

            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard !Task.isCancelled, let self else { return }

            let shouldRequest = self.shouldRequestPermission && self.hasEnabledLocations
            self.shouldRequestPermission = false

            if shouldRequest && settings.authorizationStatus == .notDetermined {

                do {

                    _ = try await center.requestAuthorization(options: [.alert, .badge, .sound])

                } catch {

                    guard !Task.isCancelled else { return }
                    self.logError(title: "Marketing Notification Permission", message: error.getMessageForError())

                }

                let updated = await center.notificationSettings()
                guard !Task.isCancelled else { return }
                self.authorization = updated.authorizationStatus

            } else {
                self.authorization = settings.authorizationStatus
            }

            self.authorizationTask = nil
            syncTopics()

            if self.shouldRequestPermission {
                refresh()
            }

        }

    }

    func connectToAppDelegate() {

        self.hasConnectedAppDelegate = true
        syncTopics()

    }

    func receiveAPNSToken(_ token: Data) {
        self.topicSync?.receiveAPNSToken(token)
    }

    func receiveMessagingToken(_ token: String?) {
        self.topicSync?.receiveMessagingToken(token)
    }

    func registrationFailed() {
        self.topicSync?.registrationFailed()
    }

    func allowsLocally(_ payload: MarketingPushPayload) -> Bool {

        guard payload.isCurrent(),
              payload.storeId == BusinessConfig.businessId.lowercased(),
              payload.appKey == BusinessConfig.appKey.lowercased(),
              self.hasEnabledLocations,
              !self.preferencesNeedSave else { return false }

        return payload.audience == .allLocations || !enabledLocations(for: payload).isEmpty

    }

    func hasCurrentOSAuthorization() async -> Bool {

        guard self.storage != nil else { return false }

        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return Self.isAuthorized(settings.authorizationStatus)

    }

    private static func isAuthorized(_ authorization: UNAuthorizationStatus) -> Bool {

        switch authorization {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }

    }

    func enabledLocations(for payload: MarketingPushPayload) -> [MarketingPushState.Location] {
        self.preferences.enabledLocations.filter {
            payload.audience == .allLocations || payload.locationIds.contains($0.id)
        }
    }

    func recordTap(_ payload: MarketingPushPayload) {
        self.receipts?.enqueue(payload)
    }

    private func syncTopics() {

        guard self.hasConnectedAppDelegate else { return }
        self.topicSync?.updateDesiredTopics(self.desiredTopics)

    }

    private func updatePending() {
        let pending = !self.hasLoadedPreferences || self.preferencesNeedSave || self.topicSync?.isPending == true
        if self.isPending != pending {
            self.isPending = pending
        }
    }

    private func updateOffer() {
        let shouldOffer = self.hasEnteredStore && self.preferences.catalog?.isAvailable == true && !self.preferences.hasOfferedOptIn
        if self.canOfferOptIn != shouldOffer {
            self.canOfferOptIn = shouldOffer
        }
    }

    private func applyDeferredCatalog() {

        guard self.hasLoadedPreferences, let catalog = self.deferredCatalog else { return }

        self.deferredCatalog = nil

        if self.preferences.catalog != catalog {

            self.preferences.catalog = catalog
            self.preferencesNeedSave = true
            savePreferences()

        }

    }

    @discardableResult
    private func loadPreferences() -> Bool {

        guard !self.hasLoadedPreferences else { return true }

        do {

            self.preferences = try self.storage?.loadPreferences() ?? .init()
            self.hasLoadedPreferences = true

        } catch {

            self.hasLoadedPreferences = false

        }

        updatePending()
        return self.hasLoadedPreferences

    }

    private func savePreferences() {

        guard self.preferencesNeedSave else { return }

        do {

            try self.storage?.savePreferences(self.preferences)
            self.preferencesNeedSave = false

        } catch {

            self.preferencesNeedSave = true

        }

        updatePending()

    }

}
