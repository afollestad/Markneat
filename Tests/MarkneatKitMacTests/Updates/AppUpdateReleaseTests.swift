import Foundation
import Testing

@testable import MarkneatKit
@testable import MarkneatKitMac
import MarkneatTestSupport

/// Reading GitHub's release list, and downloading and verifying the chosen asset, against `StubURLProtocol`.
struct AppUpdateReleaseTests {
    @Test
    func versionsParseTagsAndCompareNumerically() throws {
        #expect(AppUpdateVersion(string: "v1.2.3")?.description == "1.2.3")
        #expect(AppUpdateVersion(string: "1.2") == nil)
        #expect(AppUpdateVersion(string: "1.2.3-beta") == nil)
        #expect(try #require(AppUpdateVersion(string: "0.9.10")) < #require(AppUpdateVersion(string: "0.10.0")))
    }

    /// Only the newest stable release must carry the asset; older ones still contribute notes.
    @Test
    func theHighestStableReleaseIsChosenAndOlderOnesContributeNotes() throws {
        let data = ReleaseJSON.data([
            ReleaseJSON.release("v0.3.0", prerelease: true),
            ReleaseJSON.release("v0.4.0", draft: true),
            ReleaseJSON.release("v0.1.0", asset: nil),
            ReleaseJSON.release("v0.2.0"),
            ReleaseJSON.release("nightly")
        ])

        guard case .installable(let feed) = GitHubAppUpdateReleaseClient.decode(data) else {
            Issue.record("Expected a release")
            return
        }
        #expect(feed.latestRelease.tagName == "v0.2.0")
        #expect(feed.releaseNotes.map(\.tagName) == ["v0.2.0", "v0.1.0"])
        #expect(feed.latestRelease.asset.digest.sha256HexDigest == String(repeating: "ab", count: 32))
    }

    @Test
    func theChosenReleaseMustCarryAVerifiableAsset() {
        func reason(_ release: [String: Any]) -> AppUpdateUnavailableReason? {
            if case .unavailable(let reason) = GitHubAppUpdateReleaseClient.decode(ReleaseJSON.data([release])) {
                return reason
            }
            return nil
        }

        #expect(reason(ReleaseJSON.release("v1.0.0", asset: "Other.zip")) == .missingAsset(expectedName: "Markneat.app.zip"))
        #expect(reason(ReleaseJSON.release("v1.0.0", digest: nil)) == .missingAssetDigest(expectedName: "Markneat.app.zip"))
        #expect(reason(ReleaseJSON.release("v1.0.0", digest: "md5:abc")) == .invalidAssetDigest("md5:abc"))
        #expect(reason(ReleaseJSON.release("nightly")) == .malformedVersion("nightly"))
        #expect(GitHubAppUpdateReleaseClient.decode(ReleaseJSON.data([])) == .unavailable(.noRelease))
    }

    /// An unchanged list comes back 304 against the last ETag, which GitHub doesn't count against the rate limit.
    @Test
    func repeatChecksAreConditionalOnTheLastETag() async throws {
        let host = StubURLProtocol.register { request in
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" {
                return .response(status: 304)
            }
            return .response(status: 200, headers: ["ETag": "\"v1\""], body: ReleaseJSON.data([ReleaseJSON.release("v1.0.0")]))
        }
        let client = GitHubAppUpdateReleaseClient(
            releasesURL: try #require(URL(string: "https://\(host)/releases")),
            sessionConfiguration: StubURLProtocol.configuration(),
            userAgent: "Markneat/0.1.0"
        )

        let first = await client.latestRelease()
        let second = await client.latestRelease()

        #expect(first == second)
        guard case .installable(let feed) = second else {
            Issue.record("Expected the cached release, got \(second)")
            return
        }
        #expect(feed.latestRelease.tagName == "v1.0.0")
        let requests = StubURLProtocol.requests(to: host)
        #expect(requests.map { $0.value(forHTTPHeaderField: "If-None-Match") } == [nil, "\"v1\""])
        #expect(requests.first?.value(forHTTPHeaderField: "User-Agent") == "Markneat/0.1.0")
    }

    @Test
    func rateLimitsAndMissingRepositoriesAreReported() async throws {
        let limited = StubURLProtocol.register { _ in
            .response(status: 403, headers: ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "2000000000"])
        }
        let missing = StubURLProtocol.register { _ in .response(status: 404) }
        func check(_ host: String) async throws -> AppUpdateReleaseLookupResult {
            await GitHubAppUpdateReleaseClient(
                releasesURL: try #require(URL(string: "https://\(host)/releases")),
                sessionConfiguration: StubURLProtocol.configuration(),
                userAgent: "Markneat"
            ).latestRelease()
        }

        #expect(try await check(limited) == .unavailable(.rateLimited(resetDate: Date(timeIntervalSince1970: 2_000_000_000))))
        #expect(try await check(missing) == .unavailable(.noRelease))
    }

    // MARK: - Downloading

    @Test
    func aDownloadIsVerifiedAndNeverCachedEvenAcrossTheRedirect() async throws {
        let bytes = Data("the update".utf8)
        let cdn = StubURLProtocol.register { _ in .response(status: 200, body: bytes) }
        let origin = StubURLProtocol.register { _ in .redirect(location: URL(string: "https://\(cdn)/asset")!) }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let downloader = URLSessionAppUpdateDownloader(
            temporaryDirectory: folder.url,
            sessionConfiguration: StubURLProtocol.configuration(),
            userAgent: "Markneat"
        )
        let progress = ProgressLog()

        let zip = try await downloader.download(release: stubRelease("1.0.0", servedFrom: origin, bytes: bytes)) { await progress.append($0) }

        #expect(try Data(contentsOf: zip) == bytes)
        let progressValues = await progress.values
        #expect(progressValues.first == 0)
        #expect(progressValues.last == 1)
        for request in StubURLProtocol.requests(to: origin) + StubURLProtocol.requests(to: cdn) {
            #expect(request.cachePolicy == .reloadIgnoringLocalCacheData, "\(request)")
            #expect(request.value(forHTTPHeaderField: "Cache-Control") == "no-cache", "\(request)")
            #expect(request.value(forHTTPHeaderField: "Pragma") == "no-cache", "\(request)")
        }
        #expect(StubURLProtocol.requests(to: cdn).count == 1)
    }

    @Test
    func aDigestMismatchIsRejectedAndLeavesNothingBehind() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let host = StubURLProtocol.register { _ in .response(status: 200, body: Data("tampered!!".utf8)) }
        let downloader = URLSessionAppUpdateDownloader(
            temporaryDirectory: folder.url,
            sessionConfiguration: StubURLProtocol.configuration(),
            userAgent: "Markneat"
        )

        let error = await #expect(throws: AppUpdateFailure.self) {
            _ = try await downloader.download(release: stubRelease("1.0.0", servedFrom: host, bytes: Data("the update".utf8))) { _ in }
        }
        #expect(error?.message.contains("SHA-256") == true, "\(String(describing: error))")
        let leftovers = try FileManager.default.subpathsOfDirectory(atPath: folder.url.appendingPathComponent("MarkneatUpdates").path)
        #expect(leftovers.isEmpty, "\(leftovers)")
    }

    /// A task that ends before `run` waits on it, as one cancelled before it started does, still ends the run.
    @Test(.timeLimit(.minutes(5)))
    func aTaskThatEndsBeforeItsRunStillEndsIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let host = StubURLProtocol.register { _ in .response(status: 200) }
        let delegate = AssetDownloadDelegate(destination: folder.url.appendingPathComponent("Markneat.app.zip"), expectedSize: nil) { _ in }
        let session = URLSession(configuration: StubURLProtocol.configuration())
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: try #require(URL(string: "https://\(host)/asset")))

        delegate.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))

        await #expect(throws: CancellationError.self) { try await delegate.run(task) }
        #expect(StubURLProtocol.requests(to: host).isEmpty)
    }

    @Test
    func anHTTPErrorFailsTheDownload() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let host = StubURLProtocol.register { _ in .response(status: 500) }
        let downloader = URLSessionAppUpdateDownloader(
            temporaryDirectory: folder.url,
            sessionConfiguration: StubURLProtocol.configuration(),
            userAgent: "Markneat"
        )

        let error = await #expect(throws: AppUpdateFailure.self) {
            _ = try await downloader.download(release: stubRelease("1.0.0", servedFrom: host, bytes: Data("x".utf8))) { _ in }
        }
        #expect(error?.message.contains("HTTP 500") == true, "\(String(describing: error))")
    }
}

private actor ProgressLog {
    private(set) var values: [Double] = []

    func append(_ value: Double) {
        values.append(value)
    }
}
