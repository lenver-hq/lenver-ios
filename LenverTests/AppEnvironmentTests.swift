import Foundation
import Testing
@testable import Lenver

struct AppEnvironmentTests {
    @Test
    func debugRequiresAnExplicitEnvironment() {
        #expect(throws: AppEnvironmentError.invalidEnvironmentSelection) {
            try AppEnvironment.resolve(arguments: [], environment: [:], isDebug: true)
        }
        #expect(throws: AppEnvironmentError.invalidEnvironmentSelection) {
            try AppEnvironment.resolve(arguments: ["-staging", "-production"], environment: [:], isDebug: true)
        }
    }

    @Test
    func debugProductionMustBeExplicit() throws {
        let environment = try AppEnvironment.resolve(
            arguments: ["-production"], environment: [:], isDebug: true
        )

        #expect(environment == .production)
        #expect(environment.baseURL == APIClient.productionBaseURL)
        #expect(environment.keychainService == AppEnvironment.productionKeychainService)
    }

    @Test
    func debugStagingRequiresExplicitHTTPSURL() throws {
        let url = "https://staging.example.test/api"
        let environment = try AppEnvironment.resolve(
            arguments: ["-staging"],
            environment: ["LENVER_STAGING_API_BASE_URL": url],
            isDebug: true,
            isSimulator: true
        )

        #expect(environment == .staging(URL(string: url)!))
        #expect(environment.keychainService?.hasPrefix("\(AppEnvironment.stagingKeychainService).") == true)
        #expect(
            AppEnvironment.productionKeychainService !=
                AppEnvironment.stagingKeychainService
        )

        let changedEndpoint = try AppEnvironment.resolve(
            arguments: ["-staging"],
            environment: ["LENVER_STAGING_API_BASE_URL": "https://staging.example.test/v2"],
            isDebug: true,
            isSimulator: true
        )
        #expect(changedEndpoint.keychainService != environment.keychainService)
    }

    @Test(arguments: [
        nil,
        "http://staging.example.test",
        "staging.example.test",
        "https://user:password@staging.example.test",
        "https://staging.example.test?token=value",
        "https://staging.example.test#fragment"
    ] as [String?])
    func invalidStagingConfigurationFailsClosed(_ value: String?) {
        let environment = value.map { ["LENVER_STAGING_API_BASE_URL": $0] } ?? [:]

        #expect(throws: AppEnvironmentError.invalidStagingBaseURL) {
            try AppEnvironment.resolve(
                arguments: ["-staging"],
                environment: environment,
                isDebug: true,
                isSimulator: true
            )
        }
    }

    @Test
    func uiTestsRemainIsolatedFromStagingConfiguration() throws {
        let environment = try AppEnvironment.resolve(
            arguments: ["-ui-testing-authenticated"],
            environment: ["LENVER_STAGING_API_BASE_URL": "https://staging.example.test"],
            isDebug: true
        )

        #expect(environment == .uiTesting)
        #expect(environment.baseURL == URL(string: "http://127.0.0.1:1")!)
        #expect(environment.keychainService == nil)
    }

    @Test
    func uiTestingCannotBeCombinedWithAServiceEnvironment() {
        #expect(throws: AppEnvironmentError.invalidEnvironmentSelection) {
            try AppEnvironment.resolve(
                arguments: ["-ui-testing-authenticated", "-staging"], environment: [:], isDebug: true
            )
        }
    }

    @Test
    func releaseIgnoresStagingConfiguration() throws {
        let environment = try AppEnvironment.resolve(
            arguments: ["-staging"],
            environment: ["LENVER_STAGING_API_BASE_URL": "https://staging.example.test"],
            isDebug: false,
            isStagingRelease: false
        )

        #expect(environment == .production)
    }

    @Test
    func debugOnDeviceRejectsStagingOverride() {
        #expect(throws: AppEnvironmentError.invalidStagingConfiguration) {
            try AppEnvironment.resolve(
                arguments: ["-staging"],
                environment: ["LENVER_STAGING_API_BASE_URL": "https://staging.example.test"],
                isDebug: true,
                isSimulator: false
            )
        }
    }

    @Test
    func productionReleaseRejectsStagingMetadata() {
        #expect(throws: AppEnvironmentError.invalidStagingConfiguration) {
            try AppEnvironment.resolve(
                arguments: [], environment: [:],
                releaseConfiguration: [
                    "CFBundleIdentifier": "com.ferrari.lenver",
                    "LENVER_API_ENVIRONMENT": "staging",
                    "LENVER_API_BASE_URL": "https://staging.example.test"
                ],
                isDebug: false, isStagingRelease: false
            )
        }
    }

    @Test(arguments: ["com.ferrari.lenver", "com.ferrari.lenver.staging", "com.ferrari.Fintech"])
    func appleAuthorizationRequiresMatchingBundle(_ bundleIdentifier: String) {
        let staging = AppEnvironment.staging(URL(string: "https://staging.example.test")!)
        #expect(staging.allowsAppleAuthorization(bundleIdentifier: bundleIdentifier) ==
            (bundleIdentifier == "com.ferrari.lenver.staging"))
        #expect(AppEnvironment.production.allowsAppleAuthorization(bundleIdentifier: bundleIdentifier) ==
            (bundleIdentifier == "com.ferrari.lenver"))
        #expect(!AppEnvironment.uiTesting.allowsAppleAuthorization(bundleIdentifier: bundleIdentifier))
    }

    @Test
    func releaseStagingUsesSeparateEnvironmentAndKeychain() throws {
        let url = "https://fintech-api-staging.onrender.com/api"
        let environment = try AppEnvironment.resolve(
            arguments: [],
            environment: [:],
            releaseConfiguration: [
                "CFBundleIdentifier": "com.ferrari.lenver.staging",
                "LENVER_API_ENVIRONMENT": "staging",
                "LENVER_API_BASE_URL": url
            ],
            isDebug: false,
            isStagingRelease: true
        )

        #expect(environment == .staging(URL(string: url)!))
        #expect(environment.keychainService?.hasPrefix("\(AppEnvironment.stagingKeychainService).") == true)
        #expect(environment.keychainService != AppEnvironment.productionKeychainService)

        let changedEndpoint = try AppEnvironment.resolve(
            arguments: [],
            environment: [:],
            releaseConfiguration: [
                "CFBundleIdentifier": "com.ferrari.lenver.staging",
                "LENVER_API_ENVIRONMENT": "staging",
                "LENVER_API_BASE_URL": "https://fintech-api-staging.onrender.com/v2"
            ],
            isDebug: false,
            isStagingRelease: true
        )
        #expect(changedEndpoint.keychainService != environment.keychainService)
    }

    @Test
    func mvpAccountIsEnabledForStagingReleaseOnly() {
        let staging = AppEnvironment.staging(URL(string: "https://fintech-api-staging.onrender.com")!)

        #expect(AppEnvironment.usesMvpAccount(for: staging, arguments: [], isDebugBuild: false))
        #expect(!AppEnvironment.usesMvpAccount(for: staging, arguments: [], isDebugBuild: true))
        #expect(AppEnvironment.usesMvpAccount(
            for: staging, arguments: ["-mvp-account"], isDebugBuild: true
        ))
        #expect(!AppEnvironment.usesMvpAccount(for: .production, arguments: [], isDebugBuild: false))
        #expect(!AppEnvironment.usesMvpAccount(for: .uiTesting, arguments: [], isDebugBuild: false))
    }

    @Test(arguments: [nil, "production", "unknown"] as [String?])
    func stagingReleaseRejectsMissingOrInconsistentEnvironment(_ value: String?) {
        var configuration: [String: Any] = [
            "CFBundleIdentifier": "com.ferrari.lenver.staging"
        ]
        configuration["LENVER_API_ENVIRONMENT"] = value
        configuration["LENVER_API_BASE_URL"] = "https://staging.example.test"

        #expect(throws: AppEnvironmentError.invalidStagingConfiguration) {
            try AppEnvironment.resolve(
                arguments: [],
                environment: [:],
                releaseConfiguration: configuration,
                isDebug: false,
                isStagingRelease: false
            )
        }
    }

    @Test
    func stagingBuildMarkerRejectsMissingEnvironmentEvenWithoutBundleIdentifier() {
        #expect(throws: AppEnvironmentError.invalidStagingConfiguration) {
            try AppEnvironment.resolve(
                arguments: [],
                environment: [:],
                releaseConfiguration: [:],
                isDebug: false,
                isStagingRelease: true
            )
        }
    }

    @Test(arguments: [
        nil,
        "http://staging.example.test",
        "https://fintech-api-87yw.onrender.com",
        "https://api.lenver.app",
        "https://staging.example.test",
        "https://user:password@staging.example.test",
        "https://staging.example.test?token=value"
    ] as [String?])
    func releaseStagingFailsClosedForUnapprovedConfiguration(_ value: String?) {
        var configuration: [String: Any] = [
            "CFBundleIdentifier": "com.ferrari.lenver.staging",
            "LENVER_API_ENVIRONMENT": "staging"
        ]
        configuration["LENVER_API_BASE_URL"] = value

        #expect(throws: AppEnvironmentError.invalidStagingBaseURL) {
            try AppEnvironment.resolve(
                arguments: [],
                environment: [:],
                releaseConfiguration: configuration,
                isDebug: false,
                isStagingRelease: true
            )
        }
    }

    @Test
    func deviceDevelopmentRequiresItsSignedDeviceBuildAndIsolatesCredentials() throws {
        let url = "https://192.168.1.20:3443"
        let environment = try AppEnvironment.resolve(
            arguments: [],
            environment: [:],
            releaseConfiguration: [
                "CFBundleIdentifier": "com.ferrari.lenver.device-development",
                "LENVER_API_ENVIRONMENT": "device-development",
                "LENVER_API_BASE_URL": url
            ],
            isDebug: true,
            isSimulator: false,
            isDeviceDevelopmentConfiguration: true
        )

        #expect(environment == .deviceDevelopment(URL(string: url)!))
        #expect(environment.baseURL == URL(string: url)!)
        #expect(environment.keychainService?.hasPrefix(AppEnvironment.deviceDevelopmentKeychainService) == true)
        #expect(environment.keychainService != AppEnvironment.productionKeychainService)
        #expect(environment.keychainService != AppEnvironment.stagingKeychainService)
        #expect(!environment.allowsAppleAuthorization(bundleIdentifier: "com.ferrari.lenver.device-development"))
    }

    @Test(arguments: [
        nil,
        "http://192.168.1.20:3443",
        "https://fintech-api-87yw.onrender.com",
        "https://staging-api.lenver.app",
        "https://8.8.8.8:3443",
        "https://192.168.1.20:3443/api",
        "https://user:password@192.168.1.20:3443",
        "https://192.168.1.20:3443?token=value",
        "https://192.168.1.20:3443#fragment",
        "https://192.168.001.20:3443"
    ] as [String?])
    func deviceDevelopmentRejectsNonLocalOrUnsafeEndpoints(_ url: String?) {
        var configuration: [String: Any] = [
            "CFBundleIdentifier": "com.ferrari.lenver.device-development",
            "LENVER_API_ENVIRONMENT": "device-development"
        ]
        configuration["LENVER_API_BASE_URL"] = url
        #expect(throws: AppEnvironmentError.invalidDeviceDevelopmentBaseURL) {
            try AppEnvironment.resolve(
                arguments: [],
                environment: [:],
                releaseConfiguration: configuration,
                isDebug: true,
                isSimulator: false,
                isDeviceDevelopmentConfiguration: true
            )
        }
    }

    @Test(arguments: [false, true])
    func releaseCannotSelectDeviceDevelopment(isStagingRelease: Bool) {
        #expect(throws: AppEnvironmentError.invalidDeviceDevelopmentConfiguration) {
            try AppEnvironment.resolve(
                arguments: [], environment: [:],
                releaseConfiguration: [
                    "CFBundleIdentifier": "com.ferrari.lenver.device-development",
                    "LENVER_API_ENVIRONMENT": "device-development",
                    "LENVER_API_BASE_URL": "https://192.168.1.20:3444"
                ],
                isDebug: false, isStagingRelease: isStagingRelease, isSimulator: false,
                isDeviceDevelopmentConfiguration: true
            )
        }
    }

    @Test
    func deviceDevelopmentRejectsSimulatorAndInconsistentBuildMetadata() {
        let configuration: [String: Any] = [
            "CFBundleIdentifier": "com.ferrari.lenver.device-development",
            "LENVER_API_ENVIRONMENT": "device-development",
            "LENVER_API_BASE_URL": "https://192.168.1.20:3443"
        ]
        #expect(throws: AppEnvironmentError.invalidDeviceDevelopmentConfiguration) {
            try AppEnvironment.resolve(
                arguments: [], environment: [:], releaseConfiguration: configuration,
                isDebug: true, isSimulator: true, isDeviceDevelopmentConfiguration: true
            )
        }
        #expect(throws: AppEnvironmentError.invalidDeviceDevelopmentConfiguration) {
            try AppEnvironment.resolve(
                arguments: [], environment: [:],
                releaseConfiguration: [
                    "CFBundleIdentifier": "com.ferrari.lenver",
                    "LENVER_API_ENVIRONMENT": "device-development",
                    "LENVER_API_BASE_URL": "https://192.168.1.20:3443"
                ],
                isDebug: true, isSimulator: false, isDeviceDevelopmentConfiguration: true
            )
        }
        #expect(throws: AppEnvironmentError.invalidDeviceDevelopmentConfiguration) {
            try AppEnvironment.resolve(
                arguments: [], environment: [:],
                releaseConfiguration: [
                    "CFBundleIdentifier": "com.ferrari.lenver.device-development",
                    "LENVER_API_ENVIRONMENT": "production",
                    "LENVER_API_BASE_URL": "https://192.168.1.20:3443"
                ],
                isDebug: true, isSimulator: false, isDeviceDevelopmentConfiguration: true
            )
        }
    }
}
