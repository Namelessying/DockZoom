import AppKit
import CryptoKit
import XCTest
@testable import DockZoom

/// Exercises the real, signed DMG in a temporary applications folder. Neither
/// LaunchServices nor the live copy in /Applications is modified by this test.
final class UpdateIntegrationTests: XCTestCase {
    func testSignedInstallerAndSingleBackup() throws {
        guard let path = ProcessInfo.processInfo.environment["DOCKZOOM_TEST_DMG"] else {
            throw XCTSkip("Build with DOCKZOOM_SIGN_UPDATE=1 and supply DOCKZOOM_TEST_DMG")
        }
        let fm = FileManager.default
        let imageURL = URL(fileURLWithPath: path)
        let signatureURL = imageURL.appendingPathExtension("sig")
        let data = try Data(contentsOf: imageURL)
        let sig = try Data(contentsOf: signatureURL)
        let package = ReleasePackage(version: kDockZoomVersion, imageURL: imageURL, signatureURL: signatureURL,
                                     byteCount: data.count, signatureSize: sig.count)
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let referenceIcon = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Support/AppIcon.icns"))
        let destination = root.appendingPathComponent("Applications")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let main = destination.appendingPathComponent("DockZoom.app")
        for item in UpdateInstaller.components {
            let url = destination.appendingPathComponent(item.file)
            let build = imageURL.deletingLastPathComponent().appendingPathComponent(item.file)
            let declaredIcon = try XCTUnwrap(NSDictionary(contentsOf: build.appendingPathComponent("Contents/Info.plist"))?["CFBundleIconFile"] as? String)
            let file = build.appendingPathComponent("Contents/Resources/\(declaredIcon).icns")
            XCTAssertEqual(try Data(contentsOf: file), referenceIcon)
            XCTAssertNotNil(DockZoomIcon.load(from: build))
            try fm.copyItem(at: build, to: url)
            // A local fixture mimics the previous release with the same pinned public key.
            let info = url.appendingPathComponent("Contents/Info.plist")
            let dict = try XCTUnwrap(NSMutableDictionary(contentsOf: info))
            dict["CFBundleShortVersionString"] = "0.2.8"
            XCTAssertTrue(dict.write(to: info, atomically: true))
        }
        var damaged = data
        damaged[0] ^= 1
        XCTAssertThrowsError(try UpdateInstaller.prepare(image: damaged, signature: sig, package: package,
            destination: destination, currentBundle: main)) { error in
            guard case UpdateFailure.invalidSignature = error else { return XCTFail("wrong error \(error)") }
        }
        let txn = try UpdateInstaller.prepare(image: data, signature: sig, package: package,
                                              destination: destination, currentBundle: main)
        defer { txn.cleanUp() }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: txn.staging.path).sorted(),
                       UpdateInstaller.components.map(\.file).sorted())
        try txn.apply()
        for app in UpdateInstaller.components {
            try UpdateInstaller.validateBundle(destination.appendingPathComponent(app.file),
                                               component: app, version: kDockZoomVersion)
        }
        let backup = root.appendingPathComponent("Backup")
        try UpdateInstaller.saveBackup(txn, in: backup)
        try UpdateInstaller.saveBackup(txn, in: backup)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: backup.path), ["Previous.zip"])
        let unzipped = root.appendingPathComponent("Extracted")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", backup.appendingPathComponent("Previous.zip").path, unzipped.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        try txn.rollback()
        for item in UpdateInstaller.components {
            for directory in [destination, unzipped] {
                let url = directory.appendingPathComponent(item.file).appendingPathComponent("Contents/Info.plist")
                let old = try XCTUnwrap(NSDictionary(contentsOf: url))
                XCTAssertEqual(old["CFBundleShortVersionString"] as? String, "0.2.8")
            }
        }
        // A user may have installed only the main app. Updating must not add the optional utilities.
        let minimal = root.appendingPathComponent("Minimal")
        try fm.createDirectory(at: minimal, withIntermediateDirectories: false)
        let onlyMain = minimal.appendingPathComponent("DockZoom.app")
        try fm.copyItem(at: main, to: onlyMain)
        let mainOnly = try UpdateInstaller.prepare(image: data, signature: sig, package: package,
                                                   destination: minimal, currentBundle: onlyMain)
        defer { mainOnly.cleanUp() }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: mainOnly.staging.path), ["DockZoom.app"])
        try mainOnly.apply()
        try UpdateInstaller.validateBundle(onlyMain, component: XCTUnwrap(UpdateInstaller.components.last), version: kDockZoomVersion)
        try mainOnly.rollback()
        mainOnly.cleanUp()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: minimal.path), ["DockZoom.app"])
    }

    func testRealReleaseMetadataWithoutInstallingAnything() throws {
        guard ProcessInfo.processInfo.environment["DOCKZOOM_TEST_LATEST"] == "1" else {
            throw XCTSkip("Set DOCKZOOM_TEST_LATEST=1 to check GitHub via the production transport")
        }
        let done = expectation(description: "Release metadata")
        let task = ReleaseTransport(limit: 1024 * 1024) { result in
            defer { done.fulfill() }
            do {
                let release = try JSONDecoder().decode(DockRelease.self, from: result.get())
                let version = try XCTUnwrap(release.version)
                print("GitHub stable release v\(version)")
                XCTAssertFalse(release.draft)
                XCTAssertFalse(release.prerelease)
            } catch { XCTFail("Failed to retrieve release metadata: \(error)") }
        }.start(DockRelease.latestURL)
        defer { task.cancel() }
        wait(for: [done], timeout: 45)
    }
}
