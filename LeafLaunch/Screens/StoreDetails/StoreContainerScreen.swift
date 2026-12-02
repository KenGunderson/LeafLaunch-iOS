import SwiftUI

struct StoreContainerScreen: GPView {

    @Environment(\.style) private var style

    @State private var showsMarketingOptIn = false

    @StateObject private var viewModel: StoreContainerViewModel

    init(viewModel: StoreContainerViewModel) {
        self._viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {

        let navigation = Bindable(self.viewModel.tabBarNavigationService)

        ZStack {

            tabContent(selectedTab: navigation.selectedTab)

            TabBarScreen(
                selectedTab: Binding(
                    get: { self.viewModel.tabBarNavigationService.selectedTab },
                    set: { self.viewModel.tabBarNavigationService.select($0) }
                ),
                isTabBarVisible: navigation.isTabBarVisible
            )

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .runeBackground(.primary)
        .tint(RNColorSource.palette(.link))
        .environment(self.viewModel.tabBarNavigationService)
        .onFirstAppear { [weak viewModel] in viewModel?.handleFirstAppear() }
        .onReceive(self.viewModel.marketingPushService.$canOfferOptIn.receiveOnMain()) { canOffer in

            guard self.viewModel.locationId != nil,
                  canOffer, self.viewModel.marketingPushService.claimOptInOffer() else { return }

            self.showsMarketingOptIn = true

        }
        .alert("Get offers and Store news?", isPresented: self.$showsMarketingOptIn) {
            marketingOptInActions()
        } message: {
            Text("Allow marketing notifications about offers and events. You can turn them off anytime in Settings.")
        }

    }

    @ContentBuilder
    private func marketingOptInActions() -> some View {

        Button("Allow Marketing Notifications") {
            self.viewModel.marketingPushService.setMasterEnabled(true)
        }
        Button("Not Now", role: .cancel) {}

    }

    @ContentBuilder
    private func tabContent(selectedTab: Binding<Tab>) -> some View {

        TabView(selection: selectedTab) {

            ForEach(Tab.allCases, id: \.self) { tab in

                tabRoot(tab)
                    .toolbarVisibility(
                        .hidden,
                        for: .tabBar
                    )
                    .toolbarBackgroundVisibility(
                        .hidden,
                        for: .tabBar
                    )
                    .tag(tab)

            }

        }
        .scrollEdgeEffectHidden(
            true,
            for: .bottom
        )
        .ignoresSafeArea(
            .container,
            edges: .bottom
        )

    }

    @ContentBuilder
    private func tabRoot(_ tab: Tab) -> some View {

        let tabBarNavigationService = self.viewModel.tabBarNavigationService

        switch tab {
        case .tab1:

            AppRootView(navigationService: Bindable(tabBarNavigationService.tab1NavigationService)) {
                StoreDetailsScreen(viewModel: self.viewModel.detailsViewModel)
            }

        case .tab2:

            AppRootView(navigationService: Bindable(tabBarNavigationService.tab2NavigationService)) {
                ProductListScreen(viewModel: self.viewModel.productListViewModel)
            }

        case .tab3:

            AppRootView(navigationService: Bindable(tabBarNavigationService.tab3NavigationService)) {
                AccountDetailsScreen(viewModel: self.viewModel.accountDetailsViewModel)
            }
            .safeAreaInset(
                edge: .bottom,
                spacing: 0
            ) {

                accountTabInset()

            }
        }

    }

    @ContentBuilder
    private func accountTabInset() -> some View {

        if let route = self.viewModel.tabBarNavigationService.tab3NavigationService.routes.last,
           case .auth = route {

            Color.clear
                .frame(height: 0)
                .tabFlowContentSpacing()

        }

    }

}

#Preview {

    StoreContainerScreen(
        viewModel: mockResolve(StoreContainerViewModel.self)
            .setup(locationId: MockCustomerModels.primaryLocationId)
    )
    .withMockPreviews()

}
