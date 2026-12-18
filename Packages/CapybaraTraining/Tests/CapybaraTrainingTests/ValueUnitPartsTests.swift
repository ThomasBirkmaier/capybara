import Testing
@testable import CapybaraTraining

/// How a formatted value splits into its loud number and quiet unit runs (issue #955).
struct ValueUnitPartsTests {
    typealias Run = ValueUnitParts.Run

    @Test("A value with its unit splits into the number and the unit with its space")
    func sr_856296_ak_kntb_valueAndUnit() {
        #expect(ValueUnitParts.runs("135.3 kg") == [Run("135.3", isUnit: false), Run(" kg", isUnit: true)])
        #expect(ValueUnitParts.runs("52 min") == [Run("52", isUnit: false), Run(" min", isUnit: true)])
    }

    @Test("Units between numbers stay small, every number stays loud")
    func sr_856296_ak_gmht_unitsBetweenNumbers() {
        #expect(ValueUnitParts.runs("1 h 05 min") == [
            Run("1", isUnit: false), Run(" h", isUnit: true),
            Run(" 05", isUnit: false), Run(" min", isUnit: true)
        ])
    }

    @Test("Grouping spaces and non-breaking spaces keep a number in one run")
    func sr_856296_ak_kntb_groupingSpaces() {
        #expect(ValueUnitParts.runs("12\u{202F}240 kg") == [
            Run("12\u{202F}240", isUnit: false), Run(" kg", isUnit: true)
        ])
        #expect(ValueUnitParts.runs("3\u{00A0}%") == [Run("3", isUnit: false), Run("\u{00A0}%", isUnit: true)])
    }

    @Test("Text without a digit stays one value run")
    func sr_856296_ak_jrwr_noDigits() {
        #expect(ValueUnitParts.runs("—") == [Run("—", isUnit: false)])
        #expect(ValueUnitParts.runs("Off") == [Run("Off", isUnit: false)])
        #expect(ValueUnitParts.runs("") == [])
    }

    @Test("A label that carries a digit reads as a unit beside the number")
    func sr_856296_ak_xtjr_labelWithDigit() {
        #expect(ValueUnitParts.runs("e1RM 135.3 kg") == [
            Run("e1RM", isUnit: true), Run(" 135.3", isUnit: false), Run(" kg", isUnit: true)
        ])
        #expect(ValueUnitParts.runs("−3 W") == [Run("−3", isUnit: false), Run(" W", isUnit: true)])
    }

    @Test("A bare number or a clock is one value run")
    func sr_856296_ak_jxqr_bareNumbers() {
        #expect(ValueUnitParts.runs("1:02:13") == [Run("1:02:13", isUnit: false)])
        #expect(ValueUnitParts.runs("+2.5") == [Run("+2.5", isUnit: false)])
    }

    @Test("A placeholder with its unit stays one value run, a superscript stays in its unit")
    func sr_856296_ak_jxqr_sr_856296_ak_h7tq_placeholderAndSuperscript() {
        #expect(ValueUnitParts.runs("— W") == [Run("— W", isUnit: false)])
        #expect(ValueUnitParts.runs("12 m²") == [Run("12", isUnit: false), Run(" m²", isUnit: true)])
    }
}
