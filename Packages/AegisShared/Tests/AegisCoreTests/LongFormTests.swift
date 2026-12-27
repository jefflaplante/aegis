import XCTest
@testable import AegisCore

/// Forms a message is written in (`surface.forms.v1`): what is read from
/// the scene, what is sent, and the draft kept until the gateway answers.
final class LongFormTests: XCTestCase {
    private func form(_ json: String) throws -> ActionForm? {
        ActionForm(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func testReadsTheForm() throws {
        XCTAssertTrue(Capability.declared.contains("surface.forms.v1"))
        let mail = try XCTUnwrap(form(#"""
        {"title":"New message","submit":"Send","fields":[
          {"name":"to","label":"To","kind":"text","content":"email"},
          {"name":"cc","label":"Cc","kind":"text","content":"email","optional":true},
          {"name":"text","label":"Message","kind":"text","multiline":true}]}
        """#))
        XCTAssertEqual(mail.submit, "Send")
        XCTAssertTrue(mail.isLong)
        XCTAssertEqual(mail.fields.map(\.email), [true, true, false])
        XCTAssertEqual(mail.fields.map(\.long), [false, false, true])
        XCTAssertEqual(
            mail.clean(["to": "a@example.com, b@example.com", "text": "Hi,\r\n\r\nyes.\n"]),
            ["to": "a@example.com, b@example.com", "cc": "", "text": "Hi,\n\nyes."])
        XCTAssertNil(mail.clean(["to": "a@example.com", "text": " \n "]))

        // A gateway that knows none of it, and a content from a newer one.
        let plain = try XCTUnwrap(form(#"{"fields":[{"name":"t","kind":"text","content":"phone"}]}"#))
        XCTAssertNil(plain.submit)
        XCTAssertFalse(plain.isLong)
        XCTAssertFalse(plain.fields[0].email)
    }

    func testCleansLongText() {
        XCTAssertEqual(ActionForm.cleanLong("  one\ttwo\r\nthree\rfour\u{2028}five\u{0007}\u{200B}\n"), "one\ttwo\nthree\nfour\nfive")
        XCTAssertEqual(ActionForm.cleanLong("👩‍👧"), "👩‍👧")
        XCTAssertNotNil(ActionForm.cleanLong(String(repeating: "x", count: ActionForm.maxLongText)))
        XCTAssertNil(ActionForm.cleanLong(String(repeating: "x", count: ActionForm.maxLongText + 1)))
        // Counted as the gateway counts: a flag is two characters there.
        XCTAssertNil(ActionForm.cleanLong(String(repeating: "🇨🇭", count: ActionForm.maxLongText / 2 + 1)))
    }

    @MainActor
    func testTheDraftOutlivesTheSheet() {
        let drafts = FormDrafts()
        drafts.keep(["text": "Hi"], for: "k")
        XCTAssertEqual(drafts.draft("k"), .init(values: ["text": "Hi"]))

        // Sent, no answer: a later edit still says so.
        drafts.submitted(["text": "Hi there"], for: "k")
        drafts.keep(["text": "Hi there!"], for: "k")
        XCTAssertEqual(drafts.draft("k"), .init(values: ["text": "Hi there!"], unanswered: true))

        drafts.refused("k")
        XCTAssertEqual(drafts.draft("k"), .init(values: ["text": "Hi there!"]))
        drafts.done("k")
        XCTAssertNil(drafts.draft("k"))
        drafts.refused("k")
        XCTAssertNil(drafts.draft("k"))
    }
}
