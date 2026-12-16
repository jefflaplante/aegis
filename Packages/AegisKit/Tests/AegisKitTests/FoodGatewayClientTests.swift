import AegisFood
import XCTest
@testable import AegisKit

// What the food log makes of the gateway's answers, and the demo flag's
// values. Every body here is made up.

final class FoodGatewayClientTests: XCTestCase {
    private func failure(_ status: Int, _ body: String) -> FoodSyncError? {
        do {
            _ = try FoodGatewayClient.answer(status: status, data: Data(body.utf8))
            return nil
        } catch {
            return error as? FoodSyncError
        }
    }

    func testThePathsAreFuelsIngestAndQuery() {
        XCTAssertEqual(FoodGatewayClient.syncPath, "api/plugins/fuel/ingest")
        XCTAssertEqual(FoodGatewayClient.queryPath, "api/plugins/fuel/query")
        XCTAssertEqual(FoodGatewayClient.queryTimeout, 10)
        XCTAssertEqual(FoodGatewayClient.syncTimeout, 15)
    }

    func testASuccessHandsBackTheBody() throws {
        let body = Data(#"{"hits":[{"kind":"food","id":"acme-1","name":"Acme Smoked Tofu"}]}"#.utf8)
        XCTAssertEqual(try FoodGatewayClient.answer(status: 200, data: body), body)
        XCTAssertEqual(try FoodGatewayClient.answer(status: 204, data: Data()), Data())
    }

    func testARefusalIsSaidInTheGatewaysWords() {
        XCTAssertEqual(
            failure(422, #"{"error":"records[0].kg must be a number","code":"invalid"}"#),
            .refused("records[0].kg must be a number"))
        XCTAssertEqual(failure(404, #"{"error":"no plugin named fuel"}"#), .refused("no plugin named fuel"))
        XCTAssertEqual(failure(500, #"{"error":"fuel could not open its store","code":"internal"}"#), .refused("fuel could not open its store"))
    }

    func testALongRefusalIsShortened() {
        let long = String(repeating: "a", count: 400)
        XCTAssertEqual(failure(400, #"{"error":"\#(long)","code":"invalid"}"#), .refused(String(repeating: "a", count: 160)))
    }

    func testAnAnswerThatDoesNotSayWhy() {
        // A proxy with nothing behind it is a gateway that is not there.
        XCTAssertEqual(failure(502, "<html>Bad Gateway</html>"), .offline)
        XCTAssertEqual(failure(503, ""), .offline)
        XCTAssertEqual(failure(500, #"{"error":""}"#), .offline)
        XCTAssertEqual(failure(401, ""), .refused("The gateway answered with status 401."))
    }

    @MainActor
    func testTheDemoFlagTakesATabOrAScreen() {
        XCTAssertEqual(AppModel.foodTabs, FoodLogTab.allCases.map(\.rawValue))
        for route in AppModel.foodRoutes { XCTAssertNotNil(FoodDemoRoute(rawValue: route), route) }
        XCTAssertTrue(Set(AppModel.foodTabs).isDisjoint(with: AppModel.foodRoutes))
    }
}
