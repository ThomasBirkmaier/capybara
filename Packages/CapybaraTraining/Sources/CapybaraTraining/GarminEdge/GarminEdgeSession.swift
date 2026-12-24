import Foundation

/// The Bluetooth connection to an Edge, once its Multi-Link characteristics are ready: the app
/// gives CoreBluetooth, the tests a simulated Edge.
@MainActor public protocol GarminEdgeLink: AnyObject {
    /// The longest write the connection takes, in bytes.
    var maximumWriteLength: Int { get }
    /// Every notification of the receive characteristic, handle byte first.
    var onReceive: ((Data) -> Void)? { get set }
    /// The connection ended.
    var onDisconnect: (() -> Void)? { get set }
    func write(_ data: Data)
}

/// Why an import from the Edge stopped (SR-6d78e9), each with what the athlete can do.
nonisolated public enum GarminEdgeError: Error, Equatable, Sendable, LocalizedError {
    case notPaired
    case bluetoothOff
    case bluetoothNotAllowed
    case notReachable
    case channelRefused
    case unexpectedAnswer
    case interrupted
    case importRunning

    public var errorDescription: String? {
        switch self {
        case .notPaired:
            String(localized: "No Garmin Edge is paired. Pair it under Devices.")
        case .bluetoothOff:
            String(localized: "Bluetooth is off. Turn it on in Control Center and try again.")
        case .bluetoothNotAllowed:
            // Issue #1098: the screens showing it add "Open Settings".
            String(localized: "Capybara may not use Bluetooth.")
        case .notReachable:
            String(localized: "The Edge is out of reach. Switch it on, keep it next to the phone and try again.")
        case .channelRefused:
            String(localized: "The Edge refused to hand over its files. Close Garmin Connect and try again.")
        case .unexpectedAnswer:
            String(localized: """
                The Edge answered in a way Capybara doesn't understand. A Garmin firmware update may have \
                changed how it talks; nothing was imported.
                """)
        case .interrupted:
            String(localized: "The connection to the Edge broke off. Keep the Edge close and load again.")
        case .importRunning:
            String(localized: "An import from the Edge is already running.")
        }
    }
}

/// A conversation with an Edge over Multi-Link and GFDI (SR-f4dbfb): opens the file channel,
/// taking it over from another app when it is held (SR-9c80d6), answers what the Edge asks
/// along the way, and reads its directory and files. It only ever sends acknowledgements,
/// download requests, its configuration and the "ready to sync" event, so nothing on the Edge
/// changes (SR-903dc7).
@MainActor public final class GarminEdgeSession {
    /// The Multi-Link client id the app registers with ("CAPY").
    public static let clientID: UInt64 = 0x4341_5059
    /// Every GFDI message type the app sends. None of them deletes, uploads or flags a file.
    public static let sentMessageTypes: Set<UInt16> = [
        GFDIMessageType.response, GFDIMessageType.downloadRequest,
        GFDIMessageType.systemEvent, GFDIMessageType.configuration
    ]
    /// The client ids closed to take the file channel over; Garmin Connect's is not published.
    static let otherClientIDs: [UInt64] = Array(0...16) + [0xFFFF_FFFF, .max]
    private static let syncReadyEvent: UInt8 = 8
    /// The messages that move a conversation on; anything else the Edge sends now and then.
    private static let progressTypes: Set<UInt16> = [
        GFDIMessageType.response, GFDIMessageType.fileTransferData,
        GFDIMessageType.deviceInformation, GFDIMessageType.configuration
    ]

    /// How long the session waits without any answer before it gives up.
    public var timeout: Duration
    /// Called while a file arrives: bytes received of the file's size.
    public var onFileProgress: ((Int, UInt32) -> Void)?

    private let link: GarminEdgeLink
    private var handle: UInt8?
    private var assembler = GFDIFrameAssembler()
    private var registerStatus: UInt8?
    private var configurationAcknowledged = false
    private var disconnected = false
    private var download: Download?
    private var waiter: Waiter?
    /// Watchdog ticks since the last answer that moved the conversation on. Counted in ticks,
    /// not on the clock, so a busy main actor that delays both the answer and the watchdog
    /// doesn't count as the Edge's silence.
    private var idleTicks = 0
    private static let tick: Duration = .milliseconds(50)

    private struct Download {
        var slot: UInt16
        var limit: UInt32?
        var status: (UInt8, UInt8)?
        var size: UInt32 = 0
        var data = Data()

        var target: Int {
            guard let limit else { return Int(size) }
            return Int(min(limit, size))
        }
    }

    private struct Waiter {
        var check: () -> Result<Void, any Error>?
        var continuation: CheckedContinuation<Void, any Error>
    }

    public init(link: GarminEdgeLink, timeout: Duration = .seconds(10)) {
        self.link = link
        self.timeout = timeout
        link.onReceive = { [weak self] data in self?.receive(data) }
        link.onDisconnect = { [weak self] in
            self?.disconnected = true
            self?.evaluate()
        }
    }

    /// Whether the connection is still up; a timeout on a live connection is one silent slot.
    public var isConnected: Bool { !disconnected }

    // MARK: Opening

    /// Opens the file channel and answers the Edge's greeting. When another app holds the
    /// channel, closes the other clients and registers again.
    public func open() async throws {
        try await register()
        if registerStatus != 0 {
            for client in Self.otherClientIDs where client != Self.clientID {
                link.write(MultiLinkControl.closeAll(client: client).encoded)
            }
            try await register()
            guard registerStatus == 0 else { throw GarminEdgeError.channelRefused }
        }
        try await wait(failing: .unexpectedAnswer) { $0.configurationAcknowledged }
        var event = GarminWriter()
        event.u8(Self.syncReadyEvent)
        event.u8(0)
        send(GFDIMessage(type: GFDIMessageType.systemEvent, payload: event.data))
    }

    private func register() async throws {
        registerStatus = nil
        link.write(MultiLinkControl.register(client: Self.clientID, service: MultiLinkControl.gfdiService).encoded)
        try await wait(failing: .unexpectedAnswer) { $0.registerStatus != nil }
    }

    // MARK: Files

    /// The Edge's directory: the files no app has collected yet.
    public func directory() async throws -> [GarminDirectoryEntry] {
        guard let data = try await read(slot: 0, limit: nil) else { throw GarminEdgeError.unexpectedAnswer }
        return GarminDirectoryEntry.entries(data.data)
    }

    /// The file in `slot` with its full size, at most `limit` bytes of it; nil when the slot
    /// holds no file or the Edge refuses it.
    public func read(slot: UInt16, limit: UInt32?) async throws -> (size: UInt32, data: Data)? {
        guard download == nil else { throw GarminEdgeError.importRunning }
        download = Download(slot: slot, limit: limit)
        defer { download = nil }
        var request = GarminWriter()
        request.u16(slot)
        request.u32(0) // offset
        request.u8(1) // a new transfer
        request.u16(0) // CRC seed
        request.u32(limit ?? 0) // 0: the whole file
        send(GFDIMessage(type: GFDIMessageType.downloadRequest, payload: request.data))
        try await wait(failing: .interrupted) { $0.download?.status != nil }
        guard let current = download, let status = current.status,
              status.0 == 0, status.1 == 0, current.size > 0 else { return nil }
        try await wait(failing: .interrupted) { session in
            guard let download = session.download else { return true }
            return download.data.count >= download.target
        }
        guard let finished = download else { return nil }
        return (finished.size, finished.data.prefix(finished.target))
    }

    // MARK: Receiving

    private func receive(_ data: Data) {
        guard let first = data.first else { return }
        if first == 0 {
            control(MultiLinkControl(data.dropFirst()))
        } else if first == handle {
            for message in assembler.feed(data.dropFirst()) { handle(message) }
        }
        evaluate()
    }

    private func control(_ message: MultiLinkControl) {
        guard case let .registered(client, service, status, handle) = message,
              client == Self.clientID, service == MultiLinkControl.gfdiService else { return }
        registerStatus = status
        idleTicks = 0
        if status == 0 {
            self.handle = handle
            assembler = GFDIFrameAssembler()
        }
    }

    private func handle(_ message: GFDIMessage) {
        var reader = GarminReader(message.payload)
        // Only answers that move the conversation on count as activity: the Edge's periodic
        // requests must not keep a stalled transfer waiting forever.
        if Self.progressTypes.contains(message.type) { idleTicks = 0 }
        switch message.type {
        case GFDIMessageType.deviceInformation:
            acknowledge(message.type, extra: Self.ownDeviceInformation)
        case GFDIMessageType.configuration:
            acknowledge(message.type)
            send(GFDIMessage(type: GFDIMessageType.configuration, payload: message.payload))
        case GFDIMessageType.currentTimeRequest:
            acknowledge(message.type, extra: Self.currentTime(reference: reader.u32(), now: .now))
        case GFDIMessageType.response:
            let request = reader.u16()
            let status = reader.u8()
            if request == GFDIMessageType.configuration { configurationAcknowledged = true }
            if request == GFDIMessageType.downloadRequest, download?.status == nil {
                let downloadStatus = reader.u8()
                download?.status = (status, downloadStatus)
                download?.size = reader.u32()
            }
        case GFDIMessageType.fileTransferData:
            receivePart(&reader)
        default:
            acknowledge(message.type)
        }
    }

    /// Appends a part once, at the offset it belongs to, and acknowledges the next offset.
    private func receivePart(_ reader: inout GarminReader) {
        _ = reader.u8() // flags
        _ = reader.u16() // CRC of the data so far
        let offset = reader.u32()
        let part = reader.rest()
        guard var current = download else {
            // A late part of a transfer that already ended: acknowledged as received.
            var next = GarminWriter()
            next.u8(0)
            // Review L10: wrapping, so a part claiming the very last offset can't stop the app.
            next.u32(offset &+ UInt32(clamping: part.count))
            acknowledge(GFDIMessageType.fileTransferData, extra: next.data)
            return
        }
        // Review L10: no file on an Edge comes near the activity file limit; a device that keeps
        // sending isn't given more memory.
        if offset == UInt32(clamping: current.data.count),
           current.data.count + part.count <= FileLimits.activityFileBytes {
            current.data.append(part)
        }
        download = current
        var next = GarminWriter()
        next.u8(0)
        next.u32(UInt32(clamping: current.data.count))
        acknowledge(GFDIMessageType.fileTransferData, extra: next.data)
        if current.limit == nil, current.slot != 0 { onFileProgress?(current.data.count, current.size) }
    }

    // MARK: Sending

    private func send(_ message: GFDIMessage) {
        guard let handle else { return }
        for write in message.writes(handle: handle, maximumWrite: link.maximumWriteLength) { link.write(write) }
    }

    private func acknowledge(_ type: UInt16, extra: Data = Data()) {
        var payload = GarminWriter()
        payload.u16(type)
        payload.u8(0)
        payload.bytes(extra)
        send(GFDIMessage(type: GFDIMessageType.response, payload: payload.data))
    }

    /// What the app tells the Edge about itself: the protocol version, placeholder product and
    /// unit numbers and a software version the Edge accepts from a phone app.
    static var ownDeviceInformation: Data {
        var writer = GarminWriter()
        writer.u16(150) // protocol version
        writer.u16(0xFFFF) // product number
        writer.u32(0xFFFF_FFFF) // unit number
        writer.u16(7791) // software version
        writer.u16(0xFFFF) // largest packet
        writer.string("Capybara")
        writer.string("Capybara")
        writer.string("iPhone")
        writer.u8(1) // protocol flags
        return writer.data
    }

    /// The answer to a current-time request: reference, time, offset to UTC, no daylight change.
    static func currentTime(reference: UInt32, now: Date, timeZone: TimeZone = .current) -> Data {
        var writer = GarminWriter()
        writer.u32(reference)
        writer.u32(GarminTime.seconds(now))
        writer.u32(UInt32(bitPattern: Int32(timeZone.secondsFromGMT(for: now))))
        writer.u32(0)
        writer.u32(0)
        return writer.data
    }

    // MARK: Waiting

    /// Waits until `condition` holds; throws `failure` after `timeout` without any answer, and
    /// `interrupted` when the connection ends.
    private func wait(
        failing failure: GarminEdgeError, until condition: @escaping (GarminEdgeSession) -> Bool
    ) async throws {
        let check: () -> Result<Void, any Error>? = { [weak self] in
            guard let self else { return .failure(GarminEdgeError.interrupted) }
            if condition(self) { return .success(()) }
            if disconnected { return .failure(GarminEdgeError.interrupted) }
            if Self.tick * idleTicks > timeout { return .failure(failure) }
            return nil
        }
        idleTicks = 0
        if let result = check() { return try result.get() }
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tick)
                guard !Task.isCancelled else { return }
                self?.idleTicks += 1
                self?.evaluate()
            }
        }
        defer { watchdog.cancel() }
        try await withCheckedThrowingContinuation { continuation in
            waiter = Waiter(check: check, continuation: continuation)
        }
    }

    private func evaluate() {
        guard let waiter, let result = waiter.check() else { return }
        self.waiter = nil
        waiter.continuation.resume(with: result)
    }
}
