import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #897: devices and screen stay awake only while the ride runs.
struct RideDeviceRestTests {
    @Test("A paused or not started ride lets its devices go after five minutes in the background")
    func sr_b6470b7c_ak_d4wn_devicesRest() {
        #expect(RideDeviceRest.grace == 300)
        var rest = RideDeviceRest()
        // In the front a paused ride keeps its devices however long it waits.
        let rests1 = rest.devicesRest(isRunning: false, at: 0)
        #expect(!rests1)
        let rests2 = rest.devicesRest(isRunning: false, at: 10_000)
        #expect(!rests2)
        // Paused long before: the five minutes count from going to the background.
        rest.enteredBackground(at: 10_000)
        let rests3 = rest.devicesRest(isRunning: false, at: 10_299)
        #expect(!rests3)
        let rests4 = rest.devicesRest(isRunning: false, at: 10_300)
        #expect(rests4)
        // Back in the front: nothing goes.
        rest.becameActive()
        let rests5 = rest.devicesRest(isRunning: false, at: 20_000)
        #expect(!rests5)

        // A running ride keeps them in the background, however long.
        var riding = RideDeviceRest()
        riding.enteredBackground(at: 0)
        let rests6 = riding.devicesRest(isRunning: true, at: 0)
        #expect(!rests6)
        let rests7 = riding.devicesRest(isRunning: true, at: 3_600)
        #expect(!rests7)
        // The plan's end pauses it in the background: five minutes from the pause.
        let rests8 = riding.devicesRest(isRunning: false, at: 3_700)
        #expect(!rests8)
        let rests9 = riding.devicesRest(isRunning: false, at: 3_999)
        #expect(!rests9)
        let rests10 = riding.devicesRest(isRunning: false, at: 4_000)
        #expect(rests10)
        // Going to the background twice keeps the first time.
        var twice = RideDeviceRest()
        twice.enteredBackground(at: 100)
        twice.enteredBackground(at: 200)
        #expect(twice.backgroundSince == 100)
    }

    @Test("The screen's automatic lock is off only while the stopwatch runs")
    func sr_b6470b7c_ak_v9zy_screenLock() {
        #expect(RideDeviceRest.keepsScreenAwake(isRunning: true))
        #expect(!RideDeviceRest.keepsScreenAwake(isRunning: false))
    }
}
