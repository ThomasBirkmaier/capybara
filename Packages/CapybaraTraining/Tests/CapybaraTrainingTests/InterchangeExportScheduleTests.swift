import Testing
@testable import CapybaraTraining

/// Code review A10: the Claude export goes into the exchange folder by itself only once the
/// athlete picked one, and then after every change.
@Suite("InterchangeExportSchedule")
struct InterchangeExportScheduleTests {

    @Test("Without a picked folder a saved change writes nothing")
    func sr_7a04fd58f8d2_ak_s9w1_noFolderNothingWritten() {
        #expect(InterchangeExportSchedule.afterSave(folderPicked: false, sessionOpen: false) == .nothing)
        #expect(InterchangeExportSchedule.afterSave(folderPicked: false, sessionOpen: true) == .nothing)
    }

    @Test("With a picked folder a saved change is written 3 seconds after the last save")
    func sr_7a04fd58f8d2_ak_y25j_writtenAfterTheQuietTime() {
        #expect(InterchangeExportSchedule.afterSave(folderPicked: true, sessionOpen: false) == .writeAfterDebounce)
        #expect(InterchangeExportSchedule.debounce == .seconds(3))
    }

    @Test("While a session or ride is open the export waits for it to close")
    func sr_7a04fd58f8d2_ak_j6mk_waitsForTheOpenSession() {
        #expect(InterchangeExportSchedule.afterSave(folderPicked: true, sessionOpen: true) == .waitForSessionEnd)
    }
}
