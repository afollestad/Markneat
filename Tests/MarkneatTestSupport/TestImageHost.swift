import Foundation
import Observation
import Synchronization

/// A made-up web host of a test's own, serving one image to `URLSession.shared` (which web images load through), so
/// they load without the network. While `holds` is set, each request waits unanswered until `release()`: a print or a
/// screen can be caught mid-load. `requests` counts the requests it has seen, observably, for `waitUntil`.
@MainActor
@Observable
public final class TestImageHost {
    public let host = "\(UUID().uuidString.lowercased()).test"
    public private(set) var requests = 0
    private let core: TestImageHostCore

    public init(serving data: Data, holds: Bool = false) {
        core = TestImageHostCore(data: data, holds: holds)
        core.onRequest = { [weak self] in
            Task { @MainActor in self?.requests += 1 }
        }
        TestImageHostProtocol.register(core, for: host)
    }

    /// An image's address on the host; every path serves the same image.
    public func url(_ name: String) -> URL {
        URL(string: "https://\(host)/\(name)")!
    }

    /// Answers every request held so far, and those to come.
    public func release() {
        core.release()
    }

    /// Stops serving: the host is no one's after the test.
    public func remove() {
        core.release()
        TestImageHostProtocol.unregister(host)
    }
}

/// The host's state, which the URL loading system's thread reads.
private final class TestImageHostCore: @unchecked Sendable {
    private struct State {
        var holds: Bool
        var held: [HeldRequest] = []
    }

    let data: Data
    /// Set once, before the host is registered.
    var onRequest: @Sendable () -> Void = {}
    private let state: Mutex<State>

    init(data: Data, holds: Bool) {
        self.data = data
        state = Mutex(State(holds: holds))
    }

    func received(_ request: HeldRequest) {
        onRequest()
        let answersNow = state.withLock { state in
            guard state.holds else {
                return true
            }
            state.held.append(request)
            return false
        }
        if answersNow {
            request.answer(with: data)
        }
    }

    func stopped(_ request: TestImageHostProtocol) {
        state.withLock { $0.held.removeAll { $0.request === request } }
    }

    func release() {
        let held = state.withLock { state in
            state.holds = false
            defer { state.held = [] }
            return state.held
        }
        held.forEach { $0.answer(with: data) }
    }
}

/// A request waiting for its answer, which goes back on the thread that started loading it, as URL loading expects.
private struct HeldRequest: @unchecked Sendable {
    let request: TestImageHostProtocol
    let thread: Thread

    func answer(with data: Data) {
        request.perform(#selector(TestImageHostProtocol.answer(_:)), on: thread, with: data, waitUntilDone: false)
    }
}

private final class TestImageHostProtocol: URLProtocol {
    private static let hosts = Mutex<[String: TestImageHostCore]>([:])
    /// Registered with the URL loading system once, for every host; it takes only requests to a registered host.
    private static let installed: Void = {
        URLProtocol.registerClass(TestImageHostProtocol.self)
    }()

    static func register(_ core: TestImageHostCore, for host: String) {
        _ = installed
        hosts.withLock { $0[host] = core }
    }

    static func unregister(_ host: String) {
        hosts.withLock { _ = $0.removeValue(forKey: host) }
    }

    private static func core(for request: URLRequest) -> TestImageHostCore? {
        request.url?.host.flatMap { host in hosts.withLock { $0[host] } }
    }

    override static func canInit(with request: URLRequest) -> Bool {
        core(for: request) != nil
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let core = Self.core(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        core.received(HeldRequest(request: self, thread: .current))
    }

    override func stopLoading() {
        Self.core(for: request)?.stopped(self)
    }

    @objc func answer(_ data: Data) {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
