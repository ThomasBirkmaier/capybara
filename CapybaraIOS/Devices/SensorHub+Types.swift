import Foundation
import CapybaraTraining

/// What the sensor hub tells the screens about Bluetooth and the devices.
extension SensorHub {
    enum Availability: Equatable {
        case unknown
        case ready
        case poweredOff
        case unauthorized
        case unsupported
    }

    enum LinkState: Equatable {
        /// Waiting for the device to appear (also after a drop — CoreBluetooth retries on its own).
        case connecting
        case connected
        /// Issue #896: the phone doesn't know the device and a scan didn't find it; it needs
        /// pairing again (a new iPhone, reset network settings).
        case notFound
    }

    struct Discovered: Identifiable, Equatable {
        let id: UUID
        var name: String
        /// The roles the device advertises a service for.
        var roles: Set<PairedSensors.Role>
        var rssi: Int
        /// False when the device gave no name and `name` is a stand-in.
        var isNamed = true
        /// Issue #928: Shimano's maker data — offered as electronic shifting.
        var isShimano = false
        /// Issue #928: advertises the Battery Service (the right Assioma pedal does, alone).
        var offersBattery = false
    }
}
