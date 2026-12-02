//
//  MarketingNotificationSettingsSection.swift
//  LeafLaunch
//
//  Created by KC Gunderson on 12/1/26.
//

import SwiftUI
import UIKit
import UserNotifications

struct MarketingNotificationSettingsSection: GPView {

    @Environment(\.style) private var style
    @Environment(\.openURL) private var openURL

    @ObservedObject var service: MarketingPushService

    var body: some View {

        LLSection(
            title: String(localized: "Marketing Notifications"),
            headingSpacing: LLSpacing.metadata,
            contentSpacing: LLSpacing.none
        ) {

            LLAppCardView(cornerRadius: .medium) {
                content()
            }

        }

    }

    @ContentBuilder
    private func content() -> some View {

        VStack(
            alignment: .leading,
            spacing: self.style.spacing(LLSpacing.listRow)
        ) {

            masterSwitch()
            locationSwitches()
            status()

        }
        .runeFont(with: .BODY_2)
        .runeTextColor(.body)
        .runePadding(.vertical, LLSpacing.groupedContent)

    }

    @ContentBuilder
    private func masterSwitch() -> some View {

        Toggle(
            "Marketing notifications",
            isOn: Binding(
                get: { self.service.preferences.masterEnabled },
                set: { self.service.setMasterEnabled($0) }
            )
        )
        .toggleStyle(.switch)
        .disabled(self.service.preferences.catalog?.isAvailable != true && !self.service.preferences.masterEnabled)

    }

    @ContentBuilder
    private func locationSwitches() -> some View {

        if let locations = self.service.preferences.catalog?.locations {

            let canShowLocationChoices = locations.count > 1 || self.service.preferences.enabledLocations.isEmpty

            if canShowLocationChoices {

                ForEach(locations) { location in
                    locationSwitch(location)
                }

            }

        }

    }

    @ContentBuilder
    private func locationSwitch(_ location: MarketingPushState.Location) -> some View {

        LLDivider()
        Toggle(
            isOn: Binding(
                get: { !self.service.preferences.mutedLocationIds.contains(location.id) },
                set: { self.service.setLocationEnabled($0, id: location.id) }
            )
        ) {

            Text(location.name)

        }
        .toggleStyle(.switch)
        .disabled(!self.service.preferences.masterEnabled)

    }

    @ContentBuilder
    private func status() -> some View {

        if self.service.preferences.catalog?.isAvailable != true {
            Text("Marketing notifications are currently unavailable for this Store.")
        }

        if self.service.isPending {

            Text("Notification changes are pending.")
            Button("Retry Notification Changes") { self.service.refresh() }

        }

        if self.service.authorization == .denied {

            Text("Notifications are off in iOS Settings.")
            Button("Open iOS Settings") {

                if let url = URL(string: UIApplication.openSettingsURLString) {
                    self.openURL(url)
                }

            }

        } else if self.service.preferences.masterEnabled,
                  !self.service.preferences.enabledLocations.isEmpty,
                  self.service.authorization == .notDetermined {

            Button("Allow Notifications on This Device") {
                self.service.setMasterEnabled(true)
            }

        }

        Text("iOS may still show an alert it queued before you turned notifications off.")
            .runeFont(with: .NOTE_2)

    }

}

#Preview {

    let service: MarketingPushService = {

        let viewModel = mockResolve(SettingsViewModel.self)
        let service = viewModel.marketingPushService
        service.updateCatalog(from: MockCustomerModels.bootstrap)
        return service

    }()

    MarketingNotificationSettingsSection(service: service)
        .withMockPreviews()

}
