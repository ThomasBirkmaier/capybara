import Foundation
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The import from a Garmin Edge over Bluetooth (issue #799), against a simulated Edge.
@MainActor
struct GarminEdgeImportTests {
    // MARK: Fixtures

    static let base = Date(timeIntervalSince1970: 1_780_000_000) // a whole minute

    /// A ride as an Edge stores it: a FIT activity starting at `start`, `minutes` long.
    static func ride(_ start: Date, minutes: Int = 30) -> Data {
        let samples = (0...minutes).map {
            FitWorkout.Sample(time: start.addingTimeInterval(Double($0 * 60)), heartRate: 130, power: 180, cadence: 85)
        }
        return FitEncoder.encode(
            FitWorkout(
                activity: .indoorCycling, start: start, end: start.addingTimeInterval(Double(minutes * 60)),
                samples: samples
            ),
            timeZone: .gmt
        )
    }

    /// A FIT file that is not an activity (a monitoring file, FIT file type 32).
    static var monitoringFile: Data {
        var body = GarminWriter()
        body.u8(0x40); body.u8(0); body.u8(0); body.u16(0); body.u8(1) // definition: file_id, 1 field
        body.u8(0); body.u8(1); body.u8(0) // field 0, 1 byte, enum
        body.u8(0x00); body.u8(32) // record: type 32
        var file = GarminWriter()
        file.u8(14); file.u8(0x20); file.u16(2_132); file.u32(UInt32(body.data.count))
        file.bytes(Data(".FIT".utf8))
        file.u16(GarminCRC.checksum(file.data))
        file.bytes(body.data)
        file.u16(GarminCRC.checksum(file.data))
        return file.data
    }

    static func known(_ start: Date, minutes: Int) -> KnownActivity {
        KnownActivity(start: start, durationSeconds: Double(minutes * 60), sport: .ride)
    }

    static func session(_ edge: FakeGarminEdge) -> GarminEdgeSession {
        GarminEdgeSession(link: edge, timeout: .seconds(3))
    }

    static func importer(highest: UInt16 = 12) -> GarminEdgeImporter {
        GarminEdgeImporter(minimumSlots: highest, margin: 0)
    }

    // MARK: SR-f4dbfb Speak Garmin's file protocol

    @Test("A message is framed with length, type and CRC, COBS-encoded and split; frames are rebuilt once")
    func sr_f4dbfb_ak_j5cc_framing() throws {
        // An acknowledgement an Edge 840 accepted, byte for byte.
        var payload = GarminWriter()
        payload.u16(GFDIMessageType.fileTransferData); payload.u8(0); payload.u8(0); payload.u32(32)
        let message = GFDIMessage(type: GFDIMessageType.response, payload: payload.data)
        let accepted = Data([
            0x67, 0x00, 0x02, 0x0E, 0x05, 0x88, 0x13, 0x8C, 0x13, 0x01, 0x02, 0x20, 0x01, 0x01, 0x03, 0x97, 0xD1, 0x00
        ])
        #expect(message.writes(handle: 0x67, maximumWrite: 200) == [accepted])

        let writes = message.writes(handle: 0x67, maximumWrite: 5)
        #expect(writes.count > 1)
        #expect(writes.allSatisfy { $0.count <= 5 && $0.first == 0x67 })

        // Split across notifications, or two frames in one: each message comes out once.
        var assembler = GFDIFrameAssembler()
        let second = GFDIMessage(type: GFDIMessageType.systemEvent, payload: Data([8, 0]))
        var received: [GFDIMessage] = []
        for write in writes { received += assembler.feed(write.dropFirst()) }
        let joined = GarminCOBS.encode(message.encoded) + GarminCOBS.encode(second.encoded)
        received += assembler.feed(joined)
        #expect(received == [message, message, second])
        // A frame with a wrong CRC is dropped.
        var broken = message.encoded
        broken[broken.index(before: broken.endIndex)] ^= 0xFF
        #expect(assembler.feed(GarminCOBS.encode(broken)).isEmpty)
    }

    @Test("The Edge's device information, configuration, time request and other requests are answered")
    func sr_f4dbfb_ak_p173_answers() async throws {
        let edge = FakeGarminEdge()
        var time = GarminWriter()
        time.u32(7)
        edge.extraRequests = [
            GFDIMessage(type: GFDIMessageType.currentTimeRequest, payload: time.data),
            GFDIMessage(type: 5043, payload: Data([1, 2, 3]))
        ]
        let session = Self.session(edge)
        let before = GarminTime.seconds(.now)
        try await session.open()
        try await Task.sleep(for: .milliseconds(50))
        let after = GarminTime.seconds(.now)

        let responses = edge.sentMessages.filter { $0.type == GFDIMessageType.response }.map { message in
            var reader = GarminReader(message.payload)
            return (request: reader.u16(), status: reader.u8(), rest: reader.rest())
        }
        let info = try #require(responses.first { $0.request == GFDIMessageType.deviceInformation })
        #expect(info.status == 0)
        #expect(info.rest == GarminEdgeSession.ownDeviceInformation)
        #expect(responses.contains { $0.request == GFDIMessageType.configuration && $0.status == 0 })
        let configuration = try #require(edge.sentMessages.first { $0.type == GFDIMessageType.configuration })
        #expect(configuration.payload == Data([2, 0xF9, 0xBE]))
        let answer = try #require(responses.first { $0.request == GFDIMessageType.currentTimeRequest })
        var reader = GarminReader(answer.rest)
        #expect(reader.u32() == 7)
        #expect((before...after).contains(reader.u32()))
        #expect(Int32(bitPattern: reader.u32()) == Int32(TimeZone.current.secondsFromGMT()))
        #expect(responses.contains { $0.request == 5043 && $0.status == 0 })
    }

    @Test("Each transfer part is acknowledged with the next offset; a repeated part is appended once")
    func sr_f4dbfb_ak_pkww_parts() async throws {
        let edge = FakeGarminEdge()
        let file = Self.ride(Self.base)
        edge.files = [3: file]
        edge.repeatsParts = true
        let session = Self.session(edge)
        try await session.open()
        let loaded = try #require(try await session.read(slot: 3, limit: nil))
        #expect(loaded.data == file)
        let offsets = edge.sentMessages.compactMap { message -> UInt32? in
            var reader = GarminReader(message.payload)
            guard message.type == GFDIMessageType.response, reader.u16() == GFDIMessageType.fileTransferData else {
                return nil
            }
            guard message.payload.count == 8 else { return nil }
            _ = reader.u8(); _ = reader.u8()
            return reader.u32()
        }
        // Every part, also the repeated one, gets the offset after the data received so far.
        let boundaries = stride(from: edge.partSize, to: file.count, by: edge.partSize).map(UInt32.init) + [UInt32(file.count)]
        #expect(Array(Set(offsets)).sorted() == boundaries)
        #expect(offsets == offsets.sorted())
        #expect(offsets.count >= boundaries.count * 2 - 1)
    }

    @Test("A frame without end is dropped past 64 KB, and a late part at the last offset wraps its acknowledgement")
    func sr_f4dbfb_ak_x3k4_boundedInput() async throws {
        // A stream that never ends its frame is dropped; the next real frame still comes through.
        var assembler = GFDIFrameAssembler()
        let message = GFDIMessage(type: GFDIMessageType.systemEvent, payload: Data([8, 0]))
        let endless = Data(repeating: 0x01, count: GFDIFrameAssembler.maxFrameBytes + 5_000)
        #expect(assembler.feed(Data([0]) + endless).isEmpty)
        #expect(assembler.feed(GarminCOBS.encode(message.encoded)) == [message])

        // A part after the transfer ended, claiming the very last offset: acknowledged, wrapped.
        let edge = FakeGarminEdge()
        let file = Self.ride(Self.base)
        edge.files = [3: file]
        let session = Self.session(edge)
        try await session.open()
        let loaded = try #require(try await session.read(slot: 3, limit: nil))
        #expect(loaded.data == file)
        var late = GarminWriter()
        late.u8(0); late.u16(0); late.u32(UInt32.max - 9)
        late.bytes(Data(repeating: 7, count: 20))
        edge.send(GFDIMessage(type: GFDIMessageType.fileTransferData, payload: late.data))
        try await Task.sleep(for: .milliseconds(50))
        let last = try #require(edge.sentMessages.last { $0.type == GFDIMessageType.response })
        var reader = GarminReader(last.payload)
        #expect(reader.u16() == GFDIMessageType.fileTransferData)
        _ = reader.u8(); _ = reader.u8()
        #expect(reader.u32() == 10)
    }

    // MARK: SR-9c80d6 Take the Edge's file channel over from Garmin Connect

    @Test("With the file channel free, the app opens its own channel on the connection")
    func sr_9c80d6_ak_pv1n_freeChannel() async throws {
        let edge = FakeGarminEdge()
        try await Self.session(edge).open()
        #expect(edge.sentControl == [.register(client: GarminEdgeSession.clientID, service: 1)])
    }

    @Test("A channel held by another app is closed and taken over; a lasting refusal is named")
    func sr_9c80d6_ak_yqw5_takeOver() async throws {
        let edge = FakeGarminEdge()
        edge.channelHolder = 1
        edge.files = [3: Self.ride(Self.base)]
        let session = Self.session(edge)
        try await session.open()
        #expect(edge.sentControl.contains(.closeAll(client: 1)))
        #expect(!edge.sentControl.contains(.closeAll(client: GarminEdgeSession.clientID)))
        #expect(try await session.read(slot: 3, limit: nil) != nil)

        let stubborn = FakeGarminEdge()
        stubborn.channelHolder = 4_242 // an id the app doesn't close
        await #expect(throws: GarminEdgeError.channelRefused) { try await Self.session(stubborn).open() }
    }

    // MARK: SR-903dc7 Leave the files on the Edge unchanged

    @Test("An import only asks for the list and contents and answers; nothing changes a file")
    func sr_903dc7_ak_nphs_readOnly() async throws {
        let edge = FakeGarminEdge()
        edge.files = [2: Self.ride(Self.base), 5: Self.ride(Self.base.addingTimeInterval(86_400))]
        edge.listed = [5]
        edge.extraRequests = [GFDIMessage(type: GFDIMessageType.currentTimeRequest, payload: Data(count: 4))]
        _ = try await Self.importer().run(Self.session(edge), known: [], memory: .init()) { _ in }
        let types = Set(edge.sentMessages.map(\.type))
        #expect(types.isSubset(of: GarminEdgeSession.sentMessageTypes))
        for forbidden in [GFDIMessageType.uploadRequest, GFDIMessageType.createFile, GFDIMessageType.setFileFlags] {
            #expect(!GarminEdgeSession.sentMessageTypes.contains(forbidden))
        }
        #expect(edge.files.count == 2)
    }

    // MARK: SR-a0349d Find every activity on the Edge

    @Test("Listed and already collected activities are found with slot, size and start; other files are not")
    func sr_a0349d_ak_fkn7_findsEveryActivity() async throws {
        let edge = FakeGarminEdge()
        let collected = Self.ride(Self.base)
        let listed = Self.ride(Self.base.addingTimeInterval(3_600))
        let later = Self.ride(Self.base.addingTimeInterval(7_200))
        edge.files = [3: collected, 4: Self.monitoringFile, 5: listed, 7: Data("settings".utf8), 9: later]
        edge.listed = [4, 5]
        let outcome = try await Self.importer().run(Self.session(edge), known: [], memory: .init()) { _ in }
        #expect(outcome.found.sorted { $0.slot < $1.slot } == [
            GarminEdgeFile(slot: 3, size: UInt32(collected.count), start: Self.base),
            GarminEdgeFile(slot: 5, size: UInt32(listed.count), start: Self.base.addingTimeInterval(3_600)),
            GarminEdgeFile(slot: 9, size: UInt32(later.count), start: Self.base.addingTimeInterval(7_200))
        ])
    }

    @Test("The search reads the listed files first, then the slots empty last time, then the rest")
    func sr_a0349d_ak_wxpz_order() async throws {
        #expect(GarminEdgeSearchOrder.slots(listed: [9, 4], emptyLastTime: [6, 2, 9], highest: 10)
            == [9, 4, 2, 6, 1, 3, 5, 7, 8, 10])
        let edge = FakeGarminEdge()
        edge.files = [4: Self.ride(Self.base), 8: Self.ride(Self.base.addingTimeInterval(3_600))]
        edge.listed = [8]
        _ = try await Self.importer(highest: 8).run(
            Self.session(edge), known: [Self.known(Self.base, minutes: 30), Self.known(Self.base.addingTimeInterval(3_600), minutes: 30)],
            memory: GarminEdgeSearchMemory(emptySlots: [6, 2])
        ) { _ in }
        let heads = edge.downloads.filter { $0.length == FitFileHead.readLength }.map(\.slot)
        #expect(heads == [8, 2, 6, 1, 3, 4, 5, 7])
    }

    @Test("A slot that is empty, missing, refused or silent is skipped and remembered as empty")
    func sr_a0349d_ak_zmb7_skipsBadSlots() async throws {
        let edge = FakeGarminEdge()
        edge.files = [
            2: Self.ride(Self.base), 3: Self.ride(Self.base.addingTimeInterval(3_600)), 6: Data(),
            7: Self.ride(Self.base.addingTimeInterval(7_200))
        ]
        edge.refusing = [3]
        edge.ignoring = [5]
        let session = GarminEdgeSession(link: edge, timeout: .milliseconds(300))
        let outcome = try await Self.importer(highest: 7).run(session, known: [], memory: .init()) { _ in }
        #expect(outcome.found.map(\.slot) == [2, 7])
        #expect(outcome.memory.emptySlots == [1, 3, 4, 5, 6])
        #expect(outcome.memory.highestUsedSlot == 7)
    }

    @Test("The search reads at least to the minimum and a margin beyond the highest slot ever in use")
    func sr_a0349d_ak_cjz7_growsWithTheEdge() async throws {
        let edge = FakeGarminEdge()
        edge.files = [9: Self.ride(Self.base), 14: Self.ride(Self.base.addingTimeInterval(3_600))]
        let importer = GarminEdgeImporter(minimumSlots: 10, margin: 5)
        // A file in slot 9 moves the end to 14, where the next file moves it to 19.
        let first = try await importer.run(Self.session(edge), known: [], memory: .init()) { _ in }
        #expect(first.found.map(\.slot) == [9, 14])
        #expect(edge.downloads.filter { $0.length == FitFileHead.readLength }.map(\.slot).max() == 19)
        #expect(first.memory.highestUsedSlot == 14)
        // Remembered: the next search starts out reading to 19, even with the files gone.
        edge.files = [:]
        let before = edge.downloads.count
        let second = try await importer.run(Self.session(edge), known: [], memory: first.memory) { _ in }
        #expect(edge.downloads.dropFirst(before).filter { $0.length == FitFileHead.readLength }.map(\.slot).max() == 19)
        #expect(second.memory.highestUsedSlot == 14)
        // In the app: 100 beyond the highest slot in use, and never below slot 400.
        #expect(GarminEdgeSearchOrder.minimumSlots == 400)
        #expect(GarminEdgeSearchOrder.margin == 100)
    }

    // MARK: SR-d6a856 Load only activities the app does not have yet

    @Test("Strava copies, a copy 2 min 18 s later and a stage's part are skipped; a new ride is loaded")
    func sr_d6a856_ak_c6cj_window() {
        let tour = Self.base // a known stage of 5 hours
        let strava = Self.base.addingTimeInterval(86_400) // a known ride of 1 hour
        let known = [Self.known(tour, minutes: 300), Self.known(strava, minutes: 60)]
        let files = [
            GarminEdgeFile(slot: 1, size: 1, start: strava), // the Strava copy
            GarminEdgeFile(slot: 2, size: 1, start: strava.addingTimeInterval(138)), // 2 min 18 s later
            GarminEdgeFile(slot: 3, size: 1, start: tour.addingTimeInterval(9_600)), // a part of the stage
            GarminEdgeFile(slot: 4, size: 1, start: strava.addingTimeInterval(-100)), // 1 min 40 s before
            GarminEdgeFile(slot: 5, size: 1, start: strava.addingTimeInterval(-180)), // a ride of its own
            GarminEdgeFile(slot: 6, size: 1, start: strava.addingTimeInterval(4_200)) // after the known ride
        ]
        #expect(GarminEdgeSelection.filesToLoad(files, known: known).map(\.slot) == [5, 6])
    }

    @Test("After an import brought a new ride, the next search loads nothing")
    func sr_d6a856_ak_mdwm_nothingTwice() async throws {
        let edge = FakeGarminEdge()
        edge.files = [2: Self.ride(Self.base), 3: Self.ride(Self.base.addingTimeInterval(86_400))]
        var known = [Self.known(Self.base, minutes: 30)]
        let first = try await Self.importer().run(Self.session(edge), known: known, memory: .init()) { _ in }
        #expect(first.parsed.count == 1)
        known += ActivityImport.preview(first.parsed, known: known).toImport.map {
            KnownActivity(start: $0.start, durationSeconds: $0.elapsedSeconds, sport: $0.sport)
        }
        let loadsBefore = edge.downloads.count { $0.length == 0 && $0.slot != 0 }
        let second = try await Self.importer().run(Self.session(edge), known: known, memory: first.memory) { _ in }
        #expect(second.parsed.isEmpty)
        #expect(edge.downloads.count { $0.length == 0 && $0.slot != 0 } == loadsBefore)
    }

    @Test("Issue #1116: a file found in the app already, or an import deleted in the app, isn't loaded again")
    func sr_d6a856_ak_ps76_settledFilesStayOnTheEdge() async throws {
        let edge = FakeGarminEdge()
        // An indoor ride recorded in Capybara, the Edge started 3 min before it, and a commute.
        let parallel = Self.base.addingTimeInterval(-180)
        let commute = Self.base.addingTimeInterval(86_400)
        edge.files = [2: Self.ride(parallel, minutes: 60), 3: Self.ride(commute, minutes: 20)]
        let known = [KnownActivity(start: Self.base, durationSeconds: 3_400, sport: .indoorRide)]
        let first = try await Self.importer().run(Self.session(edge), known: known, memory: .init()) { _ in }
        #expect(first.loaded.map(\.slot) == [2, 3])
        let preview = ActivityImport.preview(first.parsed, known: known)
        #expect(preview.toImport.map(\.sourceFileName) == ["Garmin Edge #3.fit"])
        // The ride recorded side by side is remembered once the preview found it in the app.
        var memory = first.memory
        memory.settle(GarminEdgeSelection.settledFiles(
            first.loaded, parsedNames: Set(first.parsed.map(\.sourceFileName)),
            imported: Set(preview.toImport.map(\.sourceFileName))
        ).map(\.start))
        // The commute was imported, then deleted in the app: remembered too.
        memory.settle([commute])

        let loadsBefore = edge.downloads.count { $0.length == 0 && $0.slot != 0 }
        let second = try await Self.importer().run(Self.session(edge), known: known, memory: memory) { _ in }
        #expect(second.parsed.isEmpty)
        #expect(second.knownCount == 2)
        #expect(edge.downloads.count { $0.length == 0 && $0.slot != 0 } == loadsBefore)
        #expect(second.memory.settledStarts == memory.settledStarts)
        // A memory stored before reads with nothing settled.
        let old = try JSONDecoder().decode(GarminEdgeSearchMemory.self, from: Data(#"{"emptySlots":[3]}"#.utf8))
        #expect(old.settledStarts.isEmpty)
        #expect(old.emptySlots == [3])
    }

    @Test("Issue #1116: a strength session left open all day and a ride logged by hand hide no Edge file")
    func sr_d6a856_ak_hs1t_strengthAndLogsCoverNothing() {
        let strength = KnownActivity(start: Self.base, durationSeconds: 12 * 3_600, sport: .strength)
        let logged = KnownActivity(
            start: Self.base.addingTimeInterval(5 * 3_600), durationSeconds: 7_200, sport: .indoorRide,
            isHandLoggedRide: true
        )
        let file = GarminEdgeFile(slot: 1, size: 1, start: Self.base.addingTimeInterval(5 * 3_600))
        #expect(GarminEdgeSelection.filesToLoad([file], known: [strength, logged]) == [file])
    }

    @Test("Issue #1116: a slot the Edge lists is read beyond the search's range")
    func sr_a0349d_ak_rw31_listedBeyondTheRange() async throws {
        #expect(GarminEdgeSearchOrder.slots(listed: [20], emptyLastTime: [], highest: 3) == [20, 1, 2, 3])
        let edge = FakeGarminEdge()
        edge.files = [20: Self.ride(Self.base)]
        edge.listed = [20]
        let outcome = try await Self.importer(highest: 3).run(Self.session(edge), known: [], memory: .init()) { _ in }
        #expect(outcome.found.map(\.slot) == [20])
        #expect(outcome.parsed.count == 1)
    }

    @Test("Issue #1116: a listed ride the Edge doesn't hand over is named, not taken for an empty slot")
    func sr_a0349d_ak_dk7q_listedButUnread() async throws {
        let edge = FakeGarminEdge()
        edge.files = [2: Self.ride(Self.base), 4: Self.ride(Self.base.addingTimeInterval(3_600))]
        edge.listed = [2, 4]
        edge.refusing = [2]
        let outcome = try await Self.importer(highest: 5).run(Self.session(edge), known: [], memory: .init()) { _ in }
        #expect(outcome.found.map(\.slot) == [4])
        #expect(outcome.failures.map(\.fileName) == ["Garmin Edge #2.fit"])
        #expect(!outcome.memory.emptySlots.contains(2))
        #expect(outcome.stopped == nil)
    }

    @Test("Issue #1116: an Edge that goes silent mid-search stops the import after three slots")
    func sr_6d78e9_ak_rr0n_silentEdgeStops() async throws {
        let edge = FakeGarminEdge()
        edge.files = [9: Self.ride(Self.base)]
        edge.listed = [9]
        edge.goesQuietAt = 4
        let session = GarminEdgeSession(link: edge, timeout: .milliseconds(200))
        await #expect(throws: GarminEdgeError.interrupted) {
            _ = try await Self.importer(highest: 60).run(session, known: [], memory: .init()) { _ in }
        }
        // Slots 4, 5 and 6 and the list: nothing beyond.
        let heads = edge.downloads.filter { $0.length == FitFileHead.readLength }.map(\.slot)
        #expect(heads.last == 6)
        #expect(edge.downloads.last?.slot == 0)
    }

    // MARK: SR-647bed Import nothing from an interrupted transfer

    @Test("A broken-off or corrupted file is not offered, earlier files are, and the next import loads it")
    func sr_647bed_ak_q3qv_interrupted() async throws {
        let edge = FakeGarminEdge()
        edge.files = [
            2: Self.ride(Self.base), 3: Self.ride(Self.base.addingTimeInterval(3_600)),
            4: Self.ride(Self.base.addingTimeInterval(7_200))
        ]
        edge.corrupted = [2]
        edge.breaking = [4]
        let first = try await Self.importer().run(Self.session(edge), known: [], memory: .init()) { _ in }
        #expect(first.parsed.map(\.start) == [Self.base.addingTimeInterval(3_600)])
        #expect(first.failures.map(\.fileName) == ["Garmin Edge #2.fit"])
        #expect(first.stopped == .interrupted)

        edge.reconnect()
        edge.corrupted = []
        let known = first.parsed.map { KnownActivity(start: $0.start, durationSeconds: $0.elapsedSeconds, sport: $0.sport) }
        let second = try await Self.importer().run(Self.session(edge), known: known, memory: first.memory) { _ in }
        #expect(second.parsed.map(\.start) == [Self.base, Self.base.addingTimeInterval(7_200)])
        #expect(second.stopped == nil)
    }

    @Test("While an import runs, asking again starts no second one")
    func sr_647bed_ak_yxt2_noSecondImport() async throws {
        let edge = FakeGarminEdge()
        edge.files = [2: Self.ride(Self.base)]
        let importer = Self.importer()
        let running = Task { try await importer.run(Self.session(edge), known: [], memory: .init()) { _ in } }
        await Task.yield()
        #expect(importer.isRunning)
        await #expect(throws: GarminEdgeError.importRunning) {
            try await importer.run(Self.session(FakeGarminEdge()), known: [], memory: .init()) { _ in }
        }
        let outcome = try await running.value
        #expect(outcome.parsed.count == 1)
        #expect(!importer.isRunning)
    }

    // MARK: SR-6d78e9 Show the Edge import's progress and result

    @Test("Progress runs from connecting through the search with slots read to each file's share")
    func sr_6d78e9_ak_rdsr_progress() async throws {
        let edge = FakeGarminEdge()
        edge.files = [2: Self.ride(Self.base), 5: Self.ride(Self.base.addingTimeInterval(3_600))]
        var steps: [GarminEdgeImporter.Progress] = []
        _ = try await Self.importer(highest: 6).run(Self.session(edge), known: [], memory: .init()) { steps.append($0) }
        #expect(steps.first == .connecting)
        let searching = steps.compactMap { step -> Int? in
            if case let .searching(read, total) = step, total == 6 { return read }
            return nil
        }
        #expect(searching == [0, 1, 2, 3, 4, 5, 6])
        let loading = steps.compactMap { step -> (Int, Int, Double)? in
            if case let .loading(file, total, share) = step { return (file, total, share) }
            return nil
        }
        #expect(loading.first.map { $0.0 == 1 && $0.1 == 2 && $0.2 == 0 } == true)
        #expect(loading.contains { $0.0 == 1 && $0.2 == 1 })
        #expect(loading.last.map { $0.0 == 2 && $0.2 == 1 } == true)
        let shares = loading.filter { $0.0 == 1 }.map(\.2)
        #expect(shares == shares.sorted())
    }

    @Test("Each way an import stops is named with what to do; a strange answer names a firmware update")
    func sr_6d78e9_ak_fvnz_messages() async throws {
        let all: [GarminEdgeError] = [
            .notPaired, .bluetoothOff, .bluetoothNotAllowed, .notReachable, .channelRefused,
            .unexpectedAnswer, .interrupted, .importRunning
        ]
        let texts = all.map { $0.errorDescription ?? "" }
        #expect(Set(texts).count == all.count)
        #expect(texts.allSatisfy { !$0.isEmpty })
        #expect(GarminEdgeError.unexpectedAnswer.errorDescription?.contains("firmware") == true)
        #expect(GarminEdgeError.notReachable.errorDescription?.contains("try again") == true)
        #expect(GarminEdgeError.bluetoothOff.errorDescription?.contains("Control Center") == true)

        // An Edge that never answers the registration is a strange answer, not a hang.
        let silentSession = GarminEdgeSession(link: SilentLink(), timeout: .milliseconds(200))
        await #expect(throws: GarminEdgeError.unexpectedAnswer) { try await silentSession.open() }
    }

    // MARK: SR-dbb0ce Keep the Bluetooth connection to the Edge in the background

    @Test("The app's Info.plist declares Bluetooth central as a background mode")
    func sr_dbb0ce_ak_tskh_backgroundMode() throws {
        // Tests/CapybaraTrainingTests → the repository root → CapybaraIOS-Support/Info.plist.
        let plist = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "CapybaraIOS-Support/Info.plist")
        let info = try #require(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        )
        let modes = try #require(info["UIBackgroundModes"] as? [String])
        #expect(modes.contains("bluetooth-central"))
    }

    // MARK: SR-d75f4c Pair a Garmin Edge as the bike computer

    @Test("An Edge is recognised by Garmin's service, Garmin's company id or another app's connection")
    func sr_d75f4c_ak_p913_recognition() {
        #expect(GarminEdgeRecognition.isEdge(manufacturerData: nil, advertisedServices: ["FE1F"], connectedWithMultiLink: false))
        #expect(GarminEdgeRecognition.isEdge(
            manufacturerData: Data([0x87, 0x00, 0x0F, 0xDE]), advertisedServices: [], connectedWithMultiLink: false
        ))
        #expect(GarminEdgeRecognition.isEdge(manufacturerData: nil, advertisedServices: [], connectedWithMultiLink: true))
        // A heart-rate strap of another maker is not an Edge.
        #expect(!GarminEdgeRecognition.isEdge(
            manufacturerData: Data([0x6B, 0x00]), advertisedServices: ["180D"], connectedWithMultiLink: false
        ))
        // An Edge advertises none of the sensor services, so it is never offered for a sensor role.
        let sensorServices = PairedSensors.Role.allCases.map(\.serviceUUID)
        #expect(!sensorServices.contains(GarminBLE.advertisedService))
        #expect(!sensorServices.contains(GarminBLE.multiLinkService))
    }

    @Test("The bike computer's pairing round-trips beside the sensors; forgetting it removes only it")
    func sr_d75f4c_ak_kr0f_pairing() {
        let edge = PairedBikeComputer(id: UUID(), name: "Edge 840")
        #expect(PairedBikeComputer.decode(edge.json) == edge)
        #expect(PairedBikeComputer.decode("") == nil)
        #expect(PairedBikeComputer.storageKey != PairedSensors.storageKey)
        var sensors = PairedSensors()
        sensors[.heartRate] = PairedSensors.Device(id: UUID(), name: "Strap")
        let stored = (bikeComputer: edge.json, sensors: sensors)
        // Forgetting the bike computer clears its own key; the sensors stay as they were.
        let forgotten = (bikeComputer: "", sensors: stored.sensors)
        #expect(PairedBikeComputer.decode(forgotten.bikeComputer) == nil)
        #expect(forgotten.sensors == sensors)
    }

    @Test("A FIT activity's head gives its type and start; other bytes give none")
    func sr_a0349d_ak_fkn7_fitHead() {
        let head = FitFileHead.parse(Self.ride(Self.base).prefix(Int(FitFileHead.readLength)))
        #expect(head == FitFileHead(fileType: 4, created: Self.base))
        #expect(FitFileHead.parse(Self.monitoringFile)?.isActivity == false)
        #expect(FitFileHead.parse(Data("not a fit file".utf8)) == nil)
    }
}

/// A connection on which the Edge never answers.
@MainActor private final class SilentLink: GarminEdgeLink {
    var maximumWriteLength = 20
    var onReceive: ((Data) -> Void)?
    var onDisconnect: (() -> Void)?
    func write(_ data: Data) {}
}
