import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #1094: a finished ride's page leads with three figures that fit the ride and lists the
/// rest below them.
@Suite("RideFigureLayout")
struct RideFigureLayoutTests {

    private typealias Figure = RideFigureLayout.Figure

    private static let all = Set(Figure.allCases)

    @Test("A ride against a plan leads with time in target, weighted power and heart rate")
    func sr_f45161_ak_hmh3_plannedRide() {
        let kind = RideFigureLayout.kind(hasTimeInTarget: true, hasRoute: false)
        #expect(kind == .planned)
        // A plan wins over a route.
        #expect(RideFigureLayout.kind(hasTimeInTarget: true, hasRoute: true) == .planned)
        #expect(RideFigureLayout.lead(kind, available: Self.all) == [.inTarget, .weightedPower, .heartRate])
    }

    @Test("A ride outside with a route leads with distance, time and climbing")
    func sr_f45161_ak_ph6f_outdoorRide() {
        let kind = RideFigureLayout.kind(hasTimeInTarget: false, hasRoute: true)
        #expect(kind == .outdoor)
        var available = Self.all
        available.remove(.inTarget)
        available.remove(.cadenceInTarget)
        #expect(RideFigureLayout.lead(kind, available: available) == [.distance, .time, .climbing])
    }

    @Test("A ride indoors without a plan leads with weighted power, time and heart rate")
    func sr_f45161_ak_sj55_otherRide() {
        let kind = RideFigureLayout.kind(hasTimeInTarget: false, hasRoute: false)
        #expect(kind == .other)
        let available: Set<Figure> = [.time, .weightedPower, .averagePower, .maxPower, .heartRate, .cadence, .work]
        #expect(RideFigureLayout.lead(kind, available: available) == [.weightedPower, .time, .heartRate])
    }

    @Test("Average power stands in for weighted power, the next fitting figure for climbing")
    func sr_f45161_ak_zgnf_missingFiguresAreReplaced() {
        let indoor: Set<Figure> = [.time, .averagePower, .heartRate, .inTarget]
        #expect(RideFigureLayout.lead(.planned, available: indoor) == [.inTarget, .averagePower, .heartRate])
        let flat: Set<Figure> = [.distance, .time, .speed, .heartRate]
        #expect(RideFigureLayout.lead(.outdoor, available: flat) == [.distance, .time, .speed])
        // Without power or heart rate the free ride still leads with what it has.
        let bare: Set<Figure> = [.time, .cadence]
        #expect(RideFigureLayout.lead(.other, available: bare) == [.time, .cadence])
    }

    @Test("Every figure stands once, among the three or in the list below")
    func sr_f45161_ak_nmjz_nothingDropsOut() {
        let cases: [(RideFigureLayout.Kind, Set<Figure>)] = [
            (.planned, Self.all),
            (.outdoor, [.distance, .time, .elapsed, .climbing, .speed, .heartRate, .work]),
            (.other, [.time, .averagePower, .cadence]),
            (.other, [])
        ]
        for (kind, available) in cases {
            let lead = RideFigureLayout.lead(kind, available: available)
            let rest = RideFigureLayout.rest(available: available, lead: lead)
            #expect(lead.count <= RideFigureLayout.leadCount)
            #expect(lead.count + rest.count == available.count)
            #expect(Set(lead + rest) == available)
        }
        #expect(Set(RideFigureLayout.order) == Self.all)
        #expect(RideFigureLayout.order.count == Figure.allCases.count)
    }
}
