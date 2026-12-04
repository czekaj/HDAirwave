import XCTest
@testable import HDAirwaveCore

final class HDAirwaveCoreTests: XCTestCase {
    private func channel(_ number: String, favorite: Bool = false) -> Channel {
        Channel(number: number, name: "Station \(number)", streamURL: URL(string: "http://tuner.test:5004/auto/v\(number)")!, tunerFavorite: favorite)
    }

    func testAcceptsTunerAddressAndLineupPage() throws {
        for input in ["192.0.2.10", "http://192.0.2.10/lineup.html", "  http://192.0.2.10/lineup.json\n"] {
            XCTAssertEqual(try TunerClient.baseURL(for: input).absoluteString, "http://192.0.2.10")
        }
        XCTAssertEqual(try TunerClient.baseURL(for: TunerClient.defaultAddress).absoluteString, "http://hdhomerun.local")
        XCTAssertEqual(try TunerClient.baseURL(for: "tuner.local:8080").port, 8080)
        XCTAssertEqual(try TunerClient.baseURL(for: "http://[::1]:8080/").port, 8080)
    }

    func testRejectsUnusableAddresses() {
        for input in ["", " ", "file:///tmp/lineup", "ftp://tuner.local", "http://user:password@tuner.local", "http://tuner.local/random", "http://tuner.local?scan=start", "http://tuner.local#test", "a b", "http://tuner.local:99999"] {
            XCTAssertThrowsError(try TunerClient.baseURL(for: input), input)
        }
    }

    func testDecodesRealLineupFieldVariationsAndUnicode() throws {
        let json = """
        [{"GuideNumber":"9.1","GuideName":"Télévision 日本","URL":"http://tuner.test:5004/auto/v9.1","HD":1,"Favorite":true},
        {"GuideNumber":"3","GuideName":"Protected","URL":"http://tuner.test:5004/auto/v3","Tags":"favorite, drm"},
        {"GuideNumber":"10.2","GuideName":"SD","URL":"http://tuner.test:5004/auto/v10.2","DRM":0,"AudioCodec":"AC3"},
        {"GuideNumber":"104.1","GuideName":"NextGen","URL":"http://tuner.test:5004/auto/v104.1","VideoCodec":"HEVC","AudioCodec":"AC4"}]
        """
        let values = try JSONDecoder().decode([Channel].self, from: Data(json.utf8))
        XCTAssertEqual(values[0].name, "Télévision 日本"); XCTAssertTrue(values[0].isHD)
        XCTAssertTrue(values[0].tunerFavorite); XCTAssertTrue(values[1].isProtected)
        XCTAssertTrue(values[1].tunerFavorite); XCTAssertFalse(values[2].isHD)
        XCTAssertFalse(values[0].needsAudioConversion); XCTAssertFalse(values[2].needsAudioConversion)
        XCTAssertEqual(values[3].audioCodec, "AC4"); XCTAssertTrue(values[3].needsAudioConversion)
        XCTAssertEqual(try JSONDecoder().decode([Channel].self, from: JSONEncoder().encode(values)), values)
    }

    func testNaturalChannelOrderAndSearch() {
        let sorted = Channel.sorted([channel("10.1"), channel("2.10"), channel("2.2"), channel("2.1"), channel("7")])
        XCTAssertEqual(sorted.map(\.number), ["2.1", "2.2", "2.10", "7", "10.1"])
        XCTAssertTrue(channel("2.1").matches("STATION")); XCTAssertTrue(channel("2.1").matches("2.1"))
        XCTAssertFalse(channel("2.1").matches("unknown"))
        let names = ["KRON-HD": "KRON", "City News 4": "CN4", "Bounce": "BOU", "KQED+": "KQED", "日本 テレビ": "日テ", "--": "7.1"]
        for (name, expected) in names {
            XCTAssertEqual(Channel(number: "7.1", name: name, streamURL: URL(string: "http://tuner.test/auto/v7.1")!).monogram, expected, name)
        }
    }

    func testFavoriteOverrideAndRecentHistoryPersist() throws {
        var library = ChannelLibrary()
        let inherited = channel("2.1", favorite: true)
        XCTAssertTrue(library.isFavorite(inherited))
        library.toggleFavorite(inherited); XCTAssertFalse(library.isFavorite(inherited))
        library.toggleFavorite(channel("7")); XCTAssertTrue(library.isFavorite(channel("7")))
        for i in 1...25 { library.didPlay(channel("\(i)")) }
        library.didPlay(channel("22"))
        XCTAssertEqual(library.recent.count, 20); XCTAssertEqual(library.recent.first, "22")
        XCTAssertEqual(library.recent.filter { $0 == "22" }.count, 1)
        let restored = try JSONDecoder().decode(ChannelLibrary.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(restored, library); XCTAssertFalse(restored.isFavorite(inherited))
        library.clearRecent(); XCTAssertTrue(library.recent.isEmpty); XCTAssertTrue(library.isFavorite(channel("7")))
    }

    func testLoadsLineupUsingOnlyMockTransport() async throws {
        let client = mockClient(lineup: """
        [{"GuideNumber":"10.1","GuideName":"Ten","URL":"http://tuner.test:5004/auto/v10.1"},
        {"GuideNumber":"2.1","GuideName":"Two","URL":"http://tuner.test:5004/auto/v2.1"},
        {"GuideNumber":"2.1","GuideName":"Duplicate","URL":"http://tuner.test:5004/auto/v2.1"}]
        """)
        let result = try await client.load(from: URL(string: "http://tuner.test")!)
        XCTAssertEqual(result.channels.map(\.number), ["2.1", "10.1"])
        XCTAssertEqual(result.device.name, "Test tuner")
        XCTAssertEqual(result.device.tunerCount, 4)
    }

    func testRejectsStreamOnAnotherDevice() async {
        let client = mockClient(lineup: """
        [{"GuideNumber":"1","GuideName":"Other","URL":"http://elsewhere.test:5004/auto/v1"}]
        """)
        do { _ = try await client.load(from: URL(string: "http://tuner.test")!); XCTFail("Must reject unrelated streams") }
        catch { XCTAssertEqual(error as? TunerError, .invalidStream) }
    }

    func testAcceptsStreamsAtTheAddressTheTunerReports() async throws {
        // Reached by name, the tuner lists streams at its IP address, which discover.json confirms.
        let client = mockClient(lineup: """
        [{"GuideNumber":"1","GuideName":"One","URL":"http://192.0.2.10:5004/auto/v1"}]
        """)
        let result = try await client.load(from: URL(string: "http://hdhomerun.local")!)
        XCTAssertEqual(result.channels.first?.streamURL.host, "192.0.2.10")
        XCTAssertEqual(result.device.baseURL?.host, "192.0.2.10")
    }

    func testReadsSignalFromChannelListAndTunerStatus() async throws {
        let channels = try JSONDecoder().decode([Channel].self, from: Data("""
        [{"GuideNumber":"4.1","GuideName":"Four","URL":"http://tuner.test:5004/auto/v4.1","SignalStrength":83,"SignalQuality":66},
        {"GuideNumber":"104.1","GuideName":"NextGen","URL":"http://tuner.test:5004/auto/v104.1"}]
        """.utf8))
        XCTAssertEqual(channels[0].signal, Signal(strength: 83, quality: 66)); XCTAssertNil(channels[1].signal)
        XCTAssertEqual(try JSONDecoder().decode([Channel].self, from: JSONEncoder().encode(channels)), channels)

        // The tuner's status page: one tuner on 4.1, one idle. Read through the mock transport only.
        let statuses = try await mockClient(lineup: """
        [{"Resource":"tuner0","VctNumber":"4.1","VctName":"Four","Frequency":599000000,"SignalStrengthPercent":100,"SignalQualityPercent":72,"SymbolQualityPercent":100,"TargetIP":"192.0.2.20"},
        {"Resource":"tuner1"}]
        """).status(from: URL(string: "http://tuner.test")!)
        XCTAssertEqual(statuses.signal(forChannel: "4.1"), Signal(strength: 100, quality: 72, symbolQuality: 100))
        XCTAssertNil(statuses.signal(forChannel: "5.1")); XCTAssertNil(statuses[1].signal)
        do { _ = try await mockClient(lineup: "<html>").status(from: URL(string: "http://tuner.test")!); XCTFail("Must fail") }
        catch { XCTAssertEqual(error as? TunerError, .invalidResponse) }
    }

    func testSignalLevelFollowsQualityAndLostData() {
        XCTAssertEqual(Signal(strength: 100, quality: 98).level, .good)
        XCTAssertEqual(Signal(strength: 69, quality: 98).level, .fair)
        XCTAssertEqual(Signal(strength: 100, quality: 66).level, .fair)
        XCTAssertEqual(Signal(strength: 100, quality: 45).level, .poor)
        XCTAssertEqual(Signal(strength: 100, quality: 98, symbolQuality: 92).level, .poor)
        XCTAssertEqual(Signal(strength: 140, quality: -3).strength, 100); XCTAssertEqual(Signal(strength: 140, quality: -3).quality, 0)
    }

    func testRejectsInvalidEmptyAndHTTPErrorLineups() async {
        for (body, status, expected) in [("[]", 200, TunerError.emptyLineup), ("<html>error</html>", 200, .invalidResponse), ("error", 503, .http(503))] {
            do { _ = try await mockClient(lineup: body, status: status).load(from: URL(string: "http://tuner.test")!); XCTFail("Must fail") }
            catch { XCTAssertEqual(error as? TunerError, expected) }
        }
    }

    private func mockClient(lineup: String, status: Int = 200) -> TunerClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Fixture-Lineup": Data(lineup.utf8).base64EncodedString(), "X-Fixture-Status": "\(status)"]
        return TunerClient(session: URLSession(configuration: configuration))
    }
}

// Handles every request and never forwards to the network, even on test failure.
private final class FixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let discovery = request.url?.path == "/discover.json"
        let body: Data
        if discovery { body = Data(#"{"FriendlyName":"Test tuner","ModelNumber":"Fixture","TunerCount":4,"BaseURL":"http://192.0.2.10"}"#.utf8) }
        else { body = Data(base64Encoded: request.value(forHTTPHeaderField: "X-Fixture-Lineup") ?? "") ?? Data() }
        let status = discovery ? 200 : Int(request.value(forHTTPHeaderField: "X-Fixture-Status") ?? "200")!
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
