import Foundation
import Testing
@testable import Lenver

struct OfxDocumentTests {
    @Test @MainActor
    func documentSessionGenerationTracksAuthentication() async throws {
        let session = AuthenticationSession(
            service: ControlledAuthenticationService(), credentialStore: SyntheticDocumentCredentialStore()
        )
        let model = AuthenticationViewModel(
            session: session, appleProvider: AppleAuthorizationProvider(isEnabled: false)
        )
        await model.restore()
        #expect(model.documentSessionGeneration == 0)
        await model.logout()
        #expect(model.documentSessionGeneration == nil)
        model.email = "synthetic@example.test"
        model.password = "synthetic-password"
        await model.login()
        #expect(model.documentSessionGeneration == 2)
    }

    @Test
    func removesOnlyTheDeliveredInboxCopy() throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let inbox = documents.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let file = inbox.appending(path: UUID().uuidString + ".ofx")
        try Data("<OFX/>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        OfxDeliveredFileCleanup.removeCopy(at: file)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
    }

    @Test
    func readsBoundedUTF8AndRejectsInvalidFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "synthetic.ofx")

        try Data("\u{FEFF}<OFX/>".utf8).write(to: file)
        #expect(try OfxDocumentReader.read(at: file) == "<OFX/>")
        OfxDeliveredFileCleanup.removeCopy(at: file)
        #expect(FileManager.default.fileExists(atPath: file.path()))
        try Data(repeating: 65, count: OfxDocumentReader.maximumFileSize).write(to: file)
        #expect(try OfxDocumentReader.read(at: file).utf8.count == OfxDocumentReader.maximumFileSize)
        try Data(repeating: 65, count: OfxDocumentReader.maximumFileSize + 1).write(to: file)
        #expect(throws: OfxDocumentReadError.tooLarge) { try OfxDocumentReader.read(at: file) }
        try Data([0xff, 0xfe]).write(to: file)
        #expect(throws: OfxDocumentReadError.unreadable) { try OfxDocumentReader.read(at: file) }
        try Data(" \n".utf8).write(to: file)
        #expect(throws: OfxDocumentReadError.empty) { try OfxDocumentReader.read(at: file) }
        #expect(throws: OfxDocumentReadError.unsupportedType) {
            try OfxDocumentReader.read(at: directory.appending(path: "synthetic.txt"))
        }
        #expect(throws: OfxDocumentReadError.unsupportedType) {
            try OfxDocumentReader.read(at: URL(string: "https://example.test/synthetic.ofx")!)
        }
    }

    @Test @MainActor
    func inboxSeparatesSessionsAndExpiresWithoutWritingFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "synthetic.ofx")
        try Data("<OFX/>".utf8).write(to: file)
        let session = AuthenticationSession(
            service: AuthenticationService(apiClient: APIClient(
                baseURL: URL(string: "http://127.0.0.1:1")!, session: URLSession(configuration: .ephemeral)
            )),
            credentialStore: SyntheticDocumentCredentialStore()
        )
        var date = Date()
        let inbox = OfxDocumentInbox(lifetime: 300, now: { date })
        #expect(try await session.restore())
        let scope = OfxDocumentSession(generation: 0, environmentID: "synthetic")
        let firstRead = inbox.receive(file, context: .authenticated(scope), session: session)
        let secondRead = inbox.receive(file, context: .authenticated(scope), session: session)
        await firstRead?.value
        await secondRead?.value
        let first = try #require(inbox.pendingIDs.first)
        #expect(inbox.automaticID == first)
        #expect(inbox.take(first, session: .init(generation: 99, environmentID: "synthetic")) == nil)
        let remaining = try #require(inbox.pendingIDs.first)
        #expect(inbox.take(remaining, session: scope)?.document.source == "<OFX/>")

        await inbox.receive(file, context: .authenticated(scope), session: session)?.value
        let second = try #require(inbox.pendingIDs.first)
        date.addTimeInterval(301)
        #expect(inbox.take(second, session: scope) == nil)
        inbox.clear()
        #expect(inbox.pendingIDs.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path()).count == 1)
    }

    @Test @MainActor
    func signedOutReceiptRequiresAnExplicitChoice() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "synthetic.ofx")
        try Data("<OFX/>".utf8).write(to: file)
        let session = AuthenticationSession(
            service: AuthenticationService(apiClient: APIClient(
                baseURL: URL(string: "http://127.0.0.1:1")!, session: URLSession(configuration: .ephemeral)
            )),
            credentialStore: SyntheticDocumentCredentialStore(authenticated: false)
        )
        _ = try await session.restore()
        let inbox = OfxDocumentInbox()
        await inbox.receive(file, context: .signedOut(environmentID: "synthetic"), session: session)?.value
        #expect(inbox.pendingIDs.count == 1)
        #expect(inbox.automaticID == nil)
        let id = try #require(inbox.pendingIDs.first)
        let scope = OfxDocumentSession(generation: 1, environmentID: "synthetic")
        #expect(inbox.take(id, session: scope) == nil)
        #expect(inbox.take(id, session: scope, allowUnassigned: true)?.session == scope)
        inbox.clear()
        #expect(inbox.pendingIDs.isEmpty)
    }

    @Test(arguments: [false, true]) @MainActor
    func sessionTransitionDuringValidationCannotRepopulateInbox(signOut: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".ofx")
        try Data("<OFX/>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = AuthenticationSession(
            service: AuthenticationService(apiClient: APIClient(
                baseURL: URL(string: "http://127.0.0.1:1")!, session: URLSession(configuration: .ephemeral)
            )),
            credentialStore: SyntheticDocumentCredentialStore()
        )
        #expect(try await session.restore())
        let gate = DocumentValidationGate()
        let inbox = OfxDocumentInbox(isActive: { session, generation in
            await gate.suspend()
            return await session.hasActiveSession(generation: generation)
        })
        let read = inbox.receive(
            file, context: .authenticated(.init(generation: 0, environmentID: "synthetic")), session: session
        )
        await gate.waitForEntry()
        if signOut {
            _ = await session.signOutLocally()
        } else {
            inbox.clear()
        }
        gate.resume()
        await read?.value
        #expect(inbox.pendingIDs.isEmpty)
        #expect(inbox.errorMessage == nil)
    }

    @Test @MainActor
    func receivedDocumentsCannotMoveBetweenEnvironments() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".ofx")
        try Data("<OFX/>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = AuthenticationSession(
            service: AuthenticationService(apiClient: APIClient(
                baseURL: URL(string: "http://127.0.0.1:1")!, session: URLSession(configuration: .ephemeral)
            )),
            credentialStore: SyntheticDocumentCredentialStore()
        )
        #expect(try await session.restore())
        let inbox = OfxDocumentInbox()
        await inbox.receive(
            file, context: .authenticated(.init(generation: 0, environmentID: "first")), session: session
        )?.value
        let id = try #require(inbox.pendingIDs.first)
        #expect(inbox.take(id, session: .init(generation: 0, environmentID: "second")) == nil)
        #expect(inbox.pendingIDs.isEmpty)
    }
}

@MainActor
private final class DocumentValidationGate {
    private var entry: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation { continuation in
            release = continuation
            entry?.resume()
            entry = nil
        }
    }

    func waitForEntry() async {
        if release != nil { return }
        await withCheckedContinuation { entry = $0 }
    }

    func resume() {
        release?.resume()
        release = nil
    }
}

private actor SyntheticDocumentCredentialStore: CredentialStoring {
    private let authenticated: Bool
    init(authenticated: Bool = true) { self.authenticated = authenticated }
    func load() async throws -> AuthTokens? {
        authenticated ? AuthTokens(accessToken: "synthetic", refreshToken: "synthetic", tokenType: "Bearer", expiresIn: 900) : nil
    }
    func save(_ tokens: AuthTokens) async throws {}
    func delete() async throws {}
}
