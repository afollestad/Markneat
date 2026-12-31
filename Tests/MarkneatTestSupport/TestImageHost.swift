import Foundation
import Observation
import Synchronization

/// A made-up web host of a test's own, serving one image to `URLSession.shared` (which web images load through), so
/// they load without the network. While `holds` is set, each request waits unanswered until `release()`: a print or a
/// screen can be caught mid-load; `holdsEnd` sends the headers (with any `headers` given) and the body at once, but not
/// its end; `isOffline` fails each request as an unreachable server would, and `status` answers with another status.
/// `requests` counts the requests it has seen, observably, for `waitUntil`; `allowedCookies` says whether any took cookies.
@MainActor
@Observable
public final class TestImageHost {
    public let host = "\(UUID().uuidString.lowercased()).test"
    public private(set) var requests = 0
    private let core: TestImageHostCore

    /// What every path serves from the next request on.
    public var serving: Data {
        get { core.data }
        set { core.data = newValue }
    }

    /// Whether requests from now on fail with no answer, as they do offline.
    public var isOffline: Bool {
        get { core.isOffline }
        set { core.isOffline = newValue }
    }

    /// The status requests from now on are answered with.
    public var status: Int {
        get { core.status }
        set { core.status = newValue }
    }

    public var allowedCookies: Bool {
        core.allowedCookies
    }

    public init(serving data: Data, holds: Bool = false, holdsEnd: Bool = false, headers: [String: String] = [:]) {
        core = TestImageHostCore(data: data, holds: holds, holdsEnd: holdsEnd, headers: headers)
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
        var data: Data
        var isOffline = false
        var status = 200
        var allowedCookies = false
        var holds: Bool
        var holdsEnd: Bool
        var held: [HeldRequest] = []
    }

    let headers: [String: String]
    /// Set once, before the host is registered.
    var onRequest: @Sendable () -> Void = {}
    private let state: Mutex<State>

    var data: Data {
        get { state.withLock { $0.data } }
        set { state.withLock { $0.data = newValue } }
    }

    var isOffline: Bool {
        get { state.withLock { $0.isOffline } }
        set { state.withLock { $0.isOffline = newValue } }
    }

    var status: Int {
        get { state.withLock { $0.status } }
        set { state.withLock { $0.status = newValue } }
    }

    var allowedCookies: Bool {
        state.withLock { $0.allowedCookies }
    }

    init(data: Data, holds: Bool, holdsEnd: Bool, headers: [String: String]) {
        self.headers = headers
        state = Mutex(State(data: data, holds: holds, holdsEnd: holdsEnd))
    }

    func received(_ request: HeldRequest) {
        if request.request.request.httpShouldHandleCookies {
            state.withLock { $0.allowedCookies = true }
        }
        onRequest()
        guard !isOffline else {
            request.fail()
            return
        }
        let (data, holds, holdsEnd) = state.withLock { state in
            if state.holds || state.holdsEnd {
                state.held.append(request)
            }
            return (state.data, state.holds, state.holdsEnd)
        }
        if !holds {
            request.send(data, status: status, headers: headers)
        }
        if !holds, !holdsEnd {
            request.end()
        }
    }

    func stopped(_ request: TestImageHostProtocol) {
        state.withLock { $0.held.removeAll { $0.request === request } }
    }

    func release() {
        let (held, data, sent) = state.withLock { state in
            let sent = !state.holds
            state.holds = false
            state.holdsEnd = false
            defer { state.held = [] }
            return (state.held, state.data, sent)
        }
        for request in held {
            if !sent {
                request.send(data, status: status, headers: headers)
            }
            request.end()
        }
    }
}

/// A request waiting for its answer, which goes back on the thread that started loading it, as URL loading expects.
private struct HeldRequest: @unchecked Sendable {
    let request: TestImageHostProtocol
    let thread: Thread

    func send(_ data: Data, status: Int, headers: [String: String]) {
        let answer = Answer(data: data, status: status, headers: headers)
        request.perform(#selector(TestImageHostProtocol.send(_:)), on: thread, with: answer, waitUntilDone: false)
    }

    func end() {
        request.perform(#selector(TestImageHostProtocol.end), on: thread, with: nil, waitUntilDone: false)
    }

    func fail() {
        request.perform(#selector(TestImageHostProtocol.fail), on: thread, with: nil, waitUntilDone: false)
    }
}

/// A response's status, headers, and body, handed to the loading thread.
private final class Answer: NSObject, @unchecked Sendable {
    let data: Data
    let status: Int
    let headers: [String: String]

    init(data: Data, status: Int, headers: [String: String]) {
        self.data = data
        self.status = status
        self.headers = headers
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

    @objc func send(_ answer: Answer) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.data)
    }

    @objc func end() {
        client?.urlProtocolDidFinishLoading(self)
    }

    @objc func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}
