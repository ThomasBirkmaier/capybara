import Foundation
import CapybaraTraining

/// A simulated Garmin Edge for the Edge import's tests (issue #799): it holds files in slots,
/// lists the ones not yet collected, can have its file channel held by another app, break off a
/// transfer, hand out a file with a broken checksum, and records everything the app sends.
@MainActor public final class FakeGarminEdge: GarminEdgeLink {
    public var maximumWriteLength = 20
    public var onReceive: ((Data) -> Void)?
    public var onDisconnect: (() -> Void)?

    /// Files by slot.
    public var files: [UInt16: Data] = [:]
    /// The slots the Edge's directory lists as not yet collected.
    public var listed: Set<UInt16> = []
    /// Slots that answer a download with an error.
    public var refusing: Set<UInt16> = []
    /// Slots whose download request gets no answer at all.
    public var ignoring: Set<UInt16> = []
    /// Issue #1116: from a download request for this slot on, the Edge answers nothing more, its
    /// list included, while the connection stays up.
    public var goesQuietAt: UInt16?
    private var isQuiet = false
    /// Garmin Connect's client id while it holds the file channel; nil when the channel is free.
    public var channelHolder: UInt64?
    /// Slots whose full transfer stops halfway: the Edge goes silent.
    public var breaking: Set<UInt16> = []
    /// Sends every transfer part twice.
    public var repeatsParts = false
    /// Slots whose full file arrives with its last byte changed.
    public var corrupted: Set<UInt16> = []
    /// Bytes per transfer part.
    public var partSize = 200
    /// Requests the Edge sends now and then during a conversation (time, others).
    public var extraRequests: [GFDIMessage] = []

    public private(set) var sentControl: [MultiLinkControl] = []
    public private(set) var sentMessages: [GFDIMessage] = []
    /// Slots and requested lengths of every download request.
    public private(set) var downloads: [(slot: UInt16, length: UInt32)] = []

    public static let handle: UInt8 = 0x47
    private var assembler = GFDIFrameAssembler()
    private var outbox: [Data] = []
    private var delivering = false
    private var silent = false

    public init() {}

    /// Lets the Edge talk again after a break, as after reconnecting.
    public func reconnect() {
        silent = false
        breaking = []
        assembler = GFDIFrameAssembler()
    }

    public func write(_ data: Data) {
        guard let first = data.first else { return }
        if first == 0 {
            control(MultiLinkControl(data.dropFirst()))
        } else if first == Self.handle {
            for message in assembler.feed(data.dropFirst()) { received(message) }
        }
    }

    public func disconnect() {
        silent = true
        Task { @MainActor [weak self] in self?.onDisconnect?() }
    }

    // MARK: Control

    private func control(_ message: MultiLinkControl) {
        sentControl.append(message)
        switch message {
        case let .register(client, service):
            if let holder = channelHolder, holder != client {
                let refused = MultiLinkControl.registered(client: client, service: service, status: 3, handle: 0)
                deliver(refused.encoded)
                return
            }
            let registered = MultiLinkControl.registered(
                client: client, service: service, status: 0, handle: Self.handle
            )
            deliver(registered.encoded)
            greet()
        case let .closeAll(client):
            if client == channelHolder { channelHolder = nil }
            deliver(MultiLinkControl.closedAll(client: client, status: 0).encoded)
        default:
            break
        }
    }

    /// Device information and configuration, as an Edge sends them after registration.
    private func greet() {
        var info = GarminWriter()
        info.u16(151); info.u16(4062); info.u32(1); info.u16(3021); info.u16(512)
        info.string("Edge"); info.string("Edge"); info.string("840")
        send(GFDIMessage(type: GFDIMessageType.deviceInformation, payload: info.data))
        var configuration = GarminWriter()
        configuration.u8(2); configuration.u8(0xF9); configuration.u8(0xBE)
        send(GFDIMessage(type: GFDIMessageType.configuration, payload: configuration.data))
        for request in extraRequests { send(request) }
    }

    // MARK: Messages

    private func received(_ message: GFDIMessage) {
        sentMessages.append(message)
        guard message.type == GFDIMessageType.downloadRequest else {
            if message.type == GFDIMessageType.configuration { respond(to: message.type) }
            return
        }
        var reader = GarminReader(message.payload)
        let slot = reader.u16()
        _ = reader.u32()
        _ = reader.u8()
        _ = reader.u16()
        let length = reader.u32()
        downloads.append((slot, length))
        if slot == goesQuietAt { isQuiet = true }
        guard !isQuiet, !ignoring.contains(slot) else { return }
        let file = slot == 0 ? directory : files[slot]
        guard let file, !refusing.contains(slot) else {
            respond(to: message.type, status: 0, extra: [1, 0, 0, 0, 0])
            return
        }
        var extra = GarminWriter()
        extra.u8(0)
        extra.u32(UInt32(file.count))
        respond(to: message.type, status: 0, extra: [UInt8](extra.data))
        var content = length > 0 ? file.prefix(Int(length)) : file
        if length == 0, corrupted.contains(slot), let last = content.last {
            content[content.index(before: content.endIndex)] = last ^ 0xFF
        }
        var offset = 0
        while offset < content.count {
            if length == 0, breaking.contains(slot), offset >= content.count / 2 {
                silent = true
                return
            }
            let end = min(offset + partSize, content.count)
            var part = GarminWriter()
            part.u8(0); part.u16(0); part.u32(UInt32(offset))
            let from = content.index(content.startIndex, offsetBy: offset)
            part.bytes(content[from..<content.index(content.startIndex, offsetBy: end)])
            send(GFDIMessage(type: GFDIMessageType.fileTransferData, payload: part.data))
            if repeatsParts { send(GFDIMessage(type: GFDIMessageType.fileTransferData, payload: part.data)) }
            offset = end
        }
    }

    /// File slot 0: a header entry, then the listed files.
    private var directory: Data {
        var writer = GarminWriter()
        writer.u16(0); writer.u8(1); writer.u8(0); writer.u16(0)
        writer.u8(0); writer.u8(0); writer.u32(0); writer.u32(0)
        for slot in listed.sorted() {
            let file = files[slot] ?? Data()
            let head = FitFileHead.parse(file)
            writer.u16(slot)
            writer.u8(128)
            writer.u8(head?.isActivity == true ? 4 : 32)
            writer.u16(slot)
            writer.u8(0)
            writer.u8(0xA0)
            writer.u32(UInt32(file.count))
            writer.u32(head?.created.map(GarminTime.seconds) ?? 0)
        }
        return writer.data
    }

    private func respond(to type: UInt16, status: UInt8 = 0, extra: [UInt8] = []) {
        var payload = GarminWriter()
        payload.u16(type)
        payload.u8(status)
        payload.bytes(Data(extra))
        send(GFDIMessage(type: GFDIMessageType.response, payload: payload.data))
    }

    /// Sends a message split into notifications of `maximumWriteLength` bytes.
    public func send(_ message: GFDIMessage) {
        for write in message.writes(handle: Self.handle, maximumWrite: maximumWriteLength) { deliver(write) }
    }

    private func deliver(_ data: Data) {
        guard !silent else { return }
        outbox.append(data)
        guard !delivering else { return }
        delivering = true
        Task { @MainActor [weak self] in
            while let self, !self.outbox.isEmpty {
                let next = self.outbox.removeFirst()
                if !self.silent { self.onReceive?(next) }
                await Task.yield()
            }
            self?.delivering = false
        }
    }
}
