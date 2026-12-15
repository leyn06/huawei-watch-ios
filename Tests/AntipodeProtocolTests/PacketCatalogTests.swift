// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class HuaweiPacketCatalogTests: XCTestCase {
    func testKnownServiceAndCommandGivesDottedName() {
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x01),
            "deviceConfig.linkParams"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0F, commandId: 0x05),
            "weather.weatherUnitRequest"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x18, commandId: 0x07),
            "gpsAndTime.currentGpsRequest"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x17, commandId: 0x08),
            "workout.workoutTotals"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x17, commandId: 0x0A),
            "workout.workoutData"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x17, commandId: 0x17),
            "workout.notifyHeartRate"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0B, commandId: 0x02),
            "disconnectNotificationOrFindPhone.findPhoneStop"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0B, commandId: 0x03),
            "disconnectNotificationOrFindPhone.disconnectNotificationSetting"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0C, commandId: 0x01),
            "localeConfig.setLanguageSetting"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0C, commandId: 0x05),
            "localeConfig.setTemperatureUnitSetting"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x26, commandId: 0x02),
            "workMode.switchStatus"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x32, commandId: 0x02),
            "menstrual.modifyTime"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x32, commandId: 0x05),
            "menstrual.capability"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x19, commandId: 0x01),
            "hrRriTest.openOrClose"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x19, commandId: 0x05),
            "hrRriTest.rriData"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x20, commandId: 0x09),
            "stress.automaticStress"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x23, commandId: 0x10),
            "ecg.setECGOpen"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x2D, commandId: 0x01),
            "breath.sleepBreath"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1C, commandId: 0x01),
            "ephemerisFileUpload.fileList"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1C, commandId: 0x02),
            "ephemerisFileUpload.fileConsult"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1C, commandId: 0x03),
            "ephemerisFileUpload.querySingleFileInfo"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1C, commandId: 0x04),
            "ephemerisFileUpload.dataRequest"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1C, commandId: 0x05),
            "ephemerisFileUpload.uploadData"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1C, commandId: 0x06),
            "ephemerisFileUpload.uploadDone"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x07, commandId: 0x03),
            "fitnessData.fitnessTotals"
        )
        // 0x1F (Ephemeris) and 0x2C (FileDownload2C) -- resolved
        // 2026-12-04 (RESEARCH.md); previously unidentified services,
        // see testUnknownServiceGivesNil's note on why the nil case now
        // uses a different, still-genuinely-unknown service id.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1F, commandId: 0x01),
            "ephemeris.operatorData"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1F, commandId: 0x03),
            "ephemeris.fileStatus"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x2C, commandId: 0x05),
            "fileDownload2C.blockResponse"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x2C, commandId: 0x01),
            "fileDownload2C.fileDownloadInit"
        )
        // 0x01/0x12 (ActivityType) and 0x01/0x38 (PermissionCheck) --
        // resolved 2026-12-04 from a real live capture session; see
        // testKnownServiceWithUncatalogedCommandGivesServiceSlashHex's
        // note on why the uncatalogued-command case below now uses a
        // different command id.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x12),
            "deviceConfig.activityType"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x38),
            "deviceConfig.permissionCheck"
        )
        // 0x01/0x31 (SettingRelated) and 0x0A (FileDownload0A) -- ported
        // 2026-12-05 alongside FileDownload0APackets.swift.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x31),
            "deviceConfig.settingRelated"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0A, commandId: 0x05),
            "fileDownload0A.blockResponse"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0A, commandId: 0x01),
            "fileDownload0A.fileDownloadInit"
        )
        // Alarms (0x08) -- AlarmsCommand previously only listed
        // eventAlarmsRequest; corrected 2026-12-08 alongside
        // AlarmsPackets.swift, see that enum's doc comment.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x08, commandId: 0x02),
            "alarms.smartAlarmRequest"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x08, commandId: 0x04),
            "alarms.smartAlarmListRequest"
        )
        // AccountRelated (0x1A) and App (0x2A) -- wired into this
        // catalog's switch 2026-12-09 alongside AppPackets.swift; both
        // services already had a Commands.swift enum (AccountRelated's
        // since 2026-12-08) but were still falling through to the
        // "no per-command enum yet" case here, a gap fixed in passing.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1A, commandId: 0x0A),
            "accountRelated.sendCountryCodeToDevice"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x2A, commandId: 0x03),
            "app.appNames"
        )
        // Watchface (0x27), wired in alongside WatchfacePackets.swift.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x27, commandId: 0x06),
            "watchface.watchfaceNameInfo"
        )
        // Notifications (0x02) -- already wired before NotificationsPackets.swift;
        // confirms the newly-added notificationRemoveAction case resolves.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x02, commandId: 0x06),
            "notifications.notificationRemoveAction"
        )
        // Calls (0x04), wired in alongside CallsPackets.swift (already
        // correctly wired beforehand, per that commit's own doc comment).
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x04, commandId: 0x01),
            "calls.answerCallResponse"
        )
        // FitnessData (0x07) -- confirms the three enum cases added
        // alongside FitnessDataExtrasPackets.swift resolve too.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x07, commandId: 0x1C),
            "fitnessData.enableRealtimeHeartRate"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x07, commandId: 0x25),
            "fitnessData.lowSpoAlert"
        )
        // Ephemeris (0x1F), wired in alongside EphemerisPackets.swift
        // (already correctly wired beforehand, per that commit's own
        // doc comment).
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x1F, commandId: 0x02),
            "ephemeris.parameterConsult"
        )
        // DataSync (0x37) -- a brand new HuaweiService case, wired in
        // alongside DataSyncPackets.swift (unlike the services above,
        // this one had no catalog entry at all beforehand).
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x37, commandId: 0x02),
            "dataSync.eventCommand"
        )
        // FileUpload (0x28) -- previously in the catch-all
        // no-per-command-enum-yet list; now wired in alongside
        // FileUploadPackets.swift.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x28, commandId: 0x04),
            "fileUpload.fileUploadConsultAck"
        )
        // Earphones (0x2B) -- previously in the catch-all
        // no-per-command-enum-yet list; now wired in alongside
        // EarphonesPackets.swift.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x2B, commandId: 0x03),
            "earphones.inEarState"
        )
        // OTA (0x09) -- a brand new HuaweiService case with no prior
        // catalog entry at all, wired in alongside OTAPackets.swift.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x09, commandId: 0x01),
            "ota.startQuery"
        )
        // MusicControl (0x25) -- service id and a 9-case command enum
        // were already scaffolded from an earlier session; command
        // 0x09 (uploadMusicFileInfo) was the one missing case, added
        // alongside MusicControlPackets.swift.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x25, commandId: 0x09),
            "musicControl.uploadMusicFileInfo"
        )
        // DeviceConfig (0x01) completeness audit, 2026-12-15 -- every
        // case below already had a `DeviceConfigCommand` entry (or, for
        // 0x12/ActivityType, already had a doc comment confirming it
        // live) but no Swift request/response type until
        // DeviceConfigGapPackets.swift. `supportedCommands` (0x03) and
        // HiChain's own commands are deliberately excluded from this
        // list -- see Commands.swift's doc comments on why.
        for (commandId, name) in [
            (UInt8(0x02), "supportedServices"),
            (UInt8(0x04), "dateFormat"),
            (UInt8(0x05), "timeRequest"),
            (UInt8(0x07), "productInfo"),
            (UInt8(0x08), "batteryLevel"),
            (UInt8(0x09), "activateOnLift"),
            (UInt8(0x0B), "dndDelete"),
            (UInt8(0x0C), "dndAdd"),
            (UInt8(0x0D), "factoryReset"),
            (UInt8(0x10), "phoneInfo"),
            (UInt8(0x1D), "dndLiftWristType"),
            (UInt8(0x21), "getDefaultSwitch"),
            (UInt8(0x27), "batteryLevelChanged"),
            (UInt8(0x30), "acceptAgreement"),
            (UInt8(0x32), "timeZoneId"),
            (UInt8(0x35), "connectStatus"),
            (UInt8(0x37), "expandCapability"),
            (UInt8(0x3D), "wearStatus"),
            (UInt8(0x3E), "setUpDeviceStatus"),
            (UInt8(0x3F), "reverseCapabilities"),
        ] {
            XCTAssertEqual(
                HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: commandId),
                "deviceConfig.\(name)"
            )
        }
    }

    func testKnownServiceWithUncatalogedCommandGivesServiceSlashHex() {
        // 0x01/0x38 was seen repeatedly live (RESEARCH.md) and used
        // here as the uncatalogued-command example when this test was
        // first written, but it's since been identified as
        // PermissionCheck (see testKnownServiceAndCommandGivesDottedName
        // above) -- 0x01/0x14 is used instead below: adjacent to the
        // known 0x13 (Auth), never claimed as any DeviceConfigCommand
        // case.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x14),
            "deviceConfig/0x14"
        )
        // 0x02/0x0C -- seen live on Notifications but not catalogued.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x02, commandId: 0x0C),
            "notifications/0x0C"
        )
    }

    func testServiceWithNoPerCommandEnumGivesServiceSlashHexNotNil() {
        // p2p (0x34) is catalogued by name but has no per-command enum
        // yet -- describeCommand has nothing to look up for it, so this
        // falls through to the same "<service>/0xNN" shape as a known
        // service with an uncatalogued command (the service name is
        // still useful even with no command name to pair it with).
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x34, commandId: 0x01),
            "p2p/0x01"
        )
    }

    func testUnknownServiceGivesNil() {
        // 0x1F and 0x2C were observed live (RESEARCH.md) but, at the
        // time this test was first written, not yet in HuaweiService at
        // all -- the whole point of the test was that an unrecognized
        // service must never get a fabricated name. Both are now
        // resolved and catalogued (Ephemeris / FileDownload2C, see
        // above), so this test now uses 0x99 instead: a byte that is
        // not, and has never been claimed to be, a HuaweiService case.
        XCTAssertNil(HuaweiPacketCatalog.describe(serviceId: 0x99, commandId: 0x01))
    }
}
