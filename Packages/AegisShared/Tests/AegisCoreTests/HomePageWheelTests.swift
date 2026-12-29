import XCTest
@testable import AegisCore

/// The page wheel's arithmetic and the page icons. All names are invented.
final class HomePageWheelTests: XCTestCase {
    // MARK: Turning

    func testADragTurnsOnePagePerFortyFourPoints() {
        XCTAssertEqual(HomePageWheel.rotation(start: 3, drag: 0, count: 9), 3)
        // Down carries the icons down: an earlier page comes to the slot.
        XCTAssertEqual(HomePageWheel.rotation(start: 3, drag: 44, count: 9), 2, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.rotation(start: 3, drag: -88, count: 9), 5, accuracy: 1e-9)
        // Continuous: no snapping while the finger is down.
        XCTAssertEqual(HomePageWheel.rotation(start: 3, drag: -11, count: 9), 3.25, accuracy: 1e-9)
    }

    func testTheWheelGivesALittlePastEitherEndAndNoFurther() {
        XCTAssertEqual(HomePageWheel.rotation(start: 0, drag: 10, count: 9), -10.0 / 44, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.rotation(start: 0, drag: 400, count: 9), -0.35, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.rotation(start: 8, drag: -400, count: 9), 8.35, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.rotation(start: 2, drag: -4000, count: 16), 15.35, accuracy: 1e-9)
    }

    func testOnePageDoesNotTurn() {
        XCTAssertEqual(HomePageWheel.rotation(start: 0, drag: -200, count: 1), 0)
        XCTAssertEqual(HomePageWheel.rotation(start: 0, drag: 200, count: 0), 0)
        XCTAssertEqual(HomePageWheel.clamped(.nan, count: 5), 0)
    }

    func testTheSelectedPageIsTheNearestAndAlwaysAPage() {
        XCTAssertEqual(HomePageWheel.selected(rotation: 2.4, count: 9), 2)
        XCTAssertEqual(HomePageWheel.selected(rotation: 2.6, count: 9), 3)
        XCTAssertEqual(HomePageWheel.selected(rotation: -0.35, count: 9), 0)
        XCTAssertEqual(HomePageWheel.selected(rotation: 8.35, count: 9), 8)
        XCTAssertEqual(HomePageWheel.selected(rotation: 15.35, count: 16), 15)
        XCTAssertEqual(HomePageWheel.selected(rotation: 40, count: 3), 2)
        XCTAssertEqual(HomePageWheel.selected(rotation: 1, count: 0), 0)
    }

    /// Every page of a long list can be brought to the slot.
    func testSixteenPagesAreAllReachable() {
        var reached = Set<Int>()
        for drag in stride(from: -44.0 * 16, through: 44.0 * 16, by: 11) {
            let rotation = HomePageWheel.rotation(start: 7, drag: drag, count: 16)
            reached.insert(HomePageWheel.selected(rotation: rotation, count: 16))
        }
        XCTAssertEqual(reached, Set(0..<16))
    }

    // MARK: Where a page is drawn

    func testTheSlotIsNineOClockAndLaterPagesAreBelow() {
        XCTAssertEqual(HomePageWheel.angle(of: 4, rotation: 4), 0)
        XCTAssertEqual(HomePageWheel.angle(of: 5, rotation: 4), 22)
        XCTAssertEqual(HomePageWheel.angle(of: 2, rotation: 4), -44)
        XCTAssertEqual(HomePageWheel.angle(of: 4, rotation: 3.5), 11)

        let slot = HomePageWheel.offset(of: 4, rotation: 4)
        XCTAssertEqual(slot.x, -156, accuracy: 1e-9)
        XCTAssertEqual(slot.y, 0, accuracy: 1e-9)

        let next = HomePageWheel.offset(of: 5, rotation: 4)
        XCTAssertGreaterThan(next.y, 0, "a later page is below the slot")
        XCTAssertGreaterThan(next.x, slot.x, "and nearer the edge")
        XCTAssertEqual((next.x * next.x + next.y * next.y).squareRoot(), 156, accuracy: 1e-9)

        let before = HomePageWheel.offset(of: 3, rotation: 4)
        XCTAssertEqual(before.y, -next.y, accuracy: 1e-9)
        XCTAssertEqual(before.x, next.x, accuracy: 1e-9)
    }

    func testPagesFadeTowardsEightyEightDegreesAndAreGoneFromThere() {
        XCTAssertEqual(HomePageWheel.opacity(of: 4, rotation: 4), 1)
        let one = HomePageWheel.opacity(of: 5, rotation: 4)
        let two = HomePageWheel.opacity(of: 6, rotation: 4)
        let three = HomePageWheel.opacity(of: 7, rotation: 4)
        XCTAssertLessThan(one, 1)
        XCTAssertLessThan(two, one)
        XCTAssertLessThan(three, two)
        XCTAssertGreaterThan(three, 0)
        XCTAssertEqual(HomePageWheel.opacity(of: 8, rotation: 4), 0, "four steps is 88 degrees")
        XCTAssertEqual(HomePageWheel.opacity(of: 15, rotation: 4), 0)
        XCTAssertEqual(HomePageWheel.opacity(of: 0, rotation: 4), 0)
        // The same on both sides of the slot.
        XCTAssertEqual(HomePageWheel.opacity(of: 3, rotation: 4), one, accuracy: 1e-9)
    }

    func testThePageInTheSlotIsDrawnLarger() {
        XCTAssertEqual(HomePageWheel.scale(of: 4, rotation: 4), 1.28, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.scale(of: 4, rotation: 4.5), 1.14, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.scale(of: 5, rotation: 4.5), 1.14, accuracy: 1e-9)
        XCTAssertEqual(HomePageWheel.scale(of: 5, rotation: 4), 1)
        XCTAssertEqual(HomePageWheel.scale(of: 9, rotation: 4), 1)
    }

    func testPagesNearestTheSelectedOneComeOutFirst() {
        XCTAssertEqual(HomePageWheel.stagger(of: 4, selected: 4), 0)
        XCTAssertEqual(HomePageWheel.stagger(of: 2, selected: 4), 2)
        XCTAssertEqual(HomePageWheel.stagger(of: 7, selected: 4), 3)
    }

    // MARK: Icons

    func testAPageGetsASymbolFromItsIdOrItsName() {
        XCTAssertEqual(HomePageIcon.symbol(id: "main", name: "Home"), "house")
        XCTAssertEqual(HomePageIcon.symbol(id: "house", name: "House"), "lightbulb")
        XCTAssertEqual(HomePageIcon.symbol(id: "energy", name: "Energy"), "bolt")
        XCTAssertEqual(HomePageIcon.symbol(id: "journal", name: "Journal"), "book.closed")
        XCTAssertEqual(HomePageIcon.symbol(id: "tasks", name: "Tasks"), "rectangle.split.3x1")
        XCTAssertEqual(HomePageIcon.symbol(id: "health", name: "Health"), "heart")
        XCTAssertEqual(HomePageIcon.symbol(id: "music", name: "Music"), "music.note")
        XCTAssertEqual(HomePageIcon.symbol(id: "nutrition", name: "Nutrition"), "fork.knife")
        XCTAssertEqual(HomePageIcon.symbol(id: "training", name: "Training"), "dumbbell")
        XCTAssertEqual(HomePageIcon.symbol(id: "styles", name: "Styles"), "paintpalette")
        XCTAssertEqual(HomePageIcon.symbol(id: "desk", name: "Desk"), "desktopcomputer")
    }

    func testTheIdIsAskedBeforeTheNameAndWordsAreReadLoosely() {
        // Renamed, same id: the icon stays.
        XCTAssertEqual(HomePageIcon.symbol(id: "house", name: "Casa"), "lightbulb")
        // An id that says nothing: the name decides.
        XCTAssertEqual(HomePageIcon.symbol(id: "p7", name: "The Gym"), "dumbbell")
        XCTAssertEqual(HomePageIcon.symbol(id: "page-3", name: "FOOD & drink"), "fork.knife")
        XCTAssertEqual(HomePageIcon.symbol(id: "my_music_room", name: "Listening"), "music.note")
        // A word inside another word is not that word.
        XCTAssertNil(HomePageIcon.symbol(id: "p9", name: "Householders"))
        XCTAssertNil(HomePageIcon.symbol(id: "warehouse", name: "Stock"))
    }

    func testTheSplitFlapBoardIsDrawnNotASymbol() {
        XCTAssertEqual(HomePageIcon.glyph(id: "vestaboard", name: "Vestaboard"), .splitFlap)
        XCTAssertEqual(HomePageIcon.glyph(id: "board", name: "Board"), .splitFlap)
        XCTAssertEqual(HomePageIcon.glyph(id: "p4", name: "Vesta"), .splitFlap)
        XCTAssertEqual(HomePageIcon.glyph(id: "p8", name: "Hall flapboard"), .splitFlap)
        // A flower for this one, also when it was renamed from another.
        for id in ["maison", "p9", "house", "board"] { XCTAssertEqual(HomePageIcon.glyph(id: id, name: "Maison"), .fleurDeLis, id) }
        XCTAssertEqual(HomePageIcon.glyph(id: "maison", name: "House"), .fleurDeLis)
        XCTAssertNil(HomePageIcon.glyph(id: "p9", name: "Maisonette"))
        // It is no symbol.
        XCTAssertNil(HomePageIcon.symbol(id: "vestaboard", name: "Vestaboard"))
        // Tasks keep their columns.
        XCTAssertEqual(HomePageIcon.glyph(id: "todo", name: "To do"), .symbol("rectangle.split.3x1"))
    }

    func testPortfolioIsADollarSignAndEnvironmentAThermometer() {
        XCTAssertEqual(HomePageIcon.glyph(id: "portfolio", name: "Portfolio"), .symbol("dollarsign"))
        XCTAssertEqual(HomePageIcon.symbol(id: "p5", name: "Stocks"), "dollarsign")
        XCTAssertEqual(HomePageIcon.symbol(id: "environment", name: "Environment"), "thermometer.medium")
        XCTAssertEqual(HomePageIcon.symbol(id: "env", name: "Env"), "thermometer.medium")
        XCTAssertEqual(HomePageIcon.symbol(id: "p6", name: "Indoor Air"), "thermometer.medium")
        XCTAssertEqual(HomePageIcon.symbol(id: "climate", name: "Climate"), "thermometer.medium")
        // Money in general keeps its coin.
        XCTAssertEqual(HomePageIcon.symbol(id: "budget", name: "Budget"), "dollarsign.circle")
    }

    func testAPageNothingIsKnownAboutHasNoSymbol() {
        XCTAssertNil(HomePageIcon.symbol(id: "p12", name: "Quux"))
        XCTAssertNil(HomePageIcon.symbol(id: "", name: ""))
    }
}
