import Foundation
import Synchronization
import Testing
@testable import Lenver

@MainActor
struct MvpAccountTests {
    @Test
    func exactLargeMoneyKeepsItsValueAcrossLocales() {
        let minor = "9223372036854775808"

        #expect(MvpAccountViewModel.money(minor, locale: Locale(identifier: "pt_BR")) == "R$ 92.233.720.368.547.758,08")
        #expect(MvpAccountViewModel.money(minor, locale: Locale(identifier: "en_US")) == "R$92,233,720,368,547,758.08")
    }

    @Test
    func historyDecodingPreservesMicrosAndDateOnlyPrecision() throws {
        let data = Data(#"""
        [
          {"id":"6f10167d-4b3d-4dd4-8de3-100000000010","type":"expense","amountMinor":"1","description":"Precisely timed","occurredAt":"2026-12-02T15:04:05.123456Z","occurrenceDay":null,"occurrenceZone":null,"auditAction":null,"coverage":"covered","createdAt":"2026-12-02T15:04:06.654321Z"},
          {"id":"6f10167d-4b3d-4dd4-8de3-100000000011","type":"expense","amountMinor":"1","description":"Date only","occurredAt":null,"occurrenceDay":"2026-12-02","occurrenceZone":"America/Sao_Paulo","auditAction":null,"coverage":"covered","createdAt":"2026-12-02T15:04:06.000001Z"}
        ]
        """#.utf8)
        let entries = try JSONDecoder().decode([MvpHistoryEntry].self, from: data)

        #expect(entries[0].occurredAt?.rawValue == "2026-12-02T15:04:05.123456Z")
        #expect(entries[0].createdAt.rawValue == "2026-12-02T15:04:06.654321Z")
        #expect(entries[1].occurredAt == nil)
        #expect(entries[1].occurrenceDay == "2026-12-02")
    }

    @Test
    func historyDecodingRejectsIncompleteOrConflictingTemporalPrecision() throws {
        let valid = #"""
        {"id":"6f10167d-4b3d-4dd4-8de3-100000000010","type":"expense","amountMinor":"1","description":"Temporal","occurredAt":"2026-12-02T15:04:05.123456Z","occurrenceDay":null,"occurrenceZone":null,"auditAction":null,"coverage":"covered","createdAt":"2026-12-02T15:04:06.654321Z"}
        """#
        let template = try #require(JSONSerialization.jsonObject(with: Data(valid.utf8)) as? [String: Any])
        var missingPrecision = template
        missingPrecision["occurredAt"] = NSNull()
        var conflictingPrecision = template
        conflictingPrecision["occurrenceDay"] = "2026-12-02"
        conflictingPrecision["occurrenceZone"] = "America/Sao_Paulo"
        var missingZone = missingPrecision
        missingZone["occurrenceDay"] = "2026-12-02"
        missingZone["occurrenceZone"] = NSNull()

        for value in [missingPrecision, conflictingPrecision, missingZone] {
            let data = try JSONSerialization.data(withJSONObject: value)
            #expect(throws: DecodingError.self) {
                _ = try JSONDecoder().decode(MvpHistoryEntry.self, from: data)
            }
        }
    }

    @Test
    func lookupAfterTimeoutKeepsTheConfirmedTermsAndKey() async throws {
        let baseURL = URL(string: "https://mvp-lookup-\(UUID().uuidString).unit.test")!
        let posts = Mutex<[URLRequest]>([])
        let completed = Mutex(false)
        URLProtocolStub.install(for: baseURL) { request in
            let isPreview = request.url?.path == "/mvp/account-previews"
            let isReservation = request.url?.path == "/mvp/account/reserve"
            let isAcknowledgement = request.url?.path == "/mvp/intents/acknowledge"
            let isOpening = request.url?.path == "/mvp/account" && request.httpMethod == "POST"
            let isLookup = request.url?.path == "/mvp/account/receipt"
            if isReservation {
                posts.withLock { $0.append(request) }
                let url = try #require(request.url)
                let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return .response(response, Data(#"{"intent":{"status":"reserved"}}"#.utf8))
            }
            if isAcknowledgement {
                let url = try #require(request.url)
                let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return .response(response, Data(#"{"acknowledged":true}"#.utf8))
            }
            if isOpening {
                posts.withLock { $0.append(request) }
                return .failure(URLError(.timedOut))
            }
            if isLookup {
                posts.withLock { $0.append(request) }
                completed.withLock { $0 = true }
            }
            let summary = Self.summary(available: completed.withLock { $0 })
            let data = isPreview
                ? Data(#"{"baseMinor":"-5500","coverageStart":"2026-11-01T12:00:00.000000Z","referenceZone":"UTC"}"#.utf8)
                : (isLookup ? Data("{\"receipt\":\(String(decoding: summary, as: UTF8.self))}".utf8) : summary)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: 200,
                httpVersion: nil, headerFields: nil
            ))
            return .response(response, url.path == "/mvp/intents/pending" ? Self.noPendingIntents : data)
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = MvpAccountViewModel(service: service, session: session, store: MvpIntentStore(root: root))
        await model.load()
        await model.review(amount: "-55,00", start: Date(timeIntervalSince1970: 1_793_534_400), zone: .gmt)
        #expect(model.preview?.baseMinor == "-5500")

        await model.confirm()
        #expect(model.hasPendingOpening)
        let reopened = MvpAccountViewModel(service: service, session: session, store: MvpIntentStore(root: root))
        await reopened.load(recover: true)
        #expect(!reopened.hasPendingOpening)
        guard case let .loaded(summary) = reopened.state else {
            Issue.record("Expected the canonical account read.")
            return
        }
        #expect(summary.status == .available)
        #expect(summary.balanceMinor == "-5500")

        let requests = posts.withLock { $0 }
        try #require(requests.count == 3)
        #expect(requests.map { $0.url?.path } == ["/mvp/account/reserve", "/mvp/account", "/mvp/account/receipt"])
        let key = try #require(requests.first?.value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(UUID(uuidString: key) != nil)
        #expect(requests[1].value(forHTTPHeaderField: "Idempotency-Key") == key)
        #expect(requests.last?.value(forHTTPHeaderField: "Idempotency-Key") == key)
        #expect(requests[0].httpBody == requests[1].httpBody)
        #expect(requests[1].httpBody == requests[2].httpBody)
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer fictitious-access")
        await reopened.acknowledgeReceipt()
    }

    @Test
    func failedReadCanRetryWithoutDisplayingAZeroBalance() async throws {
        let baseURL = URL(string: "https://mvp-read.unit.test")!
        let requests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            let count = requests.withLock {
                $0.append(request)
                return $0.count
            }
            if count == 1 { return .failure(URLError(.notConnectedToInternet)) }
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            return .response(response, url.path == "/mvp/intents/pending"
                             ? Self.noPendingIntents : Self.summary(available: false))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let model = MvpAccountViewModel(service: service, session: session)
        await model.load()
        guard case .unavailable = model.state else {
            Issue.record("Expected an unavailable account read.")
            return
        }
        await model.load()
        guard case let .loaded(summary) = model.state else {
            Issue.record("Expected a successful retry.")
            return
        }
        #expect(summary.status == .noAccount)
        #expect(summary.balanceMinor == nil)
        let captured = requests.withLock { $0 }
        #expect(captured.compactMap { $0.url?.path } == ["/mvp/account", "/mvp/account", "/mvp/intents/pending"])
        #expect(captured.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
    }

    @Test
    func authenticatedSummaryLoadsBeforeHistoryAndBlocksWritesDuringInitialLoad() async throws {
        let baseURL = URL(string: "https://mvp-summary-before-history.unit.test")!
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000020")!
        let accountSummary = Data("""
            {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584",
            "account":{"id":"\(accountID)","name":"Conta pessoal"},"legacyAccounts":[],"status":"available",
            "base":{"baseMinor":"0","coverageStart":"2026-01-01T12:00:00.000000Z","referenceZone":"UTC"},
            "balanceMinor":"0","revision":"1","asOf":"2026-01-01T12:01:00.000000Z"}
            """.utf8)
        let (historyRequests, historyContinuation) = AsyncStream<Void>.makeStream()
        URLProtocolStub.install(for: baseURL) { request in
            if request.url?.path.hasSuffix("/history") == true {
                historyContinuation.yield(())
                return .pending
            }
            let data = request.url?.path == "/mvp/account"
                ? accountSummary : Self.noPendingIntents
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            return .response(response, data)
        }
        defer {
            URLProtocolStub.reset(for: baseURL)
            historyContinuation.finish()
        }

        let (session, service) = makeService(baseURL)
        let model = MvpAccountViewModel(service: service, session: session)
        let load = Task { await model.load() }
        let historyStarted = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in historyRequests { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
        guard historyStarted else {
            load.cancel()
            await load.value
            Issue.record("Expected the account summary to precede history loading.")
            return
        }

        guard case let .loaded(summary) = model.state else {
            load.cancel()
            await load.value
            Issue.record("Expected the authenticated account summary to be available.")
            return
        }
        #expect(summary.balanceMinor == "0")
        #expect(model.busy)
        #expect(!model.canWrite)

        load.cancel()
        await load.value
    }

    @Test
    func foregroundKeepsHistoryUntilTheAccountRevisionChanges() async throws {
        let baseURL = URL(string: "https://mvp-foreground-\(UUID()).unit.test")!
        let offline = Mutex(false)
        let revision = Mutex("1")
        let histories = Mutex(0)
        URLProtocolStub.install(for: baseURL) { request in
            let url = try #require(request.url)
            if offline.withLock({ $0 }) { return .failure(URLError(.notConnectedToInternet)) }
            let current = revision.withLock { $0 }
            let summary = """
                {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584",
                "account":{"id":"6f10167d-4b3d-4dd4-8de3-100000000020","name":"Conta pessoal"},
                "legacyAccounts":[],"status":"available","revision":"\(current)","balanceMinor":"1000",
                "asOf":"2026-01-01T12:01:00.000000Z"}
                """
            let data: Data
            switch url.path {
            case "/mvp/intents/pending": data = Self.noPendingIntents
            case let path where path.hasSuffix("/history"):
                histories.withLock { $0 += 1 }
                data = Data("{\"summary\":\(summary),\"entries\":[],\"nextCursor\":\"cursor-\(current)\"}".utf8)
            default: data = Data(summary.utf8)
            }
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return .response(response, data)
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let model = MvpAccountViewModel(service: service, session: session)
        await model.load()
        #expect(model.nextCursor == "cursor-1")
        await model.load(keepSelection: true, foreground: true)
        #expect(histories.withLock { $0 } == 1)

        offline.withLock { $0 = true }
        await model.load(keepSelection: true, foreground: true)
        guard case let .loaded(previous) = model.state else {
            Issue.record("The last authenticated summary disappeared on a network failure.")
            return
        }
        #expect(previous.revision == "1")
        #expect(model.nextCursor == "cursor-1")
        #expect(model.refreshFailed)
        #expect(!model.canWrite)

        offline.withLock { $0 = false }
        revision.withLock { $0 = "2" }
        await model.load(keepSelection: true, foreground: true)
        #expect(histories.withLock { $0 } == 2)
        #expect(model.nextCursor == "cursor-2")
        #expect(!model.refreshFailed)
        #expect(model.canWrite)
    }

    @Test
    func accountLoadSendsCivilHistoryFiltersInTheAccountZone() async throws {
        let baseURL = URL(string: "https://mvp-history.unit.test")!
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000001")!
        let requests = Mutex<[URLRequest]>([])
        let summary = """
            {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584","account":{"id":"\(accountID)","name":"Conta pessoal"},
            "legacyAccounts":[],"status":"available","base":{"baseMinor":"0","coverageStart":"2026-01-01T12:00:00.000000Z","referenceZone":"America/Sao_Paulo"},
            "balanceMinor":"0","revision":"1","asOf":"2026-01-01T12:01:00.000000Z"}
            """
        let recentEntry = """
            {"id":"6f10167d-4b3d-4dd4-8de3-100000000004","type":"expense","amountMinor":"100",
            "description":"Compra recente","occurredAt":"2026-01-01T12:00:00.000000Z","occurrenceDay":null,
            "occurrenceZone":null,"auditAction":null,"coverage":"covered","createdAt":"2026-01-01T12:00:00.000000Z"}
            """
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            let hasSearch = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.contains(where: { $0.name == "search" }) == true
            let entries = hasSearch ? "[]" : "[\(recentEntry)]"
            let data = request.url?.path == "/mvp/account"
                ? Data(summary.utf8)
                : Data("{\"summary\":\(summary),\"entries\":\(entries),\"nextCursor\":null}".utf8)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return .response(response, url.path == "/mvp/intents/pending" ? Self.noPendingIntents : data)
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = MvpAccountViewModel(service: service, session: session, store: MvpIntentStore(root: root))
        model.historySearch = "  Café 20%  "
        model.historyType = .expense
        model.historyStartDate = Date(timeIntervalSince1970: 1_767_251_200)
        await model.load()

        let historyRequest = try #require(requests.withLock { captured in
            captured.first { request in
                guard request.url?.path.hasSuffix("/history") == true else { return false }
                return URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                    .queryItems?.contains(where: { $0.name == "search" }) == true
            }
        })
        let items = URLComponents(url: try #require(historyRequest.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        #expect(query["search"] == "Café 20%")
        #expect(query["startDate"] == "2026-01-01")
        #expect(query["type"] == "expense")
        #expect(query["cursor"] == nil)
        #expect(model.entries.isEmpty)
        #expect(model.recentHistoryAvailable)
        #expect(model.recentEntries.compactMap(\.description) == ["Compra recente"])
    }

    @Test(arguments: [true, false])
    func homeRecentMovementsAreHiddenWhenFilteredSnapshotChanged(filterBeforeLoading: Bool) async throws {
        let baseURL = URL(string: "https://mvp-history-snapshot-\(filterBeforeLoading).unit.test")!
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000005")!
        let requests = Mutex<[URLRequest]>([])
        let summary = """
            {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584","account":{"id":"\(accountID)","name":"Conta pessoal"},
            "legacyAccounts":[],"status":"available","base":{"baseMinor":"0","coverageStart":"2026-01-01T12:00:00.000000Z","referenceZone":"UTC"},
            "balanceMinor":"0","revision":"1","asOf":"2026-01-01T12:01:00.000000Z"}
            """
        let newerSummary = summary.replacingOccurrences(of: "\"revision\":\"1\"", with: "\"revision\":\"2\"")
        let recentEntry = """
            {"id":"6f10167d-4b3d-4dd4-8de3-100000000006","type":"expense","amountMinor":"100",
            "description":"Compra recente","occurredAt":"2026-01-01T12:00:00.000000Z","occurrenceDay":null,
            "occurrenceZone":null,"auditAction":null,"coverage":"covered","createdAt":"2026-01-01T12:00:00.000000Z"}
            """
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            let hasSearch = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.contains(where: { $0.name == "search" }) == true
            let responseSummary = hasSearch ? newerSummary : summary
            let entries = hasSearch ? "[]" : "[\(recentEntry)]"
            let data = request.url?.path == "/mvp/account"
                ? Data(summary.utf8)
                : Data("{\"summary\":\(responseSummary),\"entries\":\(entries),\"nextCursor\":null}".utf8)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return .response(response, url.path == "/mvp/intents/pending" ? Self.noPendingIntents : data)
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let model = MvpAccountViewModel(service: service, session: session)
        if filterBeforeLoading { model.historySearch = "compra" }
        await model.load()
        if !filterBeforeLoading {
            #expect(model.recentEntries.count == 1)
            model.historySearch = "compra"
            await model.applyHistoryFilters(in: TimeZone(secondsFromGMT: 0)!)
        }

        guard case let .loaded(account) = model.state else {
            Issue.record("Expected the filtered account snapshot.")
            return
        }
        #expect(account.revision == "2")
        #expect(model.entries.isEmpty)
        #expect(model.recentEntries.isEmpty)
        #expect(!model.recentHistoryAvailable)
    }

    @Test
    func failedHistoryPageCanBeRetriedWithoutLeavingTheMovementsTabInError() async throws {
        let baseURL = URL(string: "https://mvp-history-page.unit.test")!
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000003")!
        let pageAttempts = Mutex(0)
        let summary = """
            {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584","account":{"id":"\(accountID)","name":"Conta pessoal"},
            "legacyAccounts":[],"status":"available","base":{"baseMinor":"0","coverageStart":"2026-01-01T12:00:00.000000Z","referenceZone":"UTC"},
            "balanceMinor":"0","revision":"1","asOf":"2026-01-01T12:01:00.000000Z"}
            """
        URLProtocolStub.install(for: baseURL) { request in
            let data: Data
            if request.url?.path == "/mvp/account" {
                data = Data(summary.utf8)
            } else if URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.contains(where: { $0.name == "cursor" }) == true {
                let attempt = pageAttempts.withLock { count in
                    count += 1
                    return count
                }
                if attempt == 1 { return .failure(URLError(.timedOut)) }
                data = Data("{\"summary\":\(summary),\"entries\":[],\"nextCursor\":null}".utf8)
            } else {
                data = Data("{\"summary\":\(summary),\"entries\":[],\"nextCursor\":\"next-page\"}".utf8)
            }
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return .response(response, url.path == "/mvp/intents/pending" ? Self.noPendingIntents : data)
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let model = MvpAccountViewModel(service: service, session: session)
        await model.load()
        #expect(model.nextCursor == "next-page")

        await model.loadMore()
        #expect(model.historyMessage != nil)
        #expect(model.nextCursor == "next-page")

        await model.loadMore()
        #expect(model.historyMessage == nil)
        #expect(model.nextCursor == nil)
    }

    @Test(arguments: [MvpIntent.Operation.recovery, .audit])
    func unresolvedIntentIsPreservedAndNeverResubmitted(operation: MvpIntent.Operation) async throws {
        let baseURL = URL(string: "https://mvp-unresolved-\(UUID().uuidString).unit.test")!
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000002")!
        let principalID = UUID(uuidString: "7a6ac2d9-2904-4002-88e1-7a472365a584")!
        let requests = Mutex<[URLRequest]>([])
        let summary = Data("""
            {"principalId":"\(principalID)","account":{"id":"\(accountID)","name":"Conta pessoal"},
            "legacyAccounts":[],"status":"available","base":{"baseMinor":"0","coverageStart":"2026-01-01T12:00:00.000000Z","referenceZone":"UTC"},
            "balanceMinor":"0","revision":"1","asOf":"2026-01-01T12:01:00.000000Z"}
            """.utf8)
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            let data = request.url?.path == operation.rawValue + "/receipt"
                ? Data(#"{"receipt":null}"#.utf8)
                : (request.url?.path == "/mvp/account" ? summary : Data("{\"summary\":\(String(decoding: summary, as: UTF8.self)),\"entries\":[],\"nextCursor\":null}".utf8))
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return .response(response, data)
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MvpIntentStore(root: root)
        let intent = MvpIntent(
            environment: service.environmentID, principalID: principalID, accountID: accountID,
            operation: operation, key: UUID(), body: Data("""
              {"accountId":"\(accountID)","targetId":"\(accountID)","reason":"Fictitious review",
               "action":"withdraw_attribution","expectedRevision":"1"}
              """.utf8)
        )
        try await store.save(intent)

        let model = MvpAccountViewModel(service: service, session: session, store: store)
        await model.load(recover: true)

        #expect(!model.canWrite)
        #expect(model.message == String(localized: "A confirmação está pendente. O envio original continua protegido no dispositivo."))
        #expect(requests.withLock {
            $0.filter { $0.httpMethod == "POST" }.map { $0.url?.path } == [operation.rawValue + "/receipt"]
        })
        try await store.remove(intent)
    }

    @Test
    func serverReservationRestoresLostLocalStateAndLostReserveReplyIsRetriedExplicitly() async throws {
        let baseURL = URL(string: "https://mvp-remote-intent-\(UUID().uuidString).unit.test")!
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000002")!
        let principalID = UUID(uuidString: "7a6ac2d9-2904-4002-88e1-7a472365a584")!
        let key = UUID(uuidString: "5f83d6fc-2e8b-4cbc-aab5-4db3756fbc06")!
        let transactionID = UUID(uuidString: "16da67da-67b4-4986-bd20-0246d9afc0aa")!
        let requests = Mutex<[URLRequest]>([])
        let reservationCount = Mutex(0)
        let pendingReadCount = Mutex(0)
        let summary = """
            {"principalId":"\(principalID)","account":{"id":"\(accountID)","name":"Conta pessoal"},
            "legacyAccounts":[],"status":"available","base":{"baseMinor":"0","coverageStart":"2026-01-01T12:00:00.000000Z","referenceZone":"UTC"},
            "balanceMinor":"0","revision":"1","asOf":"2026-01-01T12:01:00.000000Z"}
            """
        let receipt = """
            {"id":"\(transactionID)","accountId":"\(accountID)","type":"expense","amountMinor":"123",
            "currency":"BRL","description":null,"occurredAt":"2026-01-01T12:30:00.000000Z",
            "createdAt":"2026-01-01T12:31:00.000000Z"}
            """
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            let url = try #require(request.url)
            let data: String
            let status: Int
            switch url.path {
            case "/mvp/account":
                data = summary
                status = 200
            case "/mvp/account/\(accountID.uuidString)/history":
                data = "{\"summary\":\(summary),\"entries\":[],\"nextCursor\":null}"
                status = 200
            case "/mvp/intents/pending":
                let attempt = pendingReadCount.withLock { count in count += 1; return count }
                if attempt == 1 { return .failure(URLError(.timedOut)) }
                data = """
                    {"intents":[{"intentKey":"\(key)","operation":"mvp.transactions.register",
                    "targetId":"\(accountID)","terms":{"accountId":"\(accountID)","expectedRevision":"1",
                    "type":"expense","amountMinor":"123","currency":"BRL","description":null,
                    "occurredAt":"2026-01-01T12:30:00.000000Z","clientMutationId":"0d8a6b33-3733-42cc-9c23-793b768d85cc"},
                    "status":"reserved","reservedAt":"2026-12-03T12:00:00.000000Z",
                    "expiresAt":"2027-01-02T12:00:00.000000Z","terminalAt":null}]}
                    """
                status = 200
            case "/mvp/transactions/receipt":
                data = #"{"receipt":null}"#
                status = 200
            case "/mvp/transactions/reserve":
                let attempt = reservationCount.withLock { count in count += 1; return count }
                if attempt == 1 { return .failure(URLError(.networkConnectionLost)) }
                data = #"{"intent":{"status":"reserved"}}"#
                status = 200
            case "/mvp/transactions":
                data = receipt
                status = 201
            default:
                data = "{\"summary\":\(summary),\"entries\":[],\"nextCursor\":null}"
                status = 200
            }
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            return .response(response, Data(data.utf8))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MvpIntentStore(root: root)
        let model = MvpAccountViewModel(service: service, session: session, store: store)
        await model.load()
        #expect(pendingReadCount.withLock { $0 } == 1)
        #expect(!model.canWrite)
        #expect(!model.hasPendingTransaction)
        await model.load(recover: true)

        #expect(model.hasPendingTransaction)
        #expect(!model.canWrite)
        #expect(try await store.load(environment: service.environmentID, principalID: principalID)?.key == key)
        #expect(requests.withLock { $0.filter { $0.httpMethod == "POST" }.map { $0.url?.path } == ["/mvp/transactions/receipt"] })

        await model.resubmitPendingIntent()
        #expect(model.hasPendingTransaction)
        #expect(requests.withLock { !$0.contains { $0.url?.path == "/mvp/transactions" } })

        await model.resubmitPendingIntent()
        #expect(!model.hasPendingTransaction)
        #expect(model.confirmedID == transactionID)
        let posts = requests.withLock { $0.filter { $0.httpMethod == "POST" } }
        let retries = posts.filter { $0.url?.path == "/mvp/transactions/reserve" }
        try #require(retries.count == 2)
        #expect(retries[0].value(forHTTPHeaderField: "Idempotency-Key") == key.uuidString)
        #expect(retries[1].value(forHTTPHeaderField: "Idempotency-Key") == key.uuidString)
        #expect(retries[0].httpBody == retries[1].httpBody)
        #expect(posts.filter { $0.url?.path == "/mvp/transactions" }.count == 1)
    }

    @Test
    func serverCheckReservationRestoresItsTargetAndOriginalTerms() throws {
        let accountID = UUID(uuidString: "6f10167d-4b3d-4dd4-8de3-100000000002")!
        let principalID = UUID(uuidString: "7a6ac2d9-2904-4002-88e1-7a472365a584")!
        let key = UUID(uuidString: "5f83d6fc-2e8b-4cbc-aab5-4db3756fbc06")!
        let serverIntent = try JSONDecoder().decode(MvpServerIntent.self, from: Data("""
            {"intentKey":"\(key)","operation":"mvp.check.confirm","targetId":"\(accountID)",
            "terms":{"accountId":"\(accountID)","observedMinor":"9000",
            "referenceAt":"2026-01-02T12:00:00.000000Z","expectedRevision":"2"},"status":"reserved"}
            """.utf8))

        let restored = try serverIntent.restore(environment: "unit-test", principalID: principalID)
        let terms = try #require(JSONSerialization.jsonObject(with: restored.body) as? [String: String])

        #expect(restored.key == key)
        #expect(restored.accountID == accountID)
        #expect(restored.operation.rawValue == MvpIntent.Operation.check.rawValue)
        #expect(terms["accountId"] == accountID.uuidString)
        #expect(terms["observedMinor"] == "9000")
        #expect(terms["expectedRevision"] == "2")
    }

    @Test
    func previousGenerationCannotUseReplacedSession() async {
        let baseURL = URL(string: "https://mvp-generation.unit.test")!
        let observed = Mutex(false)
        URLProtocolStub.install(for: baseURL) { _ in
            observed.withLock { $0 = true }
            return .failure(URLError(.resourceUnavailable))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let (session, service) = makeService(baseURL)
        let previous = await session.currentGeneration()
        await session.invalidate()
        await #expect(throws: CancellationError.self) {
            _ = try await service.read(generation: previous)
        }
        #expect(!observed.withLock { $0 })
    }

    @Test
    func amountsUseExactSignedCents() {
        #expect(MvpAccountViewModel.parseMinor("0") == 0)
        #expect(MvpAccountViewModel.parseMinor("900,25") == 90_025)
        #expect(MvpAccountViewModel.parseMinor("-0.5") == -50)
        #expect(MvpAccountViewModel.parseMinor("-92233720368547758,08") == Int64.min)
        #expect(MvpAccountViewModel.parseMinor("92233720368547758,08") == nil)
        #expect(MvpAccountViewModel.parseMinor("1,234") == nil)
        #expect(MvpAccountViewModel.money("-9223372036854775809", locale: Locale(identifier: "pt_BR"))
            .filter { !$0.isWhitespace } == "-R$92.233.720.368.547.758,09")
    }

    private nonisolated static let noPendingIntents = Data(#"{"intents":[]}"#.utf8)

    private nonisolated static func summary(available: Bool) -> Data {
        if available {
            Data("""
                {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584","account":null,
                "legacyAccounts":[],"status":"available","base":null,"balanceMinor":"-5500",
                "revision":"1","asOf":"2026-11-01T12:01:00.000000Z"}
                """.utf8)
        } else {
            Data("""
                {"principalId":"7a6ac2d9-2904-4002-88e1-7a472365a584","account":null,
                "legacyAccounts":[],"status":"no_account","base":null,"balanceMinor":null,
                "revision":null,"asOf":"2026-11-01T12:00:00.000000Z"}
                """.utf8)
        }
    }

    private func makeService(_ baseURL: URL) -> (AuthenticationSession, MvpAccountService) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let transport = URLSession(configuration: configuration)
        let session = AuthenticationSession(
            service: AuthenticationService(apiClient: APIClient(baseURL: baseURL, session: transport)),
            credentialStore: MvpTestCredentialStore()
        )
        let service = MvpAccountService(
            apiClient: APIClient(baseURL: baseURL, session: transport, authenticationSession: session)
        )
        return (session, service)
    }
}

private actor MvpTestCredentialStore: CredentialStoring {
    func load() async throws -> AuthTokens? {
        AuthTokens(
            accessToken: "fictitious-access", refreshToken: "fictitious-refresh",
            tokenType: "Bearer", expiresIn: 900
        )
    }
    func save(_ tokens: AuthTokens) async throws {}
    func delete() async throws {}
}
