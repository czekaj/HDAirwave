import XCTest
@testable import HDAirwaveCore

final class GuideTests: XCTestCase {
    private let fixture = #"[{"GuideNumber":"9.1","GuideName":"KQED","ImageURL":"https://images.example.test/kqed.png","Guide":[{"StartTime":1000,"EndTime":2000,"Title":"Nature","EpisodeTitle":"Wild Coast","EpisodeNumber":"S01E02","Synopsis":"An ocean journey.","ImageURL":"https://images.example.test/nature.jpg","Filter":["Documentary"]},{"StartTime":2000,"EndTime":3000,"Title":"NOVA"}]}]"#
    private var channel: Channel { Channel(number: "9.1", name: "KQED", streamURL: URL(string: "http://tuner.test:5004/auto/v9.1")!) }

    func testDecodesOfficialGuideAndStationLogo() throws {
        let guide = try GuideClient.decode(Data(fixture.utf8))
        let station = try XCTUnwrap(guide.channel(for: channel))
        XCTAssertEqual(station.logoURL?.absoluteString, "https://images.example.test/kqed.png")
        XCTAssertEqual(station.programs.count, 2)
        let program = station.programs[0]
        XCTAssertEqual(program.title, "Nature"); XCTAssertEqual(program.episodeTitle, "Wild Coast")
        XCTAssertEqual(program.episodeNumber, "S01E02"); XCTAssertEqual(program.synopsis, "An ocean journey.")
        XCTAssertEqual(program.categories, ["Documentary"])
        XCTAssertEqual(try JSONDecoder().decode(ProgramGuide.self, from: JSONEncoder().encode(guide)), guide)
    }

    func testNowNextUsesExactEndBoundary() throws {
        let guide = try GuideClient.decode(Data(fixture.utf8))
        let early = guide.nowAndNext(for: channel, at: Date(timeIntervalSince1970: 999))
        XCTAssertNil(early.now); XCTAssertEqual(early.next?.title, "Nature")
        let current = guide.nowAndNext(for: channel, at: Date(timeIntervalSince1970: 1999))
        XCTAssertEqual(current.now?.title, "Nature"); XCTAssertEqual(current.next?.title, "NOVA")
        let boundary = guide.nowAndNext(for: channel, at: Date(timeIntervalSince1970: 2000))
        XCTAssertEqual(boundary.now?.title, "NOVA"); XCTAssertNil(boundary.next)
        XCTAssertNil(guide.nowAndNext(for: channel, at: Date(timeIntervalSince1970: 3000)).now)
    }

    func testProgramProgressAndRemainingTimeAreBounded() {
        let program = GuideProgram(channelID: "9.1", start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 2000), title: "Nature")
        XCTAssertEqual(program.progress(at: Date(timeIntervalSince1970: 500)), 0)
        XCTAssertEqual(program.progress(at: Date(timeIntervalSince1970: 1500)), 0.5)
        XCTAssertEqual(program.progress(at: Date(timeIntervalSince1970: 3000)), 1)
        XCTAssertEqual(program.minutesRemaining(at: Date(timeIntervalSince1970: 1999)), 1)
        XCTAssertEqual(program.minutesRemaining(at: Date(timeIntervalSince1970: 2001)), 0)
    }

    func testInvalidAndDuplicateAiringsAreRemoved() {
        let valid = GuideProgram(channelID: "x", start: Date(timeIntervalSince1970: 10), end: Date(timeIntervalSince1970: 20), title: "Show")
        let invalid = GuideProgram(channelID: "x", start: Date(timeIntervalSince1970: 30), end: Date(timeIntervalSince1970: 20), title: "Invalid")
        let station = GuideChannel(id: "x", names: ["KQED"], programs: [invalid, valid, valid])
        XCTAssertEqual(station.programs, [valid])
        XCTAssertNotNil(ProgramGuide(channels: [station]).channel(for: channel))
        let ambiguous = ProgramGuide(channels: [station, GuideChannel(id: "y", names: ["KQED"], programs: [])])
        XCTAssertNil(ambiguous.channel(for: channel))
    }

    func testTimelineClipsProgramsAndMovesInThreeHourWindows() {
        var window = GuideWindow(containing: Date(timeIntervalSince1970: 1900))
        XCTAssertEqual(window.start.timeIntervalSince1970, 1800)
        let program = GuideProgram(channelID: "x", start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 3000), title: "Show")
        XCTAssertTrue(window.includes(program)); XCTAssertEqual(window.fraction(for: program.start), 0)
        window.move(1)
        XCTAssertEqual(window.start.timeIntervalSince1970, 12600)
        XCTAssertFalse(window.includes(program)); XCTAssertEqual(window.fraction(for: window.end.addingTimeInterval(1)), 1)
    }

    func testGuideRequestEncodesTokenAndUsesHoursWithMockTransport() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GuideFixtureProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Guide-Fixture": Data(fixture.utf8).base64EncodedString()]
        let client = GuideClient(session: URLSession(configuration: configuration))
        let guide = try await client.load(deviceAuth: "test+/=&", start: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(guide.channels.first?.programs.first?.title, "Nature")
        do { _ = try await client.load(deviceAuth: ""); XCTFail("Empty token must fail") }
        catch { XCTAssertEqual(error as? GuideError, .noDeviceAuth) }
    }

    func testMalformedAndEmptyGuidesFailClearly() {
        for (json, error) in [("[]", GuideError.emptyGuide), ("<html>error</html>", .invalidData)] {
            XCTAssertThrowsError(try GuideClient.decode(Data(json.utf8))) { XCTAssertEqual($0 as? GuideError, error) }
        }
    }
}

// Every URL is intercepted, including unexpected ones. Never forwards traffic.
private final class GuideFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let values = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        let valid = request.url?.host == "api.hdhomerun.com" && request.url?.path == "/api/guide" && values["DeviceAuth"] == "test+/=&" && values["Duration"] == "4" && values["Start"] == "1000"
        let response = HTTPURLResponse(url: request.url!, statusCode: valid ? 200 : 400, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(base64Encoded: request.value(forHTTPHeaderField: "X-Guide-Fixture") ?? "") ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
