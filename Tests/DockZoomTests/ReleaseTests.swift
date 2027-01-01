import CryptoKit
import XCTest
@testable import DockZoom

final class ReleaseTests: XCTestCase {
    func testOfflineAfterClockCorrectionStillWaitsAnHour() throws {
        let suite = "DockZoomClockCorrection." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var calls = 0
        let fetch: UpdateChecker.Request = { _, _, reply in
            calls += 1
            if calls == 1 {
                reply(.success(Data(#"{"tag_name":"v0.2.8","draft":false,"prerelease":false,"assets":[]}"#.utf8)))
            } else {
                reply(.failure(URLError(.notConnectedToInternet)))
            }
            return nil
        }
        let checker = UpdateChecker(defaults: defaults, now: { now }, request: fetch)
        checker.setAutomatic(true)
        now.addTimeInterval(-7200)
        checker.check(manual: false)
        XCTAssertEqual(calls, 2)
        let reopened = UpdateChecker(defaults: defaults, now: { now }, request: fetch)
        now.addTimeInterval(900)
        reopened.check(manual: false)
        XCTAssertEqual(calls, 2)
        now.addTimeInterval(2700)
        reopened.check(manual: false)
        XCTAssertEqual(calls, 3)
    }

    func testRestartDoesNotForgetFailedCheckBackoff() throws {
        let suite = "DockZoomRetry." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests = 0
        let offline: UpdateChecker.Request = { _, _, reply in
            requests += 1
            reply(.failure(URLError(.notConnectedToInternet)))
            return nil
        }
        let checker = UpdateChecker(defaults: defaults, request: offline)
        checker.setAutomatic(true)
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(checker.busy)
        XCTAssertNil(checker.lastCheck)
        let reopened = UpdateChecker(defaults: defaults, request: offline)
        reopened.check(manual: false)
        XCTAssertEqual(requests, 1, "A restart during backoff must not immediately repeat a failed check")
        reopened.setAutomatic(false)
        reopened.setAutomatic(true)
        XCTAssertEqual(requests, 2, "Explicitly turning automatic updates back on should check now")
    }

    func testExpiredRetryOverridesDailyScheduleAndSuccessResumesDailyChecks() throws {
        let suite = "DockZoomRetryClock." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var calls = 0
        var reply: ((Result<Data, Error>) -> Void)?
        let fetch: UpdateChecker.Request = { _, _, completion in
            calls += 1
            reply = completion
            return nil
        }
        let response = Data(#"{"tag_name":"v0.2.8","draft":false,"prerelease":false,"assets":[]}"#.utf8)
        let checker = UpdateChecker(defaults: defaults, now: { now }, request: fetch)
        checker.setAutomatic(true)
        try XCTUnwrap(reply)(.success(response))
        checker.check(manual: false, force: true)
        try XCTUnwrap(reply)(.failure(URLError(.notConnectedToInternet)))
        let restarted = UpdateChecker(defaults: defaults, now: { now }, request: fetch)
        now.addTimeInterval(3599)
        restarted.check(manual: false)
        XCTAssertEqual(calls, 2)
        now.addTimeInterval(1)
        restarted.check(manual: false)
        XCTAssertEqual(calls, 3)
        try XCTUnwrap(reply)(.success(response))
        now.addTimeInterval(3600)
        restarted.check(manual: false)
        XCTAssertEqual(calls, 3)
        restarted.check(manual: true)
        XCTAssertEqual(calls, 4)
        restarted.setAutomatic(false)
    }

    private func release(_ tag: String = "v0.3.0", prerelease: Bool = false, draft: Bool = false) -> DockRelease {
        let name = "DockZoom-0.3.0.dmg"
        let root = "https://github.com/Namelessying/DockZoom/releases/download/\(tag)/"
        return DockRelease(tag_name: tag, draft: draft, prerelease: prerelease, assets: [
            .init(name: name, browser_download_url: root + name, size: 7),
            .init(name: name + ".sig", browser_download_url: root + name + ".sig", size: 96)
        ])
    }

    func testOnlyANewerStableReleaseInTheExpectedRepositoryQualifies() {
        XCTAssertEqual(release().package(after: "0.2.8")?.version, "0.3.0")
        XCTAssertNil(release().package(after: "0.3.0"))
        XCTAssertNil(release().package(after: "0.3.1"))
        XCTAssertNil(release(prerelease: true).package(after: "0.2.8"))
        XCTAssertNil(release(draft: true).package(after: "0.2.8"))
        XCTAssertNil(release("v0.3.0-rc").package(after: "0.2.8"))
        var bad = release()
        bad.assets[0].browser_download_url = "https://example.com/DockZoom-0.3.0.dmg"
        XCTAssertNil(bad.package(after: "0.2.8"))
        bad = release()
        bad.assets.removeLast()
        XCTAssertNil(bad.package(after: "0.2.8"))
        bad = release()
        bad.assets[0].size = 500_000_000
        XCTAssertNil(bad.package(after: "0.2.8"))
    }

    func testPublisherSignatureBindsBothVersionAndDownloadedBytes() throws {
        let key = P256.Signing.PrivateKey()
        let contents = Data("fixture".utf8)
        let package = try XCTUnwrap(release().package(after: "0.2.8"))
        let signature = try key.signature(for: UpdateSignature.message(for: contents, version: "0.3.0"))
        let valid = signature.derRepresentation.base64EncodedData()
        let publicKey = key.publicKey.x963Representation
        XCTAssertTrue(package.verify(contents, signature: valid, publicKey: publicKey))
        XCTAssertFalse(package.verify(Data("changed".utf8), signature: valid, publicKey: publicKey))
        XCTAssertFalse(package.verify(contents, signature: Data(), publicKey: publicKey))
        XCTAssertFalse(package.verify(contents, signature: valid, publicKey: P256.Signing.PrivateKey().publicKey.x963Representation))
        let wrong = try key.signature(for: UpdateSignature.message(for: contents, version: "0.2.8"))
        XCTAssertFalse(package.verify(contents, signature: wrong.derRepresentation.base64EncodedData(), publicKey: publicKey))
    }

    func testDailyCheckHonorsManualOptOutAndClockCorrections() {
        let now = Date()
        XCTAssertFalse(UpdateSchedule.isDue(enabled: false, last: nil, now: now))
        XCTAssertTrue(UpdateSchedule.isDue(enabled: true, last: nil, now: now))
        XCTAssertFalse(UpdateSchedule.isDue(enabled: true, last: now.addingTimeInterval(-86399), now: now))
        XCTAssertTrue(UpdateSchedule.isDue(enabled: true, last: now.addingTimeInterval(-86401), now: now))
        XCTAssertTrue(UpdateSchedule.isDue(enabled: true, last: now.addingTimeInterval(86401), now: now))
    }

    func testOnlyHTTPSGitHubReleaseRedirectsAreAccepted() {
        XCTAssertTrue(ReleaseTransport.allowed(URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/test")))
        XCTAssertFalse(ReleaseTransport.allowed(URL(string: "http://github.com/asset")))
        XCTAssertFalse(ReleaseTransport.allowed(URL(string: "https://github.com.example.org/file")))
        XCTAssertFalse(ReleaseTransport.allowed(URL(string: "https://github.com@untrusted.example/")))
        XCTAssertFalse(ReleaseTransport.allowed(URL(string: "https://github.com:8043/asset")))
    }

    func testGitHubRefusalIsNotReportedAsUserCancellation() throws {
        let completed = expectation(description: "Rejected response")
        let transport = ReleaseTransport(limit: 1024) { result in
            switch result {
            case .success: XCTFail("A rate limit page is not a release")
            case .failure(let error): XCTAssertTrue(error.localizedDescription.contains("429"), "\(error)")
            }
            completed.fulfill()
        }
        let url = DockRelease.latestURL
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil))
        transport.urlSession(session, dataTask: task, didReceive: response) { XCTAssertEqual($0, .cancel) }
        task.cancel()
        transport.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        wait(for: [completed], timeout: 3)
    }

    func testAtomicSwapAndRollbackAfterOneComponentFails() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let components = ["Companion.app", "Main.app"]
        let txn = try UpdateTransaction(destination: folder, names: components)
        defer { txn.cleanUp() }
        for name in components {
            let current = folder.appendingPathComponent(name)
            try fm.createDirectory(at: current, withIntermediateDirectories: false)
            try Data("old".utf8).write(to: current.appendingPathComponent("version"))
        }
        let companion = txn.staging.appendingPathComponent(components[0])
        try fm.createDirectory(at: companion, withIntermediateDirectories: false)
        try Data("new".utf8).write(to: companion.appendingPathComponent("version"))
        XCTAssertThrowsError(try txn.apply())
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Companion.app/version")), "old")
        XCTAssertEqual(try String(contentsOf: companion.appendingPathComponent("version")), "new")
        try fm.copyItem(at: companion, to: txn.staging.appendingPathComponent(components[1]))
        try txn.apply()
        for name in components {
            XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name + "/version")), "new")
        }
        try txn.rollback()
        for name in components {
            XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name + "/version")), "old")
        }
    }

    func testAutomaticModeChecksImmediatelyThenWaitsAndIgnoresCancelledResponses() throws {
        let suite = "DockZoomUpdates." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests: [URL] = []
        var replies: [(Result<Data, Error>) -> Void] = []
        let checker = UpdateChecker(defaults: defaults, request: { url, _, reply in
            requests.append(url)
            replies.append(reply)
            return nil
        })
        let response = Data(#"{"tag_name":"v0.2.8","draft":false,"prerelease":false,"assets":[]}"#.utf8)
        XCTAssertFalse(checker.automatic)
        checker.check(manual: false)
        XCTAssertTrue(requests.isEmpty)
        checker.setAutomatic(true)
        XCTAssertEqual(requests, [DockRelease.latestURL])
        XCTAssertTrue(checker.busy)
        checker.check(manual: false)
        XCTAssertEqual(requests.count, 1)
        checker.setAutomatic(false)
        XCTAssertFalse(checker.busy)
        let cancelled = try XCTUnwrap(replies.first)
        cancelled(.success(response))
        XCTAssertNil(checker.lastCheck)
        checker.setAutomatic(true)
        XCTAssertEqual(requests.count, 2)
        let completed = try XCTUnwrap(replies.last)
        completed(.success(response))
        XCTAssertNotNil(checker.lastCheck)
        XCTAssertFalse(checker.busy)
        let reopened = UpdateChecker(defaults: defaults, request: { _, _, _ in
            XCTFail("Restarting too soon should not fetch the same release again")
            return nil
        })
        XCTAssertTrue(reopened.automatic)
        XCTAssertEqual(reopened.lastCheck, checker.lastCheck)
        reopened.check(manual: false)
        checker.check(manual: false)
        XCTAssertEqual(requests.count, 2)
    }

    func testChineseAndASCIIPackageNamesMustHaveOneMatchingSiblingSignature() {
        var candidate = release()
        let root = "https://github.com/Namelessying/DockZoom/releases/download/v0.3.0/"
        let name = "DockZoom-全套-0.3.0.dmg"
        let escaped = "DockZoom-%E5%85%A8%E5%A5%97-0.3.0.dmg"
        candidate.assets[0] = .init(name: name, browser_download_url: root + escaped, size: 500)
        XCTAssertNil(candidate.package(after: "0.2.8"), "A signature for a different file must not be used")
        candidate.assets[1] = .init(name: name + ".sig", browser_download_url: root + escaped + ".sig", size: 96)
        XCTAssertEqual(candidate.package(after: "0.2.8")?.imageURL.lastPathComponent, name)
        candidate.assets.append(candidate.assets[1])
        XCTAssertNil(candidate.package(after: "0.2.8"))
        candidate.assets.removeLast()
        candidate.assets[0].browser_download_url = root.replacingOccurrences(of: "v0.3.0", with: "v0.2.8") + escaped
        XCTAssertNil(candidate.package(after: "0.2.8"))
    }
}
