import Testing
@testable import CapybaraTraining

/// `ValueEntryParser`: the inline keypad's parsing, extracted from `ValueStepCell` (issue #355)
/// so it is unit-testable independent of the view. Behaviour must stay byte-identical to the
/// former private `ValueStepCell.parseDecimal`/`parseDuration`.
@Suite("ValueEntryParser")
struct ValueEntryParserTests {

    @Test("decimal parses comma-or-dot, rejects blank/garbage")
    func sr_ad78b3c0_ak_pw8v_decimalParsesExpected() {
        #expect(ValueEntryParser.decimal("180") == 180)
        #expect(ValueEntryParser.decimal("82,5") == 82.5)
        #expect(ValueEntryParser.decimal("82.5") == 82.5)
        #expect(ValueEntryParser.decimal("") == nil)
        #expect(ValueEntryParser.decimal("abc") == nil)
        #expect(ValueEntryParser.decimal("1,2,3") == nil)
    }

    @Test("duration parses mm:ss with a bare-seconds fallback, rejects blank/garbage")
    func sr_ad78b3c0_ak_pw8v_durationParsesExpected() {
        #expect(ValueEntryParser.duration("1:30") == 90)
        #expect(ValueEntryParser.duration("0:05") == 5)
        #expect(ValueEntryParser.duration("45") == 45)
        #expect(ValueEntryParser.duration("1:2:3") == nil)
        #expect(ValueEntryParser.duration("") == nil)
        #expect(ValueEntryParser.duration("a:b") == nil)
    }

    // MARK: - Live commit under incremental typing (issue #393)

    // `ValueStepCell` now forwards every parseable `editText` change to its consumer immediately
    // (not only on focus loss), so each keystroke of a number being typed out is itself parsed
    // and committed on the way to the final value. These pin the ACTUAL, unchanged behaviour of
    // `ValueEntryParser` over that keystroke-by-keystroke sequence — the point is that no
    // intermediate parse can produce a value that survives the final, complete one; the last
    // keystroke always wins. This does not change the parser itself.

    @Test("decimal: each keystroke typing '140' parses to its own running value")
    func sr_ad78b3c0_ak_pw8v_decimalIncrementalTypingOfWholeNumber() {
        #expect(ValueEntryParser.decimal("1") == 1)
        #expect(ValueEntryParser.decimal("14") == 14)
        #expect(ValueEntryParser.decimal("140") == 140)
    }

    @Test("decimal: each keystroke typing a comma decimal parses to its own running value")
    func sr_ad78b3c0_ak_pw8v_decimalIncrementalTypingOfCommaDecimal() {
        #expect(ValueEntryParser.decimal("8,") == 8)
        #expect(ValueEntryParser.decimal("82,5") == 82.5)
    }

    @Test("decimal: blank and garbage never survive as a committed value")
    func sr_ad78b3c0_ak_pw8v_decimalIncrementalTypingRejectsBlankAndGarbage() {
        #expect(ValueEntryParser.decimal("") == nil)
        #expect(ValueEntryParser.decimal("abc123!!") == nil)
    }

    @Test("duration: each keystroke typing '1:30' parses to its own running value")
    func sr_ad78b3c0_ak_pw8v_durationIncrementalTypingOfMinutesSeconds() {
        #expect(ValueEntryParser.duration("1") == 1)
        // A trailing bare colon drops the empty second component (`split` omits empty
        // subsequences by default), so this still parses as 1 second, not nil.
        #expect(ValueEntryParser.duration("1:") == 1)
        #expect(ValueEntryParser.duration("1:3") == 63)
        #expect(ValueEntryParser.duration("1:30") == 90)
    }

    @Test("duration: a third colon segment never survives as a committed value")
    func sr_ad78b3c0_ak_pw8v_durationIncrementalTypingRejectsThirdSegment() {
        #expect(ValueEntryParser.duration("1:2:3") == nil)
    }
}
