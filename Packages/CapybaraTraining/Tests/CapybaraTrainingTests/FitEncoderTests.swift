import Testing
import Foundation
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `FitEncoder` (issue #445): the FIT activity file Strava imports — framing and CRCs, message
/// order, and every field the strength and the (future) ride export rely on, read back through
/// the independent `FitTestDecoder`.
@Suite("FitEncoder")
struct FitEncoderTests {

    /// 2026-11-22 10:00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_795_341_600)

    private enum Global {
        static let fileID: UInt16 = 0
        static let session: UInt16 = 18
        static let lap: UInt16 = 19
        static let record: UInt16 = 20
        static let event: UInt16 = 21
        static let activity: UInt16 = 34
        static let set: UInt16 = 225
    }

    private func fitTime(_ date: Date) -> UInt64 {
        UInt64(date.timeIntervalSince1970 - 631_065_600)
    }

    private func strengthWorkout() -> FitWorkout {
        FitWorkout(
            activity: .strengthTraining,
            start: start,
            end: start.addingTimeInterval(1_800),
            timerSeconds: 1_500,
            sets: [
                .init(kind: .active, start: start.addingTimeInterval(60), durationSeconds: 15,
                      repetitions: 5, weightKg: 102.5, category: .squat),
                .init(kind: .rest, start: start.addingTimeInterval(75), durationSeconds: 120),
                .init(kind: .active, start: start.addingTimeInterval(195), durationSeconds: 45,
                      category: .plank)
            ]
        )
    }

    private func decode(_ workout: FitWorkout, timeZone: TimeZone = .gmt) throws -> FitTestDecoder.File {
        try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: timeZone))
    }

    // MARK: - Framing

    @Test("The file has a 14-byte FIT 2.0 header and both CRCs check out")
    func sr_0ae62754_ak_yy5y_framing() throws {
        let file = try decode(strengthWorkout())
        #expect(file.protocolVersion == 0x20)
        #expect(file.profileVersion == FitEncoder.profileVersion)
    }

    @Test("A flipped byte fails the file CRC")
    func sr_0ae62754_ak_yy5y_corruptionIsDetected() throws {
        var bytes = [UInt8](FitEncoder.encode(strengthWorkout(), timeZone: .gmt))
        bytes[20] ^= 0x01
        #expect(throws: FitTestDecoder.DecodeError.fileCRCMismatch) {
            try FitTestDecoder.decode(Data(bytes))
        }
    }

    @Test("The encoder's CRC matches the decoder's independent implementation")
    func sr_0ae62754_ak_yy5y_crcImplementationsAgree() {
        let samples: [[UInt8]] = [[], [0x00], [0xFF], Array(".FIT".utf8), Array(0...255)]
        for bytes in samples {
            #expect(FitEncoder.crc(bytes) == FitTestDecoder.crc(bytes))
        }
    }

    @Test("Dates are seconds since the FIT epoch (1989-12-31 UTC)")
    func sr_0ae62754_ak_yy5y_fitEpoch() {
        #expect(FitEncoder.fitTime(Date(timeIntervalSince1970: 631_065_610)) == 10)
        #expect(FitEncoder.fitTime(Date(timeIntervalSince1970: 0)) == 0)
    }

    // MARK: - Strength

    @Test("Messages come in activity order: file_id, start, sets, lap, stop, session, activity")
    func sr_0ae62754_ak_wwrx_messageOrder() throws {
        let globals = try decode(strengthWorkout()).messages.map(\.global)
        #expect(globals == [
            Global.fileID, Global.event, Global.set, Global.set, Global.set,
            Global.lap, Global.event, Global.session, Global.activity
        ])
    }

    @Test("file_id marks an activity from a development manufacturer")
    func sr_0ae62754_ak_wwrx_fileID() throws {
        let fileID = try #require(try decode(strengthWorkout()).messages(Global.fileID).first)
        #expect(fileID.fields[0] == 4)
        #expect(fileID.fields[1] == 255)
        #expect(fileID.fields[4] == fitTime(start))
    }

    @Test("The session is Weight Training with elapsed and moving time; unknown calories are absent")
    func sr_0ae62754_ak_s115_strengthSession() throws {
        let session = try #require(try decode(strengthWorkout()).messages(Global.session).first)
        #expect(session.fields[5] == 10)              // sport: training
        #expect(session.fields[6] == 20)              // sub_sport: strength_training
        #expect(session.fields[2] == fitTime(start))
        #expect(session.fields[253] == fitTime(start.addingTimeInterval(1_800)))
        #expect(session.fields[7] == 1_800_000)       // total_elapsed_time, ms
        #expect(session.fields[8] == 1_500_000)       // total_timer_time, ms
        #expect(session.fields[26] == 1)              // num_laps
        #expect(session.fields[11] == nil)            // total_calories
        #expect(session.fields[16] == nil)            // avg_heart_rate
    }

    @Test("Without laps the encoder writes one lap spanning the session")
    func sr_0ae62754_ak_wwrx_defaultLap() throws {
        let laps = try decode(strengthWorkout()).messages(Global.lap)
        #expect(laps.count == 1)
        #expect(laps.first?.fields[2] == fitTime(start))
        #expect(laps.first?.fields[7] == 1_800_000)
        #expect(laps.first?.fields[8] == 1_500_000)
    }

    @Test("A lap is stamped with its end")
    func sr_0ae62754_ak_wwrx_lapTimestamp() throws {
        let laps = try decode(strengthWorkout()).messages(Global.lap)
        #expect(laps.first?.fields[253] == fitTime(start.addingTimeInterval(1_800)))
        #expect(laps.first?.fields[254] == 0)         // message_index
    }

    @Test("Field values outside their FIT type are written as absent, never wrapped or trapped")
    func sr_0ae62754_ak_fvnb_fieldValueLimits() {
        #expect(FitEncoder.scaledSeconds(-3) == 0)
        #expect(FitEncoder.scaledSeconds(1.5) == 1_500)

        #expect(FitEncoder.centimeters(12.34) == 1_234)
        #expect(FitEncoder.centimeters(0) == 0)
        #expect(FitEncoder.centimeters(-1) == nil)
        #expect(FitEncoder.centimeters(.nan) == nil)
        #expect(FitEncoder.centimeters(.infinity) == nil)
        #expect(FitEncoder.centimeters(nil) == nil)

        #expect(FitEncoder.uint16(0) == 0)
        #expect(FitEncoder.uint16(65_534) == 65_534)
        #expect(FitEncoder.uint16(0xFFFF) == nil)     // FIT's own "invalid" marker
        #expect(FitEncoder.uint16(-1) == nil)
        #expect(FitEncoder.uint16(nil) == nil)
    }

    @Test("Counts, speeds and a set's weight outside their FIT type are absent too")
    func sr_0ae62754_ak_fvnb_moreFieldValueLimits() throws {
        #expect(FitEncoder.uint8(254) == 254)
        #expect(FitEncoder.uint8(0xFF) == nil)        // FIT's own "invalid" marker
        #expect(FitEncoder.uint8(300) == nil)
        #expect(FitEncoder.uint8(-1) == nil)
        #expect(FitEncoder.uint8(nil) == nil)

        #expect(FitEncoder.millimetersPerSecond(0.5) == 500)
        #expect(FitEncoder.millimetersPerSecond(0) == 0)
        #expect(FitEncoder.millimetersPerSecond(-1) == nil)
        #expect(FitEncoder.millimetersPerSecond(.nan) == nil)

        var workout = strengthWorkout()
        workout.sets = [
            .init(kind: .active, start: start.addingTimeInterval(60), durationSeconds: 15,
                  repetitions: 5, weightKg: 0, category: .squat)
        ]
        let set = try #require(try decode(workout).messages(Global.set).first)
        #expect(set.fields[3] == 5)
        #expect(set.fields[4] == nil)                 // no weight rather than 0 kg
    }

    @Test("A working set carries reps, weight (scale 16), category, start, duration and its end as timestamp")
    func sr_0ae62754_ak_s115_activeSetFields() throws {
        let set = try #require(try decode(strengthWorkout()).messages(Global.set).first)
        #expect(set.fields[5] == 1)                   // set_type: active
        #expect(set.fields[3] == 5)                   // repetitions
        #expect(set.fields[4] == 1_640)               // 102.5 kg × 16
        #expect(set.fields[9] == 1)                   // weight_display_unit: kilogram
        #expect(set.fields[7] == UInt64(FitExerciseCategory.squat.rawValue))
        #expect(set.fields[8] == nil)                 // category_subtype
        #expect(set.fields[6] == fitTime(start.addingTimeInterval(60)))
        #expect(set.fields[0] == 15_000)              // duration, ms
        #expect(set.fields[254] == fitTime(start.addingTimeInterval(75)))
        #expect(set.fields[10] == 0)                  // message_index
    }

    @Test("A rest set has no reps, weight or category")
    func sr_0ae62754_ak_s115_restSetFields() throws {
        let rest = try decode(strengthWorkout()).messages(Global.set)[1]
        #expect(rest.fields[5] == 0)
        #expect(rest.fields[3] == nil)
        #expect(rest.fields[4] == nil)
        #expect(rest.fields[7] == nil)
        #expect(rest.fields[0] == 120_000)
        #expect(rest.fields[10] == 1)
    }

    @Test("A held set without reps or weight leaves both absent")
    func sr_0ae62754_ak_s115_heldSetFields() throws {
        let held = try decode(strengthWorkout()).messages(Global.set)[2]
        #expect(held.fields[3] == nil)
        #expect(held.fields[4] == nil)
        #expect(held.fields[9] == nil)
        #expect(held.fields[0] == 45_000)
        #expect(held.fields[7] == UInt64(FitExerciseCategory.plank.rawValue))
    }

    @Test("Timer events bracket the workout: start at the start, stop_all at the end")
    func sr_0ae62754_ak_wwrx_timerEvents() throws {
        let events = try decode(strengthWorkout()).messages(Global.event)
        #expect(events.map { $0.fields[1] } == [0, 4])
        #expect(events.map { $0.fields[253] } == [fitTime(start), fitTime(start.addingTimeInterval(1_800))])
    }

    @Test("The activity's local timestamp applies the time zone offset")
    func sr_0ae62754_ak_wwrx_activityLocalTimestamp() throws {
        let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
        let activity = try #require(try decode(strengthWorkout(), timeZone: berlin).messages(Global.activity).first)
        let end = start.addingTimeInterval(1_800)
        #expect(activity.fields[253] == fitTime(end))
        #expect(activity.fields[5] == fitTime(end) + 3_600)
        #expect(activity.fields[1] == 1)              // num_sessions
        #expect(activity.fields[0] == 1_500_000)
    }

    @Test("Moving time defaults to the elapsed time when the workout has none")
    func sr_0ae62754_ak_wwrx_timerDefaultsToElapsed() throws {
        var workout = strengthWorkout()
        workout.timerSeconds = nil
        let session = try #require(try decode(workout).messages(Global.session).first)
        #expect(session.fields[8] == 1_800_000)
    }

    // MARK: - Ride (prepared for the cycling export)

    private func rideWorkout() -> FitWorkout {
        let samples = (0..<4).map { second in
            FitWorkout.Sample(
                time: start.addingTimeInterval(Double(second)),
                heartRate: second == 3 ? nil : 140 + second,
                power: 200 + second * 10,
                cadence: 90
            )
        }
        return FitWorkout(
            activity: .indoorCycling,
            start: start,
            end: start.addingTimeInterval(4),
            calories: 52,
            laps: [
                .init(start: start, end: start.addingTimeInterval(1)),
                .init(start: start.addingTimeInterval(2), end: start.addingTimeInterval(4))
            ],
            samples: samples
        )
    }

    @Test("A ride writes one record per sample with heart rate, power and cadence; missing values are absent")
    func sr_575e01da_ak_nv0s_rideRecords() throws {
        let records = try decode(rideWorkout()).messages(Global.record)
        #expect(records.count == 4)
        #expect(records.map { $0.fields[7] } == [200, 210, 220, 230])
        #expect(records.map { $0.fields[3] } == [140, 141, 142, nil])
        #expect(records.allSatisfy { $0.fields[4] == 90 })
        #expect(records.map { $0.fields[253] } == (0..<4).map { fitTime(start) + UInt64($0) })
    }

    @Test("A ride session is indoor cycling with calories and averages/maxima over its samples")
    func sr_575e01da_ak_nv0s_rideSession() throws {
        let session = try #require(try decode(rideWorkout()).messages(Global.session).first)
        #expect(session.fields[5] == 2)               // sport: cycling
        #expect(session.fields[6] == 6)               // sub_sport: indoor_cycling
        #expect(session.fields[11] == 52)
        #expect(session.fields[20] == 215)            // avg_power
        #expect(session.fields[21] == 230)            // max_power
        #expect(session.fields[16] == 141)            // avg_heart_rate
        #expect(session.fields[17] == 142)            // max_heart_rate
        #expect(session.fields[18] == 90)             // avg_cadence
        #expect(session.fields[26] == 2)              // num_laps
    }

    @Test("Each ride lap averages only its own samples: start up to its end, the last one inclusive")
    func sr_575e01da_ak_nv0s_rideLaps() throws {
        let laps = try decode(rideWorkout()).messages(Global.lap)
        #expect(laps.count == 2)
        #expect(laps.map { $0.fields[19] } == [200, 225])   // avg_power
        #expect(laps.map { $0.fields[20] } == [200, 230])   // max_power
        #expect(laps.map { $0.fields[254] } == [0, 1])      // message_index
        #expect(laps.allSatisfy { $0.fields[25] == 2 && $0.fields[39] == 6 })
    }

    @Test("Out-of-range sample values are written as absent, never wrapped")
    func sr_0ae62754_ak_fvnb_outOfRangeValues() throws {
        var workout = rideWorkout()
        workout.samples = [.init(time: start, heartRate: 300, power: -5, cadence: 255)]
        let record = try #require(try decode(workout).messages(Global.record).first)
        #expect(record.fields[3] == nil)
        #expect(record.fields[7] == nil)
        #expect(record.fields[4] == nil)
    }
}
