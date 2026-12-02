import Foundation

extension MockAPIService {

    func recordMarketingPushOpen(_ receipt: MarketingPushState.Receipt, installationNonce: String) async throws {}

    func getCampaignProduct(locationId: String, storeProductId: String) async throws -> Product? {

        let page = try await getCustomerProducts(locationId: locationId, query: .init())
        return page.data.first { $0.storeProductId.lowercased() == storeProductId }

    }

    func getCampaignPromotion(locationId: String, promotionId: String) async throws -> Promotion {

        let promotions = try await getCustomerPromotions(locationId: locationId)
        guard let promotion = promotions.first(where: { $0.id.lowercased() == promotionId }) else {
            throw customerNotFound()
        }
        return promotion

    }

    func getCampaignEvent(locationId: String, eventId: String) async throws -> StoreEvent {

        let page = try await getCustomerEvents(locationId: locationId, offset: 0, limit: 100)
        guard let event = page.data.first(where: { $0.id.lowercased() == eventId }) else {
            throw customerNotFound()
        }
        return event

    }

    func getCustomerBootstrap(appKey: String) async throws -> CustomerBootstrap {

        guard appKey.lowercased() == MockCustomerModels.appKey.lowercased() else { throw customerNotFound() }
        return MockCustomerModels.bootstrap

    }

    func getCustomerLocation(businessId: String, locationId: String) async throws -> CustomerLocationDetails {

        guard businessId == MockCustomerModels.businessId,
              let details = MockCustomerModels.locationDetails(for: locationId) else {
            throw customerNotFound()
        }

        return details

    }

    func getCustomerCategories(locationId: String) async throws -> [ProductCategory] {

        try validateCustomerLocation(locationId)
        let categoryIds = Set(MockCustomerModels.products(locationId: locationId).compactMap { $0.category?.id })
        return MockCustomerModels.categories.filter { categoryIds.contains($0.id) }

    }

    func getCustomerProducts(locationId: String, query: ProductQuery) async throws -> CustomerPage<Product> {

        try validateCustomerLocation(locationId)
        let search = String(query.search.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))

        let products = MockCustomerModels.products(locationId: locationId).filter { product in

            let categoryMatches = query.categoryId == nil || product.category?.id == query.categoryId
            let hasNoCategoryFilter = query.categoryId == nil || query.subcategoryId == nil
            let subcategoryMatches = hasNoCategoryFilter || product.subcategory?.id == query.subcategoryId
            var searchMatches: Bool {

                if search.isEmpty { return true }
                if product.displayName.localizedCaseInsensitiveContains(search) { return true }
                if product.description?.localizedCaseInsensitiveContains(search) == true { return true }
                return product.attributes.contains { $0.value.displayValue.localizedCaseInsensitiveContains(search) }

            }

            let matchesCategoryFilters = categoryMatches && subcategoryMatches
            return matchesCategoryFilters && searchMatches

        }

        return customerPage(
            sortedCustomerProducts(
                products,
                sort: query.sort
            ),
            offset: query.offset,
            limit: query.limit
        )

    }

    func getCustomerProduct(locationId: String, productId: String) async throws -> Product {

        try validateCustomerLocation(locationId)
        guard let product = MockCustomerModels.products(locationId: locationId).first(where: { $0.id == productId }) else {
            throw customerNotFound()
        }

        return product

    }

    func getCustomerPromotions(locationId: String) async throws -> [Promotion] {

        try validateCustomerLocation(locationId)
        return MockCustomerModels.promotions(locationId: locationId)

    }

    func getCustomerEvents(locationId: String,
                           offset: Int,
                           limit: Int) async throws -> CustomerPage<StoreEvent> {

        try validateCustomerLocation(locationId)
        return customerPage(
            MockCustomerModels.events(locationId: locationId),
            offset: offset,
            limit: limit
        )

    }

    func getCustomerAccount() async throws -> CustomerAccount {

        guard self.customerAccount.status != .anonymized else { throw customerNotFound() }
        return self.customerAccount

    }

    func registerCustomerAccount(storeId: String, displayName: String) async throws -> CustomerAccount {

        guard storeId == MockCustomerModels.businessId else { throw customerNotFound() }
        let displayName = try validatedDisplayName(displayName)
        try Task.checkCancellation()

        if self.customerAccountAccessToken != self.accessToken {

            self.customerAccount = MockCustomerModels.newAccount(displayName: displayName)
            self.customerAccountAccessToken = self.accessToken
            self.customerMemberships = [:]

        }

        guard self.customerAccount.status == .active else { throw customerNotFound() }
        return self.customerAccount

    }

    func updateCustomerAccount(displayName: String) async throws -> CustomerAccount {

        _ = try await getCustomerAccount()
        let displayName = try validatedDisplayName(displayName)
        try Task.checkCancellation()

        let account = self.customerAccount
        self.customerAccount = CustomerAccount(
            id: account.id,
            accountId: account.accountId,
            storeId: account.storeId,
            storeName: account.storeName,
            membershipCode: account.membershipCode,
            cachedPointsBalance: account.cachedPointsBalance,
            displayName: displayName,
            status: .active,
            anonymizedAt: nil,
            createdAt: account.createdAt,
            updatedAt: Date()
        )

        return self.customerAccount

    }

    func deleteCustomerAccount() async throws {

        try Task.checkCancellation()
        let account = self.customerAccount
        self.customerAccount = CustomerAccount(
            id: account.id,
            accountId: account.accountId,
            storeId: account.storeId,
            storeName: account.storeName,
            membershipCode: account.membershipCode,
            cachedPointsBalance: account.cachedPointsBalance,
            displayName: "Deleted customer",
            status: .anonymized,
            anonymizedAt: Date(),
            createdAt: account.createdAt,
            updatedAt: Date()
        )
        self.customerMemberships.removeAll()
        self.customerAgeAcceptances.removeValue(forKey: account.id)

    }

    func getCustomerMembership(locationId: String) async throws -> CustomerLocationMembership {

        try validateCustomerLocation(locationId)
        _ = try await getCustomerAccount()

        guard let membership = self.customerMemberships[locationId],
              membership.customerAccountId == self.customerAccount.id else {
            throw customerNotFound()
        }

        return MockCustomerModels.membership(
            locationId: membership.storeLocationId,
            customerAccount: self.customerAccount,
            existingMembership: membership
        )

    }

    func joinCustomerMembership(locationId: String) async throws -> CustomerLocationMembership {

        try validateCustomerLocation(locationId)
        _ = try await getCustomerAccount()

        if self.customerMemberships[locationId] != nil {
            return try await getCustomerMembership(locationId: locationId)
        }

        try Task.checkCancellation()
        let membership = MockCustomerModels.membership(
            locationId: locationId,
            customerAccount: self.customerAccount
        )
        self.customerMemberships[locationId] = membership
        return membership

    }

    func getCustomerLoyaltyHistory(locationId: String, offset: Int) async throws -> CustomerPage<LoyaltyHistoryEntry> {

        _ = try await getCustomerMembership(locationId: locationId)
        let history = self.customerAccount.id == MockCustomerModels.account.id ? MockCustomerModels.loyaltyHistory : []
        return customerPage(
            history,
            offset: offset
        )

    }

    func getCustomerAgeGateAcceptance(locationId: String) async throws -> AgeGateAcceptance? {

        try validateCustomerLocation(locationId)
        let account = try await getCustomerAccount()
        guard let details = MockCustomerModels.locationDetails(for: locationId) else { throw customerNotFound() }
        guard details.agePolicy.required else { return nil }

        return self.customerAgeAcceptances[account.id]?.values.first {

            $0.applies(
                to: details.agePolicy,
                businessId: MockCustomerModels.businessId,
                customerAccountId: account.id
            )

        }

    }

    func acceptCustomerAgeGate(locationId: String, policy: EffectiveAgePolicy) async throws -> AgeGateAcceptance {

        try validateCustomerLocation(locationId)
        let account = try await getCustomerAccount()
        guard let details = MockCustomerModels.locationDetails(for: locationId) else { throw customerNotFound() }

        let effectivePolicy = details.agePolicy
        guard effectivePolicy.required,
              policy.minimumAge == effectivePolicy.minimumAge,
              policy.gateVersion == effectivePolicy.gateVersion else {

            throw APIError.serverError(
                statusCode: 409,
                errorMessage: "The age policy changed. Refresh the store and confirm again."
            )

        }
        try Task.checkCancellation()

        let acceptance = AgeGateAcceptance(
            id: UUID().uuidString,
            customerAccountId: account.id,
            storeId: MockCustomerModels.businessId,
            locationId: locationId,
            countryCode: effectivePolicy.canonicalCountryCode,
            region: effectivePolicy.canonicalRegion,
            minimumAge: effectivePolicy.minimumAge,
            gateVersion: effectivePolicy.gateVersion,
            approvalRevision: effectivePolicy.approvalRevision,
            acceptedAt: Date()
        )
        var acceptances = self.customerAgeAcceptances[account.id] ?? [:]
        acceptances[effectivePolicy.approvalState(businessId: MockCustomerModels.businessId)] = acceptance
        self.customerAgeAcceptances[account.id] = acceptances

        return acceptance

    }

    private func sortedCustomerProducts(_ products: [Product], sort: ProductSort) -> [Product] {

        guard sort != .featured else { return products }

        return products.sorted { lhs, rhs in

            if sort == .priceAscending || sort == .priceDescending {

                switch (lhs.minimumPrice, rhs.minimumPrice) {
                case (nil, nil): break
                case (nil, _): return false
                case (_, nil): return true

                case (let lhsPrice?, let rhsPrice?) where lhsPrice != rhsPrice:

                    return sort == .priceAscending ? lhsPrice < rhsPrice : lhsPrice > rhsPrice

                default: break
                }

            }

            let lhsName = lhs.displayName.lowercased()
            let rhsName = rhs.displayName.lowercased()
            if lhsName != rhsName { return lhsName < rhsName }
            if lhs.displayName != rhs.displayName { return lhs.displayName < rhs.displayName }
            return lhs.id < rhs.id

        }

    }

    private func validateCustomerLocation(_ locationId: String) throws {

        guard MockCustomerModels.locationDetails(for: locationId) != nil else { throw customerNotFound() }

    }

    private func customerNotFound() -> APIError {

        .serverError(
            statusCode: 404,
            errorMessage: "The requested customer resource is unavailable."
        )

    }

    private func validatedDisplayName(_ displayName: String) throws -> String {

        let displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayName.isEmpty, displayName.count <= 120 else {

            throw APIError.serverError(
                statusCode: 400,
                errorMessage: "Enter a display name with 1–120 characters."
            )

        }

        return displayName

    }

    private func customerPage<Value: Codable & Sendable>(_ values: [Value],
                                                         offset: Int,
                                                         limit: Int = 20) -> CustomerPage<Value> {

        let offset = max(0, offset)
        let minimumLimit = max(1, limit)
        let limit = min(100, minimumLimit)
        let data = Array(values.dropFirst(offset).prefix(limit))
        let nextOffset = offset + data.count
        let hasMore = nextOffset < values.count

        return CustomerPage(
            data: data,
            page: CustomerPageMetadata(
                limit: limit,
                offset: offset,
                hasMore: hasMore,
                nextOffset: hasMore ? nextOffset : nil
            )
        )

    }

}
