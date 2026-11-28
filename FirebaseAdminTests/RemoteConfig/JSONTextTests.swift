import Testing
@testable import FirebaseAdmin

@Suite struct JSONTextTests {
    @Test func prettyKeepsKeyOrderAndLiterals() {
        let source = #"{"z":1.50,"a":[true,null,9007199254740993],"s":"x, {y}: \"q\" \\","e":{},"l":[]}"#
        let expected = #"""
        {
          "z": 1.50,
          "a": [
            true,
            null,
            9007199254740993
          ],
          "s": "x, {y}: \"q\" \\",
          "e": {},
          "l": []
        }
        """#
        #expect(JSONText.pretty(source) == expected)
        #expect(JSONText.compact(expected) == source)
    }

    @Test func invalidJSONIsNotFormatted() {
        #expect(JSONText.pretty("{a:1}") == nil)
        #expect(JSONText.compact(#"{"a":"#) == nil)
        #expect(JSONText.display("{a:1}") == "{a:1}")
    }

    @Test func displayIndentsOnlySingleLineText() {
        #expect(JSONText.display(#"{"a":1}"#) == "{\n  \"a\": 1\n}")
        #expect(JSONText.display("{\"a\":1}\n") == "{\n  \"a\": 1\n}")
        let handFormatted = "{\n    \"a\": 1\r\n}"
        #expect(JSONText.display(handFormatted) == handFormatted)
    }

    @Test func containerDetection() {
        #expect(JSONText.isContainer(#" {"a":1} "#))
        #expect(JSONText.isContainer("[1]"))
        #expect(!JSONText.isContainer("1"))
        #expect(!JSONText.isContainer("{hello}"))
    }

    @Test func whitespaceOnlyEditStagesTheOriginalText() {
        let base = #"{"a": 1}"#
        #expect(JSONText.staging(JSONText.display(base), base: base) == base)
    }

    @Test func singleLineValueStaysSingleLine() {
        #expect(JSONText.staging("{\n  \"a\": 2\n}", base: #"{"a":1}"#) == #"{"a":2}"#)
        #expect(JSONText.staging("{\n  \"a\": 2\n}", base: nil) == #"{"a":2}"#)
    }

    @Test func multiLineValueKeepsTypedLayout() {
        let typed = "{\n    \"a\": 2\n}"
        #expect(JSONText.staging(typed, base: "{\n    \"a\": 1\n}") == typed)
    }

    @Test func invalidTextIsStagedAsTyped() {
        #expect(JSONText.staging("not json", base: #"{"a":1}"#) == "not json")
    }

    @Test func diffMarksOnlyChangedLines() {
        let lines = JSONText.diff(old: #"{"a":1,"b":2,"c":3,"d":4,"e":5,"f":6,"g":7}"#,
                                  new: #"{"a":1,"b":2,"c":3,"d":40,"e":5,"f":6,"g":7}"#)
        #expect(lines == [
            .gap,
            .same("  \"b\": 2,"),
            .same("  \"c\": 3,"),
            .removed("  \"d\": 4,"),
            .added("  \"d\": 40,"),
            .same("  \"e\": 5,"),
            .same("  \"f\": 6,"),
            .gap,
        ])
    }

    @Test func diffAgainstNothingIsAllAddedOrRemoved() {
        #expect(JSONText.diff(old: nil, new: "[1]") == [.added("["), .added("  1"), .added("]")])
        #expect(JSONText.diff(old: "[]", new: nil) == [.removed("[]")])
    }

    @Test func diffPairRequiresReadableJSON() {
        #expect(JSONText.diffPair(old: .value(#"{"a":1}"#), new: .value(#"{"a":2}"#)) != nil)
        #expect(JSONText.diffPair(old: .inAppDefault, new: .value("[1]")) != nil)
        #expect(JSONText.diffPair(old: nil, new: .value("[1]")) != nil)
        #expect(JSONText.diffPair(old: .value("[1]"), new: .value("plain")) == nil)
        #expect(JSONText.diffPair(old: .value("1"), new: .value("2")) == nil)
        #expect(JSONText.diffPair(old: .inAppDefault, new: .inAppDefault) == nil)
    }
}

@Suite struct JSONTextProblemTests {
    @Test(arguments: [#"{"a":1,}"#, "[1,2,]", "{\"a\":[1, \n ]}"])
    func trailingCommasAreInvalid(text: String) {
        #expect(!RemoteConfigValueType.json.accepts(text))
        #expect(JSONText.problem(in: text)?.contains("extra comma") == true)
    }

    @Test(arguments: [#"{"a":",}"}"#, #"["x,]"]"#, #"{"a":"“curly” — fine inside text"}"#])
    func punctuationInsideStringsIsFine(text: String) {
        #expect(RemoteConfigValueType.json.accepts(text))
        #expect(JSONText.problem(in: text) == nil)
    }

    @Test func namesTheStrayCharacterAndItsLine() {
        #expect(JSONText.problem(in: "{\n  “a”: 1\n}") == "Line 2: “ (U+201C) isn't allowed outside quotes.")
        #expect(JSONText.problem(in: "{\n  \"a\": 1,\n\u{00A0}\"b\": 2\n}")
            == "Line 3: an invisible character (U+00A0) isn't allowed outside quotes.")
        #expect(JSONText.problem(in: "{\"a\": 1.\n}") != nil)
    }

    @Test func otherMistakesUseTheParsersReason() {
        let problem = JSONText.problem(in: "{\n  \"a\": 1\n  \"b\": 2\n}")
        #expect(problem?.contains("line 3") == true)
    }

    @Test func reportsTheTrailingCommaLine() {
        #expect(JSONText.problem(in: "{\n  \"a\": 1,\n}") == "Line 2: extra comma before }.")
    }
}
