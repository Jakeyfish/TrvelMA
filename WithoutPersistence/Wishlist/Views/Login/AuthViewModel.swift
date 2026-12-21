import Foundation
import LocalAuthentication
import StoreKit
import Observation
import Security
import SwiftData
import UserNotifications
import OSLog

/// Supports on-device accounts and Supabase email/password authentication.
@Observable
final class AuthViewModel {
    private let entitlementLogger = Logger(subsystem: "com.yunshengtech.travelmanager", category: "CloudEntitlement")
    private(set) var isLoggedIn = false
    private(set) var currentEmail = ""
    private(set) var currentSalutation = ""
    private(set) var currentPhone = ""
    private(set) var isCloudAccount = false
    private(set) var isCloudSyncInProgress = false
    private(set) var serverEntitlement: SupabaseAuthClient.AccountEntitlement?
    private(set) var entitlementLookupFailed = false
    private(set) var deviceLimitReached = false
    private(set) var deviceRegistrationVerified = false
    private(set) var requiresCloudReauthentication = false
    private(set) var entitlementLookupCompleted = false
    private(set) var entitlementServiceAvailable = false
    private(set) var entitlementLegacyMode = false
    var productEdition: ProductEdition {
        guard isCloudAccount else { return .local }
        guard entitlementLookupCompleted else { return .sync }
        if entitlementLegacyMode { return .sync }
        guard let entitlement = serverEntitlement, entitlement.isCurrentlyActive else { return .local }
        return entitlement.edition
    }
    var canUseCurrentCloudEdition: Bool {
        guard isCloudAccount, entitlementLookupCompleted else { return false }
        if entitlementLegacyMode { return true }
        guard deviceRegistrationVerified else { return false }
        guard let entitlement = serverEntitlement, entitlement.isCurrentlyActive else { return false }
        if entitlement.edition == .cloud {
            // Online-only accounts must have a fresh server verification and
            // a usable session; a cached grant alone must never open cloud UI.
            return !entitlementLookupFailed && cloudAccessToken != nil
        }
        return entitlement.edition == .sync
    }

    private(set) var personalFlights: PersonalFlightService?
    var canManuallyQueryFlights: Bool {
        isCloudAccount ? canQueryFlights : isLoggedIn && personalFlights?.available == true
    }

    var canQueryFlights: Bool {
        canUseCurrentCloudEdition && (productEdition == .cloud || productEdition == .sync)
    }

    var shouldBlockCloudClient: Bool {
        isCloudAccount && entitlementLookupCompleted && !canUseCurrentCloudEdition
    }
    /// Expired users can renew without mounting editable business views. Unknown,
    /// revoked and unverified sessions must not be sent into a payment flow.
    var canManageCloudPurchases: Bool {
        isLoggedIn && isCloudAccount && entitlementLookupCompleted
            && !entitlementLookupFailed && !requiresCloudReauthentication && !deviceLimitReached
            && cloudAccessToken != nil && serverEntitlement != nil
            && serverEntitlement?.status != .revoked
    }
    var canReadExpiredArchive: Bool {
        guard isCloudAccount, entitlementLookupCompleted, !requiresCloudReauthentication,
              !entitlementLookupFailed, let entitlement = serverEntitlement,
              [.active, .grace, .expired].contains(entitlement.status),
              entitlement.edition == .cloud || entitlement.edition == .sync,
              let raw = entitlement.expiresAt else { return false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let end = formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) else { return false }
        return end <= .now
    }

    private var entitlementLoadedForEmail = ""
    private var isForegroundEntitlementCheckInProgress = false

    func setCloudSyncInProgress(_ inProgress: Bool) {
        isCloudSyncInProgress = inProgress
    }
    var cloudAccessToken: String? {
        guard isCloudAccount else { return nil }
        return SecureCloudSession.load(key: "auth.cloud.accessToken")
    }

    func refreshCloudAccessToken() async -> String? {
        guard isCloudAccount else { return nil }
        guard let refreshToken = SecureCloudSession.load(key: "auth.cloud.refreshToken") else {
            entitlementLogger.error("Session refresh unavailable because no refresh token was stored")
            requiresCloudReauthentication = true
            return nil
        }
        let refreshingEmail = Self.normalize(currentEmail)
        let refreshingScope = DataOwnership.activeScope
        func isCurrentRefresh() -> Bool {
            isCloudAccount && Self.normalize(currentEmail) == refreshingEmail
                && DataOwnership.activeScope == refreshingScope
                && SecureCloudSession.load(key: "auth.cloud.refreshToken") == refreshToken
        }
        do {
            let response = try await SupabaseAuthClient.refreshSession(refreshToken: refreshToken)
            guard isCurrentRefresh() else { return nil }
            guard let access = response.accessToken, let refresh = response.refreshToken else {
                entitlementLogger.error("Session refresh response did not contain both tokens")
                return nil
            }
            guard SecureCloudSession.save(access, key: "auth.cloud.accessToken"),
                  SecureCloudSession.save(refresh, key: "auth.cloud.refreshToken") else {
                entitlementLogger.error("Session refresh succeeded but the renewed tokens could not be stored")
                return nil
            }
            if let phone = response.user?.userMetadata?.phone {
                currentPhone = phone
                UserDefaults.standard.set(phone, forKey: sessionPhoneKey)
            }
            return access
        } catch {
            guard isCurrentRefresh() else { return nil }
            if let authError = error as? SupabaseAuthClient.AuthError,
               case let .response(statusCode, _) = authError {
                entitlementLogger.error("Session refresh failed with HTTP status \(statusCode, privacy: .public)")
                if statusCode == 400 || statusCode == 401 || statusCode == 403 {
                    requiresCloudReauthentication = true
                }
            } else {
                let diagnostic = error as NSError
                entitlementLogger.error("Session refresh failed in \(diagnostic.domain, privacy: .public), code \(diagnostic.code, privacy: .public)")
            }
            return nil
        }
    }

    /// Loads the server-managed edition for this account before opening its
    /// account-scoped data route.
    func loadServerEntitlementIfNeeded(retryCount: Int = 0) async {
        guard isCloudAccount else { return }
        let email = Self.normalize(currentEmail)
        guard !email.isEmpty, entitlementLoadedForEmail != email else { return }
        entitlementLoadedForEmail = email
        serverEntitlement = nil
        entitlementLookupFailed = false
        deviceLimitReached = false
        deviceRegistrationVerified = false
        requiresCloudReauthentication = false
        entitlementLookupCompleted = false
        entitlementServiceAvailable = false
        entitlementLegacyMode = false
        let cacheKey = "account.entitlement.cache.v1.\(email)"
        if let cached = UserDefaults.standard.data(forKey: cacheKey),
           let entitlement = try? JSONDecoder().decode(SupabaseAuthClient.AccountEntitlement.self, from: cached) {
            serverEntitlement = entitlement
            entitlementServiceAvailable = true
        }

        var token = cloudAccessToken
        if token == nil {
            token = await refreshCloudAccessToken()
        }
        guard let initialToken = token else {
            entitlementLogger.error("Entitlement lookup skipped because no usable access token was available")
            entitlementLookupFailed = true
            entitlementLookupCompleted = true
            return
        }
        do {
            let lookup: SupabaseAuthClient.AccountEntitlementLookup
            var verifiedToken = initialToken
            do {
                lookup = try await SupabaseAuthClient.fetchAccountEntitlement(accessToken: initialToken)
            } catch let error as SupabaseAuthClient.AuthError {
                guard case let .response(statusCode, _) = error, statusCode == 401 else { throw error }
                guard let refreshedToken = await refreshCloudAccessToken() else { throw error }
                verifiedToken = refreshedToken
                lookup = try await SupabaseAuthClient.fetchAccountEntitlement(accessToken: refreshedToken)
            }
            guard isCloudAccount, Self.normalize(currentEmail) == email else { return }
            entitlementLookupFailed = false
            switch lookup {
            case .legacyTableUnavailable:
                entitlementServiceAvailable = false
                entitlementLegacyMode = true
                deviceRegistrationVerified = true
                entitlementLookupCompleted = true
                serverEntitlement = nil
                UserDefaults.standard.removeObject(forKey: cacheKey)
            case .noGrant:
                entitlementServiceAvailable = true
                entitlementLegacyMode = false
                deviceRegistrationVerified = false
                entitlementLookupCompleted = true
                serverEntitlement = nil
                UserDefaults.standard.removeObject(forKey: cacheKey)
            case .granted(let entitlement):
                entitlementServiceAvailable = true
                entitlementLegacyMode = false
                serverEntitlement = entitlement
                guard entitlement.isCurrentlyActive,
                      entitlement.edition == .cloud || entitlement.edition == .sync else {
                    deviceRegistrationVerified = false
                    entitlementLookupCompleted = true
                    break
                }
                do {
                    try await SupabaseAuthClient.registerCurrentDevice(accessToken: verifiedToken)
                    guard isCloudAccount, Self.normalize(currentEmail) == email else { return }
                    deviceRegistrationVerified = true
                    deviceLimitReached = false
                    entitlementLookupCompleted = true
                } catch {
                    guard isCloudAccount, Self.normalize(currentEmail) == email else { return }
                    deviceRegistrationVerified = false
                    if let authError = error as? SupabaseAuthClient.AuthError,
                       case .deviceLimitReached = authError {
                        deviceLimitReached = true
                    }
                    entitlementLookupFailed = true
                    entitlementLookupCompleted = true
                    entitlementLogger.error("Device registration failed: \(error.localizedDescription, privacy: .public)")
                    return
                }
                if let data = try? JSONEncoder().encode(entitlement) {
                    UserDefaults.standard.set(data, forKey: cacheKey)
                }
            }
        } catch {
            guard isCloudAccount, Self.normalize(currentEmail) == email else { return }
            // SwiftUI may cancel the startup task while the app switches its
            // account-scoped store. URLSession reports that as -999. It is not
            // an entitlement failure, and the same account must be eligible
            // for a fresh lookup when the replacement task starts.
            let diagnostic = error as NSError
            if Task.isCancelled || (diagnostic.domain == NSURLErrorDomain && diagnostic.code == NSURLErrorCancelled) {
                entitlementLoadedForEmail = ""
                // If SwiftUI tears down the caller while this account is
                // still active, expose a retry state instead of leaving the
                // root view on its indefinite verification spinner. Normal
                // storage-mode changes no longer cancel this task.
                entitlementLookupFailed = true
                entitlementLookupCompleted = true
                entitlementLogger.debug("Entitlement lookup was cancelled; allowing a retry")
                return
            }
            if retryCount == 0, Self.isTransientEntitlementError(error) {
                entitlementLogger.warning("Entitlement lookup had a transient failure; retrying once")
                entitlementLoadedForEmail = ""
                do {
                    try await Task.sleep(for: .milliseconds(600))
                } catch {
                    entitlementLoadedForEmail = ""
                    entitlementLookupFailed = true
                    entitlementLookupCompleted = true
                    entitlementLogger.debug("Entitlement retry was cancelled")
                    return
                }
                guard isCloudAccount, Self.normalize(currentEmail) == email else { return }
                guard !Task.isCancelled else {
                    entitlementLoadedForEmail = ""
                    entitlementLookupFailed = true
                    entitlementLookupCompleted = true
                    entitlementLogger.debug("Entitlement retry was cancelled before it started")
                    return
                }
                await loadServerEntitlementIfNeeded(retryCount: retryCount + 1)
                return
            }
            if let authError = error as? SupabaseAuthClient.AuthError,
               case let .response(statusCode, _) = authError {
                entitlementLogger.error("Entitlement lookup failed with HTTP status \(statusCode, privacy: .public)")
                if statusCode == 401 || statusCode == 403 {
                    requiresCloudReauthentication = true
                }
            } else {
                entitlementLogger.error("Entitlement lookup failed in \(diagnostic.domain, privacy: .public), code \(diagnostic.code, privacy: .public)")
            }
            entitlementLookupFailed = true
            entitlementLookupCompleted = true
            entitlementServiceAvailable = serverEntitlement != nil
        }
    }

    private static func isTransientEntitlementError(_ error: Error) -> Bool {
        if let authError = error as? SupabaseAuthClient.AuthError,
           case let .response(statusCode, _) = authError {
            return statusCode == 408 || statusCode == 425 || (500...599).contains(statusCode)
        }
        let diagnostic = error as NSError
        return diagnostic.domain == NSURLErrorDomain && diagnostic.code != NSURLErrorCancelled
    }

    @MainActor func preparePurchaseManager() async throws -> StorePurchaseManager {
        guard isCloudAccount else {
            guard !BillingReleaseConfiguration.sandboxAcceptanceBuild else {
                throw SupabaseAuthClient.AuthError.message(AppLocalization.text("此测试版本仅限开发测试账号使用。"))
            }
            let store = StorePurchaseManager(salesEnabled: BillingReleaseConfiguration.salesEnabled)
            await store.load()
            return store
        }
        let email = Self.normalize(currentEmail)
        guard let token = await refreshCloudAccessToken() ?? cloudAccessToken else {
            throw SupabaseAuthClient.AuthError.message(AppLocalization.text("请重新登录后购买或恢复购买。"))
        }
        let account = try await SupabaseAuthClient.fetchPurchaseAccount(accessToken: token)
        if BillingReleaseConfiguration.sandboxAcceptanceBuild || BillingReleaseConfiguration.cloudReviewBuild,
           !BillingReleaseConfiguration.sandboxOwnerIDs.contains(account.id) {
            throw SupabaseAuthClient.AuthError.message(AppLocalization.text("此测试版本仅限开发测试账号使用。"))
        }
        guard isCloudAccount, Self.normalize(currentEmail) == email, Self.normalize(account.email) == email else {
            throw SupabaseAuthClient.AuthError.message(AppLocalization.text("购买签名未通过验证，没有变更权限。"))
        }
        let store = StorePurchaseManager(salesEnabled: BillingReleaseConfiguration.salesEnabled, cloudVerifier: { [weak self] signed, expectedID in
            guard let self, self.isCloudAccount, Self.normalize(self.currentEmail) == email,
                  let token = await self.refreshCloudAccessToken() ?? self.cloudAccessToken else {
                throw SupabaseAuthClient.AuthError.message(AppLocalization.text("购买签名未通过验证，没有变更权限。"))
            }
            let current = try await SupabaseAuthClient.fetchPurchaseAccount(accessToken: token)
            guard self.isCloudAccount, Self.normalize(self.currentEmail) == email,
                  current.id == expectedID, Self.normalize(current.email) == email else {
                throw SupabaseAuthClient.AuthError.message(AppLocalization.text("购买签名未通过验证，没有变更权限。"))
            }
            try await SupabaseAuthClient.verifyCloudStoreTransaction(accessToken: token, signedTransaction: signed)
            guard self.isCloudAccount, Self.normalize(self.currentEmail) == email else { return }
            await self.retryServerEntitlementLookup()
        }, cloudPurchasePreflight: { [weak self] expectedID in
            guard let self, self.isCloudAccount, Self.normalize(self.currentEmail) == email,
                  let token = await self.refreshCloudAccessToken() ?? self.cloudAccessToken else {
                throw SupabaseAuthClient.AuthError.message(AppLocalization.text("请重新登录后购买或恢复购买。"))
            }
            let current = try await SupabaseAuthClient.fetchPurchaseAccount(accessToken: token)
            let grant = try await SupabaseAuthClient.fetchAccountEntitlement(accessToken: token)
            guard self.isCloudAccount, Self.normalize(self.currentEmail) == email,
                  current.id == expectedID, Self.normalize(current.email) == email,
                  case .granted(let entitlement) = grant, entitlement.status != .revoked else {
                throw SupabaseAuthClient.AuthError.message(AppLocalization.text("购买签名未通过验证，没有变更权限。"))
            }
            if BillingReleaseConfiguration.paidReleaseBuild {
                let environment = try await StorePurchaseManager.verifiedPaidEnvironment()
                try await SupabaseAuthClient.checkCloudStorePurchaseAvailability(accessToken: token,
                    environment: environment == .sandbox ? "Sandbox" : "Production")
                guard self.isCloudAccount, Self.normalize(self.currentEmail) == email else {
                    throw SupabaseAuthClient.AuthError.message(AppLocalization.text("购买暂未开放。"))
                }
            }
        })
        await store.load(accountID: account.id)
        return store
    }

    func retryServerEntitlementLookup() async {
        entitlementLoadedForEmail = ""
        await loadServerEntitlementIfNeeded()
    }

    /// Revalidates an online-only account when the app returns to the foreground.
    /// Device access can be revoked while this app is suspended on another device.
    func recheckOnlineOnlyAccessOnForeground() async {
        guard isCloudAccount,
              entitlementLookupCompleted,
              serverEntitlement?.edition == .cloud,
              !isForegroundEntitlementCheckInProgress else { return }

        isForegroundEntitlementCheckInProgress = true
        defer { isForegroundEntitlementCheckInProgress = false }

        // Fail closed while the server rechecks the grant and device registration.
        deviceRegistrationVerified = false
        entitlementLookupCompleted = false
        entitlementLoadedForEmail = ""
        await loadServerEntitlementIfNeeded()
    }

    private let sessionEmailKey = "auth.session.email"
    private let sessionSalutationKey = "auth.session.salutation"
    private let sessionPhoneKey = "auth.session.phone"
    private let sessionExpirationKey = "auth.session.expiresAt"

    init() {
        restoreSession()
    }

    func login(email: String, password: String, context: ModelContext) -> String? {
        let normalizedEmail = Self.normalize(email)
        guard Self.isValidEmail(normalizedEmail), !password.isEmpty else {
            return Self.localized("请输入有效的邮箱和密码。")
        }
        guard let localAccount = account(for: normalizedEmail, in: context),
              PasswordKeychain.password(for: localAccount.email) == password else {
            return Self.localized("邮箱或密码不正确。")
        }
        let localScope = DataOwnership.localScope(email: normalizedEmail)
        DataOwnership.activateLocal(scope: localScope)
        do {
            try DataOwnership.adoptLegacyLocalRecords(context: context, scope: localScope)
        } catch {
            return Self.localized("迁移本机资料失败，请返回后重试。")
        }
        personalFlights?.reset(retire: true)
        personalFlights = PersonalFlightService(scope: localScope)
        currentEmail = normalizedEmail
        currentSalutation = localAccount.salutation
        currentPhone = localAccount.phone
        UserDefaults.standard.set(normalizedEmail, forKey: "auth.lastLocalEmail")
        isCloudAccount = false
        isLoggedIn = true
        saveSession(for: normalizedEmail, salutation: currentSalutation, phone: currentPhone)
        return nil
    }

    func loginToCloud(email: String, password: String) async -> String? {
        let normalizedEmail = Self.normalize(email)
        guard Self.isValidEmail(normalizedEmail), !password.isEmpty else {
            return Self.localized("请输入有效的邮箱和密码。")
        }
        do {
            let response = try await SupabaseAuthClient.signIn(email: normalizedEmail, password: password)
            guard let accessToken = response.accessToken, let refreshToken = response.refreshToken else {
                return Self.localized("登录未完成，请检查邮箱验证状态后重试。")
            }
            let accessSaved = SecureCloudSession.save(accessToken, key: "auth.cloud.accessToken")
            let refreshSaved = SecureCloudSession.save(refreshToken, key: "auth.cloud.refreshToken")
            guard accessSaved && refreshSaved else {
                SecureCloudSession.delete(key: "auth.cloud.accessToken")
                SecureCloudSession.delete(key: "auth.cloud.refreshToken")
                return Self.localized("无法在此设备安全保存云端登录状态，请检查钥匙串设置后重试。")
            }
            currentEmail = response.user?.email ?? normalizedEmail
            currentSalutation = response.user?.userMetadata?.salutation ?? ""
            currentPhone = response.user?.userMetadata?.phone ?? ""
            DataOwnership.activateCloud(email: currentEmail)
            personalFlights?.reset(retire: true)
            personalFlights = nil
            isCloudAccount = true
            isLoggedIn = true
            saveSession(for: currentEmail, salutation: currentSalutation, phone: currentPhone, isCloud: true)
            return nil
        } catch {
            return Self.cloudErrorMessage(error)
        }
    }

    func registerCloud(email: String, salutation: String, phone: String, password: String) async -> String? {
        let normalizedEmail = Self.normalize(email)
        guard Self.isValidEmail(normalizedEmail) else { return Self.localized("请输入有效的邮箱地址。") }
        guard phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || phone.filter(\.isNumber).count >= 6 else { return Self.localized("请输入有效的手机号。") }
        guard password.count >= 8 else { return Self.localized("密码至少需要 8 位。") }
        do {
            _ = try await SupabaseAuthClient.signUp(
                email: normalizedEmail,
                password: password,
                salutation: salutation.trimmingCharacters(in: .whitespacesAndNewlines),
                phone: phone
            )
            return Self.localized("注册成功。请先到邮箱完成验证，再返回登录。")
        } catch {
            return Self.cloudErrorMessage(error)
        }
    }

    func resendCloudVerification(email: String) async -> String? {
        let email = Self.normalize(email)
        guard Self.isValidEmail(email) else { return Self.localized("请输入有效的邮箱地址。") }
        do { try await SupabaseAuthClient.resendSignupConfirmation(email: email); return nil }
        catch { return Self.cloudErrorMessage(error) }
    }

    func sendCloudPasswordRecovery(email: String) async -> String? {
        let normalizedEmail = Self.normalize(email)
        guard Self.isValidEmail(normalizedEmail) else { return Self.localized("请输入有效的邮箱地址。") }
        do {
            try await SupabaseAuthClient.requestPasswordRecovery(email: normalizedEmail)
            return nil
        } catch {
            return Self.cloudErrorMessage(error)
        }
    }

    func register(email: String, salutation: String, phone: String, password: String, context: ModelContext) -> String? {
        let normalizedEmail = Self.normalize(email)
        guard Self.isValidEmail(normalizedEmail) else { return Self.localized("请输入有效的邮箱地址。") }
        guard phone.filter(\.isNumber).count >= 6 else { return Self.localized("请输入有效的手机号。") }
        guard password.count >= 6 else { return Self.localized("密码至少需要 6 位。") }
        guard account(for: normalizedEmail, in: context) == nil else { return Self.localized("该邮箱已注册，请直接登录。") }
        guard PasswordKeychain.save(password, for: normalizedEmail) else {
            return Self.localized("无法安全保存密码，请检查设备钥匙串状态。")
        }

        context.insert(LocalAccount(email: normalizedEmail, salutation: salutation.trimmingCharacters(in: .whitespacesAndNewlines), phone: phone))
        do {
            try context.save()
            return nil
        } catch {
            context.rollback()
            PasswordKeychain.delete(for: normalizedEmail)
            return Self.localized("无法保存账号资料，请稍后重试。")
        }
    }

    private func verifyDeviceOwner() async throws -> Bool {
        let prompt = LAContext()
        defer { prompt.invalidate() }
        var error: NSError?
        guard prompt.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if let error { throw error }
            throw LAError(.authenticationFailed)
        }
        return try await prompt.evaluatePolicy(.deviceOwnerAuthentication,
            localizedReason: Self.localized("验证身份以重置本地账号密码"))
    }

    @MainActor
    func resetLocalPassword(email: String, newPassword: String, context: ModelContext) async -> String? {
        let normalizedEmail = Self.normalize(email)
        let denied = Self.localized("未完成设备验证，密码未更改。")
        guard !isLoggedIn, !isCloudAccount, !Task.isCancelled else { return denied }
        guard Self.isValidEmail(normalizedEmail) else { return Self.localized("请输入有效的邮箱地址。") }
        guard newPassword.count >= 6 else { return Self.localized("新密码至少需要 6 位。") }
        guard let original = account(for: normalizedEmail, in: context) else { return Self.localized("该邮箱尚未注册。") }
        let identity = original.syncID
        do {
            guard try await verifyDeviceOwner() else { return denied }
        } catch let error as LAError where error.code == .passcodeNotSet {
            return Self.localized("请先在系统设置中设置设备密码，再重试。")
        } catch {
            return denied
        }
        guard !Task.isCancelled, !isLoggedIn, !isCloudAccount,
              let current = account(for: normalizedEmail, in: context), current.syncID == identity else { return denied }
        guard PasswordKeychain.save(newPassword, for: normalizedEmail) else {
            return Self.localized("无法安全更新密码，请检查设备钥匙串状态。")
        }
        RememberedLogins.disableBiometrics(.init(email: normalizedEmail, isCloud: false))
        // The password lives only in Keychain. Metadata cannot undo a successful credential change.
        current.updatedAt = .now
        try? context.save()
        return nil
    }

    private static func localized(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), locale: AppLanguageSettings.currentLocale)
    }

    private static func cloudErrorMessage(_ error: Error) -> String {
        if let authError = error as? SupabaseAuthClient.AuthError,
           let message = authError.errorDescription {
            return message
        }
        return localized("无法连接云端账号，请检查网络后重试。")
    }

    func logout() {
        if isCloudAccount, let accessToken = SecureCloudSession.load(key: "auth.cloud.accessToken") {
            Task {
                await SupabaseAuthClient.releaseCurrentDevice(accessToken: accessToken)
                await Self.remoteLogout(accessToken: accessToken)
            }
        }
        personalFlights?.reset(retire: true)
        personalFlights = nil
        isLoggedIn = false
        currentEmail = ""
        currentSalutation = ""
        currentPhone = ""
        isCloudAccount = false
        isCloudSyncInProgress = false
        serverEntitlement = nil
        entitlementLookupFailed = false
        deviceLimitReached = false
        deviceRegistrationVerified = false
        requiresCloudReauthentication = false
        entitlementLookupCompleted = false
        entitlementServiceAvailable = false
        entitlementLegacyMode = false
        entitlementLoadedForEmail = ""
        DataOwnership.activateLocal(email: currentEmail)
        SecureCloudSession.delete(key: "auth.cloud.accessToken")
        SecureCloudSession.delete(key: "auth.cloud.refreshToken")
        clearSavedSession()
    }

    /// Clears only the active cloud account's on-device cache. Remote records,
    /// the signed-in session, and other account scopes remain untouched.
    func clearCurrentCloudAccountLocalData(context: ModelContext) throws {
        guard isLoggedIn, isCloudAccount else {
            throw SupabaseAuthClient.AuthError.message("此操作仅适用于已登录的云端账号。")
        }
        guard !isCloudSyncInProgress else {
            throw SupabaseAuthClient.AuthError.message("同步正在进行，请同步完成后再清除本机资料。")
        }

        let email = Self.normalize(currentEmail)
        guard !email.isEmpty else {
            throw SupabaseAuthClient.AuthError.message("无法确认当前账号，请重新登录后重试。")
        }
        let scope = DataOwnership.cloudScope(for: email)
        guard DataOwnership.activeScope == scope else {
            throw SupabaseAuthClient.AuthError.message("当前账号资料范围已变化，请重新打开后重试。")
        }

        let customers = try context.fetch(FetchDescriptor<Custumer>(predicate: #Predicate { $0.ownerScope == scope }))
        let addresses = try context.fetch(FetchDescriptor<Address>(predicate: #Predicate { $0.ownerScope == scope }))
        let contacts = try context.fetch(FetchDescriptor<Connect>(predicate: #Predicate { $0.ownerScope == scope }))
        let agencies = try context.fetch(FetchDescriptor<TravelAgency>(predicate: #Predicate { $0.ownerScope == scope }))
        let trips = try context.fetch(FetchDescriptor<TripBookingRecord>(predicate: #Predicate { $0.ownerScope == scope }))
        let deletions = try context.fetch(FetchDescriptor<CloudSyncDeletion>(predicate: #Predicate { $0.ownerScope == scope }))
        let conflicts = try context.fetch(FetchDescriptor<CloudSyncConflict>(predicate: #Predicate { $0.ownerScope == scope }))

        for item in addresses { context.delete(item) }
        for item in contacts { context.delete(item) }
        for item in customers { context.delete(item) }
        for item in agencies { context.delete(item) }
        for item in trips { context.delete(item) }
        for item in deletions { context.delete(item) }
        for item in conflicts { context.delete(item) }
        try context.save()

        let reminderIDs = trips.flatMap { trip in
            ["trip-reminder-\(trip.id.uuidString)-1", "trip-reminder-\(trip.id.uuidString)-2"]
        }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: reminderIDs)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: reminderIDs)

        AccountAssetStore.removeCloudAssets(email: email)
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: NavigationProvider.defaultsKey)
        defaults.removeObject(forKey: "baseCurrency.countryCode.\(scope)")
        CloudLocalDataPreference.cloudDataOnly.save(for: email)
        defaults.set(true, forKey: "auth.cloud.initialLocalImportConsent.v1.\(email)")
        defaults.removeObject(forKey: "cloud.sync.retry.v1.\(email).failureCount")
        defaults.removeObject(forKey: "cloud.sync.retry.v1.\(email).nextAttemptAt")

        NotificationCenter.default.post(name: .accountScopedLocalDataDidClear, object: scope)
    }

    /// Deletes device data only for local accounts. Cloud account deletion requires a
    /// trusted server function and is deliberately blocked here to avoid partial deletion.
    func deleteAllLocalData(context: ModelContext) throws {
        guard !isCloudAccount else {
            throw SupabaseAuthClient.AuthError.message("当前登录的是云端账号。云端账号删除需要额外的安全服务配置，请勿误以为本次会删除云端账号或数据。")
        }
        try personalFlights?.eraseAccount()
        let scope = DataOwnership.activeScope
        let customers = try context.fetch(FetchDescriptor<Custumer>(predicate: #Predicate { $0.ownerScope == scope }))
        let agencies = try context.fetch(FetchDescriptor<TravelAgency>(predicate: #Predicate { $0.ownerScope == scope }))
        let trips = try context.fetch(FetchDescriptor<TripBookingRecord>(predicate: #Predicate { $0.ownerScope == scope }))
        let deletions = try context.fetch(FetchDescriptor<CloudSyncDeletion>(predicate: #Predicate { $0.ownerScope == scope }))
        for customer in customers { context.delete(customer) }
        for agency in agencies { context.delete(agency) }
        for trip in trips { context.delete(trip) }
        for deletion in deletions { context.delete(deletion) }

        let email = currentEmail
        if let localAccount = account(for: email, in: context) {
            context.delete(localAccount)
        }
        let loginRecords = try context.fetch(FetchDescriptor<LoginInfo>(predicate: #Predicate { $0.username == email }))
        for login in loginRecords { context.delete(login) }
        try context.save()

        PasswordKeychain.delete(for: email)
        logout()
        RememberedLogins.forget(.init(email: email, isCloud: false))
        AccountAssetStore.removeLocalAssets(email: email)
        clearLocalCaches()
    }

    /// Rechecks the persisted one-month session when the app becomes active.
    func refreshSessionIfNeeded(now: Date = .now) {
        guard isLoggedIn else { return }
        guard let expiration = UserDefaults.standard.object(forKey: sessionExpirationKey) as? Date,
              expiration > now else {
            logout()
            return
        }
    }

    func refreshCurrentSalutation(context: ModelContext) {
        guard !currentEmail.isEmpty,
              let account = account(for: currentEmail, in: context) else { return }
        currentSalutation = account.salutation
        currentPhone = account.phone
        UserDefaults.standard.set(account.salutation, forKey: sessionSalutationKey)
        UserDefaults.standard.set(account.phone, forKey: sessionPhoneKey)
    }

    private func restoreSession(now: Date = .now) {
        guard let email = UserDefaults.standard.string(forKey: sessionEmailKey),
              let expiration = UserDefaults.standard.object(forKey: sessionExpirationKey) as? Date,
              expiration > now else {
            clearSavedSession()
            return
        }
        // A cached local session must still have a real credential on this device.
        if !UserDefaults.standard.bool(forKey: "auth.session.isCloud"),
           PasswordKeychain.password(for: email) == nil {
            clearSavedSession()
            return
        }
        currentEmail = email
        currentSalutation = UserDefaults.standard.string(forKey: sessionSalutationKey) ?? ""
        currentPhone = UserDefaults.standard.string(forKey: sessionPhoneKey) ?? ""
        isCloudAccount = UserDefaults.standard.bool(forKey: "auth.session.isCloud")
        if isCloudAccount {
            DataOwnership.activateCloud(email: currentEmail)
        } else {
            DataOwnership.activateLocal(email: currentEmail)
            personalFlights = PersonalFlightService(scope: DataOwnership.activeScope)
        }
        isLoggedIn = true
    }

    private func saveSession(for email: String, salutation: String, phone: String, isCloud: Bool = false, now: Date = .now) {
        let expiration = Calendar.current.date(byAdding: .month, value: 1, to: now)
            ?? now.addingTimeInterval(30 * 24 * 60 * 60)
        UserDefaults.standard.set(email, forKey: sessionEmailKey)
        UserDefaults.standard.set(salutation, forKey: sessionSalutationKey)
        UserDefaults.standard.set(phone, forKey: sessionPhoneKey)
        UserDefaults.standard.set(expiration, forKey: sessionExpirationKey)
        UserDefaults.standard.set(isCloud, forKey: "auth.session.isCloud")
        if isCloud {
            DataOwnership.activateCloud(email: email)
        } else {
            DataOwnership.activateLocal(email: email)
        }
    }

    private func clearSavedSession() {
        UserDefaults.standard.removeObject(forKey: sessionEmailKey)
        UserDefaults.standard.removeObject(forKey: sessionSalutationKey)
        UserDefaults.standard.removeObject(forKey: sessionPhoneKey)
        UserDefaults.standard.removeObject(forKey: sessionExpirationKey)
        UserDefaults.standard.removeObject(forKey: "auth.session.isCloud")
        SecureCloudSession.delete(key: "auth.cloud.accessToken")
        SecureCloudSession.delete(key: "auth.cloud.refreshToken")
    }

    private func clearLocalCaches() {
        URLCache.shared.removeAllCachedResponses()

        let fileManager = FileManager.default
        let cacheDirectory = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
        for directory in [cacheDirectory, fileManager.temporaryDirectory].compactMap({ $0 }) {
            guard let cachedItems = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in cachedItems {
                try? fileManager.removeItem(at: item)
            }
        }
    }

    private static func remoteLogout(accessToken: String) async {
        var request = URLRequest(url: SupabaseAuthClient.endpoint(
            path: "/auth/v1/logout", queryItems: [URLQueryItem(name: "scope", value: "local")]
        ))
        request.httpMethod = "POST"
        request.setValue(SupabaseAuthClient.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: request)
    }

    private func account(for email: String, in context: ModelContext) -> LocalAccount? {
        let descriptor = FetchDescriptor<LocalAccount>(predicate: #Predicate { $0.email == email })
        return try? context.fetch(descriptor).first
    }

    private static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func isValidEmail(_ email: String) -> Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }

        let local = String(parts[0])
        let domain = String(parts[1])
        guard !local.isEmpty,
              !local.hasPrefix("."),
              !local.hasSuffix("."),
              !local.contains(".."),
              local.allSatisfy({ $0.isLetter || $0.isNumber || ".!#$%&'*+/=?^_`{|}~-".contains($0) }) else { return false }

        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty
                && label.first != "-"
                && label.last != "-"
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }
}

private enum SecureCloudSession {
    private static let service = "com.yunshengtech.travelmanager.cloud-session"

    @discardableResult
    static func save(_ value: String, key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private enum PasswordKeychain {
    private static let service = "com.wishlist.local-account-password"

    static func password(for email: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: email,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ password: String, for email: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: email
        ]
        let data = Data(password.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func delete(for email: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: email
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }
}
