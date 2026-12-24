import Testing
import Foundation
@testable import CapybaraTraining

/// `IOSFormat`: compact value formatting for the iOS shell — weight/RPE/kilogram number
/// formatting (locale-injectable for deterministic tests) and the duration/hold time formats.
@Suite("IOSFormat")
struct IOSFormatTests {

    private let en = Locale(identifier: "en_US")

    @Test("weight drops a trailing .0, keeps one fraction digit, rounds to at most two")
    func sr_957d573d_ak_rw20_weightFormatsExpected() {
        #expect(IOSFormat.weight(102.5, locale: en) == "102.5")
        #expect(IOSFormat.weight(100, locale: en) == "100")
        #expect(IOSFormat.weight(102.567, locale: en) == "102.57")
    }

    @Test("rpe follows the same precision rules as weight")
    func sr_957d573d_ak_rw20_rpeFormatsExpected() {
        #expect(IOSFormat.rpe(7.5, locale: en) == "7.5")
        #expect(IOSFormat.rpe(8, locale: en) == "8")
    }

    @Test("kilograms rounds to whole numbers with locale grouping")
    func sr_957d573d_ak_g6r2_kilogramsFormatsExpected() {
        #expect(IOSFormat.kilograms(12240, locale: en) == "12,240")
    }

    @Test("weight(_:unit:) in kg is unchanged from the plain kg formatter")
    func sr_957d573d_ak_rw20_weightUnitKgUnchanged() {
        #expect(IOSFormat.weight(102.5, unit: .kg, locale: en) == "102.5")
        #expect(IOSFormat.weight(100, unit: .kg, locale: en) == "100")
    }

    @Test("weight(_:unit:) in lb converts before formatting, at most two fraction digits")
    func sr_957d573d_ak_rw20_weightUnitLbConverts() {
        // 100 kg -> 220.4622... lb -> rounds to 2 fraction digits.
        #expect(IOSFormat.weight(100, unit: .lb, locale: en) == "220.46")
        // 1 lb of kg round-trips back to "1".
        #expect(IOSFormat.weight(0.45359237, unit: .lb, locale: en) == "1")
    }

    @Test("tonnage(_:unit:) in kg matches the plain kilograms formatter")
    func sr_957d573d_ak_g6r2_tonnageUnitKgMatchesKilograms() {
        #expect(IOSFormat.tonnage(12240, unit: .kg, locale: en) == "12,240")
    }

    @Test("tonnage(_:unit:) in lb converts and rounds to a whole grouped number")
    func sr_957d573d_ak_g6r2_tonnageUnitLbConverts() {
        // 1000 kg -> 2204.62... lb -> rounds to whole, grouped.
        #expect(IOSFormat.tonnage(1000, unit: .lb, locale: en) == "2,205")
    }

    @Test("duration formats hours+minutes or minutes-only")
    func sr_957d573d_ak_z0k7_durationFormatsExpected() {
        #expect(IOSFormat.duration(4320) == "1h 12m")
        #expect(IOSFormat.duration(2700) == "45m")
        #expect(IOSFormat.duration(0) == "0m")
    }

    @Test("hold formats m:ss, clamping negative seconds to 0:00")
    func sr_957d573d_ak_z0k7_holdFormatsExpected() {
        #expect(IOSFormat.hold(65) == "1:05")
        #expect(IOSFormat.hold(60) == "1:00")
        #expect(IOSFormat.hold(90) == "1:30")
        #expect(IOSFormat.hold(5) == "0:05")
        #expect(IOSFormat.hold(-3) == "0:00")
    }

    // MARK: - signedChange (issue #1133)

    @Test("a change in any unit carries a plus or the typographic minus, ±0 when it rounds to zero")
    func sr_957d573d_ak_nm0c_signedChangeCarriesTheTypographicSign() {
        #expect(IOSFormat.signedChange(3.2, locale: en) == "+3")
        #expect(IOSFormat.signedChange(-1, locale: en) == "\u{2212}1")
        #expect(IOSFormat.signedChange(-0.02, fractionDigits: 2, locale: en) == "\u{2212}0.02")
        #expect(IOSFormat.signedChange(1, fractionDigits: 1, locale: en) == "+1.0")
        #expect(IOSFormat.signedChange(-0.04, fractionDigits: 1, locale: en) == "±0")
    }

    // MARK: - signedPercent (issue #274)

    @Test("a positive fraction renders with an explicit + sign")
    func sr_957d573d_ak_prp3_signedPercentPositive() {
        #expect(IOSFormat.signedPercent(0.08, locale: en) == "+8 %")
    }

    @Test("a negative fraction renders with the typographic minus (U+2212), not a hyphen")
    func sr_957d573d_ak_prp3_signedPercentNegative() {
        let result = IOSFormat.signedPercent(-0.052, locale: en)
        #expect(result == "\u{2212}5 %")
        #expect(!result.contains("-")) // no plain ASCII hyphen anywhere
    }

    @Test("zero (after rounding) renders ±0 %, not +0 % or −0 %")
    func sr_957d573d_ak_prp3_signedPercentZero() {
        #expect(IOSFormat.signedPercent(0, locale: en) == "±0 %")
        // -0.001 → -0.1 % → rounds to 0 — still the zero glyph, not a signed one.
        #expect(IOSFormat.signedPercent(-0.001, locale: en) == "±0 %")
    }

    @Test("standard rounding: .5-and-above rounds away from zero, below stays down")
    func sr_957d573d_ak_prp3_signedPercentRounding() {
        #expect(IOSFormat.signedPercent(0.049, locale: en) == "+5 %")
        #expect(IOSFormat.signedPercent(0.044, locale: en) == "+4 %")
    }

    // MARK: - stopwatch

    @Test("stopwatch formats minutes:seconds under an hour")
    func sr_957d573d_ak_z0k7_stopwatchUnderHour() {
        #expect(IOSFormat.stopwatch(723) == "12:03")
        #expect(IOSFormat.stopwatch(59) == "00:59")
    }

    @Test("stopwatch adds hours past the one-hour boundary")
    func sr_957d573d_ak_z0k7_stopwatchHoursBoundary() {
        #expect(IOSFormat.stopwatch(3723) == "1:02:03")
        #expect(IOSFormat.stopwatch(3600) == "1:00:00")
    }

    @Test("stopwatch clamps negative seconds to 00:00")
    func sr_957d573d_ak_z0k7_stopwatchClampsNegative() {
        #expect(IOSFormat.stopwatch(-5) == "00:00")
    }

    @Test("stopwatch rounds before splitting into minutes/seconds, not after")
    func sr_957d573d_ak_z0k7_stopwatchRoundsBeforeSplit() {
        // 59.6 rounds to 60 first, THEN splits into 1:00 — splitting 59.6 first would floor to
        // 0:59 with the fraction dropped, and either order coincidentally agrees below 59.5.
        #expect(IOSFormat.stopwatch(59.6) == "01:00")
    }

    // MARK: - wholePercent / countBadge (issue #274, shared into the Statistics screen's Daily
    // and Plan segments by issue #365)

    @Test("wholePercent renders a whole percent with no sign")
    func sr_957d573d_ak_prp3_wholePercentRendersWholeNumber() {
        #expect(IOSFormat.wholePercent(0) == "0 %")
        #expect(IOSFormat.wholePercent(0.5) == "50 %")
        #expect(IOSFormat.wholePercent(1) == "100 %")
    }

    @Test("wholePercent rounds to the nearest whole percent")
    func sr_957d573d_ak_prp3_wholePercentRounds() {
        #expect(IOSFormat.wholePercent(0.876) == "88 %")
        #expect(IOSFormat.wholePercent(0.873) == "87 %")
    }

    @Test("countBadge shows an explicit + for a positive count, plain 0 for none")
    func sr_957d573d_ak_prp3_countBadgeFormatsExpected() {
        #expect(IOSFormat.countBadge(3) == "+3")
        #expect(IOSFormat.countBadge(0) == "0")
    }

    @Test("addedWeight prefixes an explicit plus, including +0 (issue #430)")
    func sr_957d573d_ak_rw20_addedWeightFormatsExpected() {
        #expect(IOSFormat.addedWeight(10, unit: .kg, locale: en) == "+10")
        #expect(IOSFormat.addedWeight(2.5, unit: .kg, locale: en) == "+2.5")
        #expect(IOSFormat.addedWeight(0, unit: .kg, locale: en) == "+0")
    }

    @Test("addedWeight converts into lb before formatting")
    func sr_957d573d_ak_rw20_addedWeightConvertsToLb() {
        #expect(IOSFormat.addedWeight(10, unit: .lb, locale: en) == "+22.05")
    }
}
