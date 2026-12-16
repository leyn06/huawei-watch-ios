// Antipode — an independent iOS client for Huawei wearables
//
// This file documents the Huawei Link Protocol's service and command ID
// space as reverse-engineered and maintained by the Gadgetbridge project:
//
//     Gadgetbridge — devices/huawei/packets/*.java
//     Copyright (C) 2024 Gadgetbridge contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// Every Huawei Link Protocol packet starts with a one-byte "service ID"
// (which top-level feature the packet belongs to) followed by a one-byte
// "command ID" (which operation within that service). Both are wrapped,
// together with a TLV payload (see TLV.swift), inside the framing that
// HuaweiPacket.java implements upstream (not yet ported here — see
// RESEARCH.md open question #1: packet *framing* over BLE/RFCOMM still
// depends on the transport question that open question is tracking).
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// NOTE: this file is reference/documentation groundwork only — it defines
// the ID constants as plain Swift enums, with no packet-building or
// -parsing logic attached yet (that depends on the crypto/handshake layer
// ported separately; see Antipode request "Port Huawei Link Protocol
// crypto layer to Swift + CI"). IDs below were transcribed directly from
// the upstream source; where a nested command's numeric value could not
// be found (e.g. some Workout/MusicControl sub-packets reuse a single
// request/response pair without a distinct id field), it is left out
// rather than guessed.

import Foundation

/// Top-level Huawei Link Protocol services. Each corresponds to one
/// `packets/*.java` file upstream.
public enum HuaweiService: UInt8 {
    case deviceConfig = 0x01
    case notifications = 0x02
    case contacts = 0x03
    case calls = 0x04
    case fitnessData = 0x07
    case alarms = 0x08
    /// Firmware OTA update handshake: query/negotiate an update, upload
    /// its data in chunks, report progress, and fetch its change log.
    /// See `OTACommand`.
    case ota = 0x09
    /// DisconnectNotification and FindPhone share this same service byte
    /// (0x0B) upstream — both `DisconnectNotification.java` and
    /// `FindPhone.java` declare `id = 0x0b`. **Resolved**: having now
    /// read both files directly, they're told apart by command id, not
    /// guessed — `FindPhone` uses `0x01` (its watch -> phone `Response`)
    /// and `0x02` (`StopRequest`), `DisconnectNotification` uses `0x03`
    /// (`DisconnectNotificationSetting.Request`); no overlap between the
    /// two classes' own command ids. See
    /// `DisconnectNotificationOrFindPhoneCommand` and
    /// `FindPhonePackets.swift`.
    case disconnectNotificationOrFindPhone = 0x0B
    /// File downloading (watch -> phone): debug files, sleep, GPS, and
    /// RRI/SQI files. Upstream's own class, `FileDownloadService0A.java`,
    /// carries the identical doc comment as `FileDownloadService2C`
    /// (see `fileDownload2C` below): "for 'older' devices/
    /// implementations" — `DeviceConfig`/`SettingRelated` (`0x31`, see
    /// `DeviceCapabilityPackets.swift`) is what tells a real client
    /// which of the two a given device/data-type actually uses; this
    /// project hasn't confirmed either value live for the Watch Fit 4.
    /// See `FileDownload0ACommand`.
    case fileDownload0A = 0x0A
    case localeConfig = 0x0C
    case weather = 0x0F
    case gpsAndTime = 0x18
    case workout = 0x17
    case accountRelated = 0x1A
    case fileUpload = 0x28
    case musicControl = 0x25
    case workMode = 0x26
    case watchface = 0x27
    case app = 0x2A
    /// FreeBuds-style earphone controls (ANC, transparency, voice
    /// boost, in-ear detection, "better audio quality"). See
    /// `EarphonesCommand`.
    case earphones = 0x2B
    /// A continuous heart-rate/RRI (R-R interval) capture session used
    /// for research-grade measurements -- opening/closing the capture,
    /// and the watch pushing back batches of RRI+SQI (signal-quality
    /// index) samples. See `HrRriTestCommand` and `HrRriTestPackets
    /// .swift`.
    case hrRriTest = 0x19
    /// A single automatic stress-detection push from the watch (a
    /// status/score plus an optional 12-value feature vector). See
    /// `StressCommand` and `StressPackets.swift`.
    case stress = 0x20
    /// ECG (electrocardiogram) capture session start/stop. See
    /// `ECGCommand` and `ECGPackets.swift`.
    case ecg = 0x23
    /// See `MenstrualCommand` and `MenstrualPackets.swift`.
    case menstrual = 0x32
    /// Guided-breathing session control (a single phone -> watch
    /// request). See `BreathCommand` and `BreathPackets.swift`.
    case breath = 0x2D
    case p2p = 0x34
    /// Satellite ephemeris data for a faster GPS fix. **Resolved
    /// 2026-12-04** (was previously an unidentified service observed
    /// live as `0x1F`/commands `0x01`,`0x02` encrypted, `0x03` plaintext
    /// — a confirmed match against `Ephemeris.java`'s three commands;
    /// see `EphemerisCommand`).
    case ephemeris = 0x1F
    /// File downloading (watch -> phone), e.g. sleep/RRI/GPS/PDR data
    /// files. **Resolved 2026-12-04** (was previously an unidentified
    /// service observed live as `0x2C`/commands `0x01` and `0x05` — the
    /// very first live capture this project ever made). Named
    /// `fileDownload2C` rather than something friendlier because
    /// upstream's own class is literally called `FileDownloadService2C`
    /// — its own doc comment calls it the download path "for 'older'
    /// devices/implementations", noting "newer ones might be using
    /// service id 0x2c" too, which reads as upstream itself being
    /// unsure of the exact generational boundary; not resolved further
    /// here. See `FileDownload2CCommand`.
    case fileDownload2C = 0x2C
    /// Negotiating and carrying a GPS ephemeris/almanac file transfer
    /// to the watch, once `ephemeris` (`0x1F`) above has decided one
    /// is needed. Every class here is watch-initiated: the watch
    /// sends an "IncomingRequest", the phone answers with a
    /// "Response" — upstream's own naming, kept as-is. See
    /// `EphemerisFileUploadCommand` and `EphemerisFileUploadPackets
    /// .swift`.
    case ephemerisFileUpload = 0x1C
    /// A generic app-to-app data-sync channel between the phone and a
    /// watch-side app/service, identified by source/destination package
    /// names rather than this project's usual fixed command shapes. See
    /// `DataSyncCommand` and `DataSyncPackets.swift`.
    case dataSync = 0x37
}

/// Commands within the DeviceConfig service (0x01) — pairing, bonding,
/// time sync, battery, device/product info, security negotiation (HiChain).
/// This is the service most relevant to initial device setup/pairing.
public enum DeviceConfigCommand: UInt8 {
    case linkParams = 0x01
    /// See `SupportedServicesRequest`/`Response`/`OutgoingRequest` in
    /// `DeviceConfigGapPackets.swift`.
    case supportedServices = 0x02
    /// **Partially ported.** `SupportedCommands.java`'s static
    /// `commandsPerService` lookup table (service byte -> known
    /// command-id bytes) and its `Response.parseTlv()` (decoding a
    /// per-service bitmap back into real command-id bytes via that
    /// table) touch no connection-layer state and are ported in full —
    /// see `SupportedCommandsPackets.swift`. Its `Request`, which packs
    /// as many `(service, commands)` pairs as fit under
    /// `paramsProvider.getSliceSize()` (the watch's negotiated MTU/
    /// slice size), stays deliberately unported: this project's payload
    /// builders are stateless functions with no notion of a live
    /// connection's negotiated slice size, and introducing one here
    /// would be new architecture, not a port. Flagged here as
    /// explicitly deferred, not silently skipped — see RESEARCH.md.
    case supportedCommands = 0x03
    /// See `DateFormatRequest`/`DateFormatEcho` in
    /// `DeviceConfigGapPackets.swift`.
    case dateFormat = 0x04
    /// See `TimeRequest` in `DeviceConfigGapPackets.swift`.
    case timeRequest = 0x05
    /// See `ProductInfoRequest`/`ProductInfoResponse` in
    /// `DeviceConfigGapPackets.swift`.
    case productInfo = 0x07
    /// See `BatteryLevelRequest`/`BatteryLevelResponse` in
    /// `DeviceConfigGapPackets.swift`. See also `batteryLevelChanged`
    /// (`0x27`) below — upstream's own doc comment on that sibling id
    /// calls it "Same format, async (receive) only", and it's the
    /// strongest lead this project has on the previously-unexplained
    /// live-captured `0x000186A4` result code noted in
    /// `ResultCode.swift`'s header.
    case batteryLevel = 0x08
    /// See `ActivateOnLiftRequest` in `DeviceConfigGapPackets.swift`.
    case activateOnLift = 0x09
    /// Delete-all-DND-rules request. See `DndDeleteRequest` in
    /// `DeviceConfigGapPackets.swift`.
    case dndDelete = 0x0B
    /// Add/replace a DND rule. See `DndAddRequest` in
    /// `DeviceConfigGapPackets.swift`.
    case dndAdd = 0x0C
    /// See `FactoryResetRequest` in `DeviceConfigGapPackets.swift`.
    case factoryReset = 0x0D
    case bond = 0x0E
    case bondParams = 0x0F
    /// See `PhoneInfoRequest`/`PhoneInfoResponse` in
    /// `DeviceConfigGapPackets.swift`.
    case phoneInfo = 0x10
    /// Confirmed live (2026-12-04): a real capture of this command's
    /// response was a bare generic result-code tag (`0x7F` = `0x186A3`,
    /// see `HuaweiResultCode` in ResultCode.swift) — upstream's own
    /// `ActivityType.Response.parseTlv()` is a no-op (it reads nothing
    /// at all), so this project doesn't know what, if anything, this
    /// command's response carries beyond that result code either.
    case activityType = 0x12
    case auth = 0x13
    case deviceStatus = 0x16
    /// See `WearLocationRequest` in `DeviceConfigGapPackets.swift`.
    case wearLocation = 0x1A
    /// See `NavigateOnRotateRequest` in `DeviceConfigGapPackets.swift`.
    case navigateOnRotate = 0x1B
    /// Confirmed from `DeviceConfig.java`'s own `DndLiftWristType`
    /// inner class. A device capability query (which "lift wrist to
    /// check DND status" styles this watch supports), distinct from
    /// `dndAdd`/`dndDelete`'s own DND rule content. See
    /// `DndLiftWristTypeRequest`/`Response` in
    /// `DeviceConfigGapPackets.swift`.
    case dndLiftWristType = 0x1D
    // Upstream itself only ever gets as far as two bare `// TODO:`
    // comments for ids 0x1F ("set (earphone) double tap action") and
    // 0x20 ("get (earphone) double tap action") — no stub code at all,
    // not even a commented-out class. Not added as cases here: there's
    // nothing upstream to confirm a shape against, and this project
    // doesn't guess one.
    /// A capability query returning this device's default on/off
    /// switch settings; upstream's own `Response.parseTlv()` is a
    /// no-op. See `GetDefaultSwitchRequest` in
    /// `DeviceConfigGapPackets.swift`.
    case getDefaultSwitch = 0x21
    /// Confirmed from `BatteryLevel.java`'s own second top-level
    /// constant, `id_change = 0x27` — upstream's own comment: "Same
    /// format, async (receive) only". See `batteryLevel` (`0x08`)
    /// above for the request/response shape this shares, and
    /// `ResultCode.swift`'s header for the still-unexplained
    /// `0x000186A4` live capture this may connect to.
    case batteryLevelChanged = 0x27
    /// HiChain's 4-step mutual-authentication handshake (can run as two
    /// chained `.auth`+`.bind` cycles — see `HuaweiHiChainOperation` in
    /// `PairingSequence.swift`). Confirmed from `DeviceConfig.java`'s
    /// `HiChain` inner class, which does carry a top-level `id = 0x28`
    /// constant like every other command here — see the correction note
    /// above `connectStatus` below, replacing this enum's own previous
    /// claim that it didn't. The wire shapes (`HiChain.Request`'s 4
    /// steps, `HiChain.Response`) are ported in `HiChainPackets.swift`;
    /// the HMAC/HKDF/AES-GCM math each step performs is ported
    /// separately in `HiChainSequence.swift`. Not yet ported: an actual
    /// live-session orchestrator driving the 4 (or 8) round trips over a
    /// real connection — out of scope for `AntipodeProtocol`, same as
    /// every other pairing request in this service.
    case hiChain = 0x28
    /// The PIN-code exchange step during pairing (watch displays a code
    /// or QR, phone confirms it). Previously referenced in
    /// `PairingSequence.swift` as a bare `0x2C` literal with a "no enum
    /// case" note; confirmed and named here from `DeviceConfig.java`'s
    /// `PinCode` inner class, 2026-12-04.
    case pinCode = 0x2C
    /// Sends three fixed, hardcoded agreement-acceptance TLV blocks
    /// (software update, device-information-management, user-license)
    /// under one `0x81` container — notably, upstream's own `Request`
    /// constructor never sets `this.complete = true`, unlike every
    /// other request in this service; flagged, not "fixed", since this
    /// project transcribes upstream quirks rather than smoothing them
    /// over. See `AcceptAgreementRequest` in
    /// `DeviceConfigGapPackets.swift`.
    case acceptAgreement = 0x30
    /// A device capability query, unrelated to time zones despite
    /// sitting right before `timeZoneId` numerically: a bitmap of which
    /// "new sync" variants (tru-sleep/RRI/GPS) this device supports,
    /// which is how the two parallel file-download services
    /// (`FileDownload2CCommand`'s service `0x2C`, vs. the older
    /// `FileDownload0ACommand`'s service `0x0A`) are chosen between per
    /// data type.
    /// Both `FileDownloadService0A.java`'s and `FileDownloadService2C.java`'s
    /// own doc comments point here directly ("Which one is used is
    /// reported by the band in 0x01 0x31"). Confirmed and named here
    /// from `DeviceConfig.java`'s `SettingRelated` inner class
    /// (`id = 0x31`), 2026-12-04. See `SettingRelatedRequest`/
    /// `SettingRelatedResponse` in DeviceCapabilityPackets.swift for the
    /// actual request/bitmap-parsing port.
    case settingRelated = 0x31
    /// See `TimeZoneIdRequest` in `DeviceConfigGapPackets.swift`.
    case timeZoneId = 0x32
    /// HiChain-full's security negotiation step. Previously referenced
    /// in `PairingSequence.swift` as a bare `0x33` literal with a "no
    /// enum case" note; confirmed and named here from
    /// `DeviceConfig.java`'s `SecurityNegotiation` inner class,
    /// 2026-12-04.
    case securityNegotiation = 0x33
    // Correction (2026-12-16): this comment used to claim "HiChain
    // itself still doesn't carry a single top-level `id` constant
    // upstream — it's a multi-step exchange". That was wrong — rereading
    // `DeviceConfig.java`'s `HiChain` inner class while actually porting
    // it (see `case hiChain = 0x28` above) shows it has exactly the same
    // `public static final int id = 0x28;` constant every other command
    // in this file is keyed off. Kept here, struck through by this note
    // rather than deleted, per this project's own convention for
    // correcting a prior claim in place.
    /// See `ConnectStatusRequest` in `DeviceConfigGapPackets.swift`.
    case connectStatus = 0x35
    /// A bare-tag-marker request; the response's `expandCapabilities`
    /// field is read as raw, unguarded bytes (`tlv.getBytes(0x01)`,
    /// no further decoding attempted upstream). See
    /// `ExpandCapabilityRequest`/`Response` in
    /// `DeviceConfigGapPackets.swift`. Not to be confused with
    /// `reverseCapabilities` (`0x3F`) below, which is the one with the
    /// hardcoded 4-byte bitmap.
    case expandCapability = 0x37
    /// A **watch-initiated** request (upstream's own comment on
    /// `PermissionCheckRequest`: "NOTE: request from the watch") asking
    /// the phone to confirm whether a given permission is granted;
    /// `PermissionCheckResponse` echoes the permission back alongside a
    /// status. Resolves this project's previously-uncatalogued "`01
    /// 38`" exchange (RESEARCH.md open question #1, first seen
    /// 2026-12-02, sitting numerically right after the known `0x37`
    /// `ExpandCapability`) — confirmed live again on 2026-12-04 as two
    /// back-to-back encrypted `01`/`38` packets, consistent with this
    /// being exactly a request/response pair. See
    /// `PermissionCheckPackets.swift`.
    case permissionCheck = 0x38
    /// A bare-tag-marker request; upstream's own `Response.parseTlv()`
    /// is a no-op (this project's running tally of confirmed no-op
    /// `DeviceConfig` responses: `activityType`, `menstrual`/
    /// `modifyTime`, `hrRriTest`/`openOrClose`, `getDefaultSwitch`,
    /// this one, and `reverseCapabilities` below). See
    /// `WearStatusRequest`/`Response` in `DeviceConfigGapPackets.swift`.
    case wearStatus = 0x3D
    /// See `SetUpDeviceStatusRequest` in `DeviceConfigGapPackets.swift`.
    case setUpDeviceStatus = 0x3E
    /// Upstream's request hardcodes a fixed 4-byte bitmap
    /// (`0xFD 0xF7 0x73 0x7A`) with only a vague comment ("Bits like
    /// ext capabilities") and no decoding attempted — reproduced as-is,
    /// undecoded, rather than guessed at. `Response.parseTlv()` is
    /// another confirmed no-op (see `wearStatus` above). See
    /// `ReverseCapabilitiesRequest`/`Response` in
    /// `DeviceConfigGapPackets.swift`.
    case reverseCapabilities = 0x3F
    /// Confirmed from `CameraRemote.java`'s own top-level `id = 0x01`
    /// constant — numerically identical to `DeviceConfig.id`
    /// (`HuaweiService.deviceConfig`), not a coincidence of this
    /// catalogue; `CameraRemote.java` is a separate upstream source
    /// file that simply shares `DeviceConfig`'s service namespace for
    /// its two commands. See `CameraRemotePackets.swift`.
    case cameraRemoteStatus = 0x29
    case cameraRemoteSetup = 0x2A
}

/// Commands within the Ephemeris service (0x1F). All three confirmed
/// directly from `Ephemeris.java`.
public enum EphemerisCommand: UInt8 {
    case operatorData = 0x01
    case parameterConsult = 0x02
    case fileStatus = 0x03
}

/// Commands within the FileDownload2C service (0x2C). All seven
/// confirmed directly from `FileDownloadService2C.java`. This project's
/// very first live capture (`0x2C`/`0x05`, i.e. `blockResponse`) is
/// consistent with a file download already in progress rather than one
/// just starting — `fileDownloadInit` (`0x01`) would be the expected
/// first command of a fresh download. The request/response shapes for
/// all seven are ported in `FileDownload2CPackets.swift`.
public enum FileDownload2CCommand: UInt8 {
    case fileDownloadInit = 0x01
    case fileRequestHash = 0x02
    case fileInfo = 0x03
    case requestBlock = 0x04
    case blockResponse = 0x05
    case fileDownloadCompleteRequest = 0x06
    case incomingInitRequest = 0x07
}

/// Commands within the older FileDownload0A service (0x0A), confirmed
/// directly from `FileDownloadService0A.java`. Note the command IDs
/// are *not* the same shape as `FileDownload2CCommand` despite the
/// shared naming: `fileDownloadInit`/`fileParameters` here are one
/// request/response round trip apiece upstream (`FileDownloadInit`'s
/// `Request` is one of four device-type-specific request classes —
/// debug/sleep/GPS/RRI — all sharing the same `Response` shape), and
/// there is no `fileRequestHash` at all on this side. Request/response
/// shapes ported in `FileDownload0APackets.swift`.
public enum FileDownload0ACommand: UInt8 {
    case fileDownloadInit = 0x01
    case fileParameters = 0x02
    case fileInfo = 0x03
    case requestBlock = 0x04
    case blockResponse = 0x05
    case fileDownloadCompleteRequest = 0x06
}

/// Commands within the Notifications service (0x02). **Correction to an
/// earlier correction** (checked directly against `Notifications.java`,
/// `HuaweiNotificationsManager.java`, `AsynchronousResponse.java` and
/// `SendSMSReplyAck.java` upstream, 2026-12-03): most commands below are
/// phone -> watch, but a watch -> phone reply path *does* exist —
/// `notificationReply` (`0x10`) — contradicting what this file's
/// previous note claimed. `notificationAction` is how the *phone*
/// pushes a notification's title/sender/body to the watch to display.
/// `wearMessagePush` is a Do-Not-Disturb-while-not-worn on/off toggle
/// (`SetWearMessagePushRequest` reads a boolean DND preference and sends
/// it) — nothing to do with messaging, despite the name. See
/// `NotificationReplyPackets.swift` for the full `notificationReply`
/// port (`ReplyResponse`/`ReplyAck`), which is this project's strongest
/// lead yet on its stated "send a message from the watch" goal.
public enum NotificationsCommand: UInt8 {
    /// Phone -> watch: push a notification (title/sender/body, optional
    /// vibrate) for the watch to display.
    case notificationAction = 0x01
    case notificationConstraints = 0x02
    case notificationState = 0x04
    case notificationCapabilities = 0x05
    /// Phone -> watch: dismiss a previously-pushed notification.
    case notificationRemoveAction = 0x06
    /// Phone -> watch: Do-Not-Disturb-while-not-worn on/off. Not a
    /// messaging command — see the correction note above.
    case wearMessagePush = 0x08
    // `0x0C` observed live on a real device (RESEARCH.md, 2026-12-02)
    // but not yet identified — not added above as a guessed-at case.
    /// Watch -> phone: the user replied to (or sent a canned reply for)
    /// a mirrored notification. Phone -> watch: `ReplyAck` on the same
    /// command id acknowledges it (SMS replies only). Confirmed live in
    /// `Notifications.java`'s `NotificationReply` inner class — see
    /// `NotificationReplyPackets.swift` for the full TLV port.
    case notificationReply = 0x10
}

/// Commands within the Contacts service (0x03).
public enum ContactsCommand: UInt8 {
    case contactsSet = 0x01
    case contactsCount = 0x02
}

/// Commands within the Calls service (0x04).
public enum CallsCommand: UInt8 {
    case answerCallResponse = 0x01
}

/// Commands within the FitnessData service (0x07) — the core of
/// Apple-Health-style sync: steps, sleep, heart rate, SpO2, skin
/// temperature, activity goals/totals.
public enum FitnessDataCommand: UInt8 {
    case motionGoal = 0x01
    case userInfo = 0x02
    case fitnessTotals = 0x03
    case activityReminder = 0x07
    case deviceReportThreshold = 0x0E
    case truSleep = 0x16
    case enableAutomaticHeartRate = 0x17
    // No case for 0x13/0x21: `HeartRateZoneConfigPacket` uses those two
    // ids (simple/extended) for what's functionally the same request as
    // `TrackP2PPackets.swift`'s already-ported P2P equivalent — a device
    // gets exactly one of the two paths, never both (see
    // `TrackP2PPackets.swift`'s own file comment). Deliberately not
    // added here or ported in `FitnessDataExtrasPackets.swift`, to avoid
    // maintaining two parallel implementations of one feature.
    case enableRealtimeHeartRate = 0x1C
    case highHeartRateAlert = 0x1D
    case lowHeartRateAlert = 0x22
    case notifyRestHeartRate = 0x23
    case enableAutomaticSpo2 = 0x24
    case lowSpoAlert = 0x25
    case runPaceConfig = 0x28
    case mediumToStrengthThreshold = 0x29
    case skinTemperatureMeasurement = 0x2A
    // MessageCount / MessageData (step + sleep history) use two
    // *different* ids depending on data type rather than one id per
    // class — see below.
}

/// `FitnessData.MessageCount` / `FitnessData.MessageData` use distinct
/// ids per data type (step vs. sleep) rather than one id for the whole
/// request, because a single history-sync command fetches either kind.
public enum FitnessHistoryDataType: UInt8 {
    case stepCount = 0x0A
    case stepData = 0x0B
    case sleepCount = 0x0C
    case sleepData = 0x0D
}

/// Commands within the Alarms service (0x08).
///
/// Correction (2026-12-08): this previously only listed
/// `eventAlarmsRequest`, with a comment claiming the other
/// request/response pairs "don't carry their own distinct id constants
/// upstream" — wrong; a full read of `Alarms.java` (for the
/// AlarmsPackets.swift port) shows all four do: `SmartAlarmRequest.id`,
/// `EventAlarmsList.id`, and `SmartAlarmList.id` are declared right
/// alongside `EventAlarmsRequest.id`. Corrected in place rather than
/// silently, per this project's own rule about fixing wrong prior
/// claims.
public enum AlarmsCommand: UInt8 {
    case eventAlarmsRequest = 0x01
    case smartAlarmRequest = 0x02
    case eventAlarmsListRequest = 0x03
    case smartAlarmListRequest = 0x04
}

/// Commands within the Weather service (0x0F).
public enum WeatherCommand: UInt8 {
    case currentWeatherRequest = 0x01
    case weatherSupport = 0x02
    case weatherDeviceRequest = 0x04
    case weatherUnitRequest = 0x05
    case weatherExtendedSupport = 0x06
    case weatherErrorSimple = 0x07
    case weatherForecastData = 0x08
    case weatherStart = 0x09
    case weatherSunMoonSupport = 0x0A
    case weatherErrorExtended = 0x0C
}

/// Commands within the GpsAndTime service (0x18).
public enum GpsAndTimeCommand: UInt8 {
    case gpsParameters = 0x01
    case gpsStatus = 0x02
    case gpsData = 0x03
    case currentGpsRequest = 0x07
}

/// Commands within the Workout service (0x17).
///
/// Resolved: an earlier version of this enum's comment claimed that
/// `WorkoutData`/`WorkoutPace`/`WorkoutSwimSegments`/`NotifyHeartRate`
/// "don't carry their own distinct id constants upstream beyond the
/// service id." Having since read `Workout.java` directly (see
/// `WorkoutPackets.swift`), that was wrong: every one of them declares
/// its own `id` constant exactly like `WorkoutCount`/`WorkoutTotals` —
/// corrected below, with the remaining four ids this enum was missing
/// (`WorkoutSpO2`/`WorkoutCapability`/`WorkoutSections` included).
public enum WorkoutCommand: UInt8 {
    case workoutCount = 0x07
    case workoutTotals = 0x08
    case workoutData = 0x0A
    case workoutPace = 0x0C
    case workoutSwimSegments = 0x0E
    case workoutSpO2 = 0x14
    case workoutCapability = 0x15
    case workoutSections = 0x16
    case notifyHeartRate = 0x17
}

/// Commands within the MusicControl service (0x25).
public enum MusicControlCommand: UInt8 {
    case musicStatusResponse = 0x01
    case musicInfo = 0x02
    case control = 0x03
    // 0x09 (uploadMusicFileInfo) was missing from this enum until
    // MusicControlPackets.swift was ported -- UploadMusicFileInfo.id
    // is declared `int` rather than `byte` upstream, unlike every
    // other case here, confirmed directly from source (see
    // MusicControlPackets.swift's own header comment for that file).
    case musicInfoParams = 0x04
    case musicList = 0x05
    case musicPlaylists = 0x06
    case musicPlaylistMusics = 0x07
    case musicOperation = 0x08
    case uploadMusicFileInfo = 0x09
    case extendedMusicInfoParams = 0x0D
}

/// Commands within the AccountRelated service (0x1A).
public enum AccountRelatedCommand: UInt8 {
    case sendAccountToDevice = 0x01
    case sendExtendedAccountToDevice = 0x05
    case sendCountryCodeToDevice = 0x0A
}

/// Commands within the App service (0x2A). Confirmed directly from
/// `App.java`.
public enum AppCommand: UInt8 {
    case appDelete = 0x01
    case appNames = 0x03
    case appInfoParams = 0x06
}

/// Commands within the Watchface service (0x27). Confirmed directly
/// from `Watchface.java`. `0x04` is never used anywhere in that file —
/// a real gap in upstream's own command numbering, not an omission
/// here.
public enum WatchfaceCommand: UInt8 {
    case watchfaceParams = 0x01
    case deviceWatchInfo = 0x02
    case watchfaceOperation = 0x03
    case watchfaceConfirm = 0x05
    case watchfaceNameInfo = 0x06
}

/// Commands within the DataSync service (0x37). Confirmed directly
/// from `DataSync.java`.
public enum DataSyncCommand: UInt8 {
    case configCommand = 0x01
    case eventCommand = 0x02
    case dataCommand = 0x03
    case dictDataCommand = 0x04
}

/// Commands within the FileUpload service (0x28). Confirmed directly
/// from `FileUpload.java`. `fileNextChunkSend` (`0x06`) is listed here
/// for completeness of the command-id space, but has no corresponding
/// request builder in `FileUploadPackets.swift` -- see that file's
/// header comment for why (upstream's own `FileNextChunkSend` class
/// never builds a TLV payload at all; its real wire content comes from
/// a separate, stateful raw-chunk-framing method on the shared
/// `HuaweiPacket` base class, out of scope for this file's static
/// TLV-payload-function architecture).
public enum FileUploadCommand: UInt8 {
    case fileInfoSend = 0x02
    case fileHashSend = 0x03
    case fileUploadConsultAck = 0x04
    case fileNextChunkParams = 0x05
    case fileNextChunkSend = 0x06
    case fileUploadResult = 0x07
    case fileUploadDeviceResponse = 0x08
}

/// Commands within the Earphones service (0x2B). Confirmed directly
/// from `Earphones.java` plus the request-builder classes it depends
/// on in `service/devices/huawei/requests/` (`SetAudioModeRequest`,
/// `SetANCModeRequest`, `SetBetterAudioQualityRequest`,
/// `SetVoiceBoostRequest`) for the enum values those classes pass in --
/// those request-builder/orchestration classes are otherwise out of
/// this project's scope (see Commands.swift's header), but their
/// nested enums were the only source for the byte codes used here.
public enum EarphonesCommand: UInt8 {
    case inEarState = 0x03
    /// Shared by **three** different upstream request classes --
    /// `SetAudioModeRequest`, `SetANCModeRequest`, and
    /// `SetVoiceBoostRequest` -- which all literally declare `id =
    /// 0x04` in `Earphones.java`. See `EarphonesPackets.swift` for how
    /// the TLV tag used (`0x01` vs `0x02`) and a leading discriminator
    /// byte inside the `0x02`-tagged payloads tell the three apart.
    case setAudioSubMode = 0x04
    case setPauseWhenRemovedFromEar = 0x10
    case getAudioMode = 0x2A
    case setBetterAudioQuality = 0xA2
    case getBetterAudioQuality = 0xA3
}

/// Commands within the OTA service (0x09). Confirmed directly from
/// `OTA.java`. `setStatus`'s command id (`0x09`) happens to numerically
/// match the OTA *service* id itself -- confirmed to be coincidence,
/// not a copy-paste mistake: service id and command id are separate
/// namespaces, and nothing else about `SetStatus` suggests it's
/// misplaced.
public enum OTACommand: UInt8 {
    case startQuery = 0x01
    case dataParams = 0x02
    case dataChunkRequest = 0x03
    /// No request builder exists for this one in `OTAPackets.swift` --
    /// see that file's header comment for why (the same
    /// out-of-architecture raw-chunk-framing situation already
    /// documented for `FileUploadPackets.swift`'s `fileNextChunkSend`).
    case nextChunkSend = 0x04
    case sizeReport = 0x05
    case updateResult = 0x06
    case deviceError = 0x07
    case setStatus = 0x09
    case setAutoUpdate = 0x0C
    case notifyNewVersion = 0x0E
    case deviceRequest = 0x0F
    case progress = 0x12
    case getMode = 0x13
    case setChangeLog = 0x14
    case getChangeLog = 0x15
}

/// Commands within the shared `disconnectNotificationOrFindPhone`
/// service (`0x0B`) — see that case's doc comment above for how
/// `DisconnectNotification.java` and `FindPhone.java` are told apart
/// despite sharing a service id. See `FindPhonePackets.swift`.
public enum DisconnectNotificationOrFindPhoneCommand: UInt8 {
    case findPhoneResponse = 0x01
    case findPhoneStop = 0x02
    case disconnectNotificationSetting = 0x03
}

/// Commands within the LocaleConfig service (`0x0C`). Tag gap `0x02`-
/// `0x04` confirmed present in the source between `setLanguageSetting`
/// and `setTemperatureUnitSetting` — not an omission here. See
/// `LocaleConfigPackets.swift`.
public enum LocaleConfigCommand: UInt8 {
    case setLanguageSetting = 0x01
    case setTemperatureUnitSetting = 0x05
}

/// Commands within the WorkMode service (`0x26`). Only `switchStatus`
/// (`0x02`) is live, compiled Java upstream. Ids `0x01` ("ModeStatus")
/// and `0x03` ("FootWear") exist only as commented-out class stubs in
/// `WorkMode.java` — never implemented, never compiled — so they get
/// no case here; adding one would be guessing a protocol upstream's
/// own author never committed to. See `WorkModePackets.swift`.
public enum WorkModeCommand: UInt8 {
    case switchStatus = 0x02
}

/// Commands within the Menstrual service (`0x32`). Upstream declares
/// only these two command ids; nothing else lives in `Menstrual.java`.
/// See `MenstrualPackets.swift`.
public enum MenstrualCommand: UInt8 {
    /// `Menstrual.ModifyTime` upstream (phone -> watch request, watch
    /// -> phone response). The response's own `parseTlv()` is a
    /// no-op — upstream's own comment on it is literally "Do not know
    /// data yet" — so, per the same precedent as `HuaweiService
    /// .activityType` above, no dedicated Swift response type exists
    /// for it here; this project has no confirmed information on
    /// what, if anything, it carries.
    case modifyTime = 0x02
    case capability = 0x05
}

/// Commands within the HrRriTest service (`0x19`). Upstream declares
/// only these two command ids; nothing else lives in `HrRriTest.java`.
/// See `HrRriTestPackets.swift`.
public enum HrRriTestCommand: UInt8 {
    /// `HrRriTest.OpenOrClose` upstream (phone -> watch request, watch
    /// -> phone response). The response's own `parseTlv()` is a
    /// no-op (an entirely empty method body, not even a comment) — so,
    /// per the same precedent as `HuaweiService.activityType` and
    /// `MenstrualCommand.modifyTime` above, no dedicated Swift
    /// response type exists for it here.
    case openOrClose = 0x01
    /// `HrRriTest.RriData` upstream — watch -> phone only, no matching
    /// request class exists in the source at all; presumably pushed
    /// once a capture opened by `openOrClose` produces data.
    case rriData = 0x05
}

/// Commands within the Stress service (`0x20`). Upstream declares
/// only this one command id; nothing else lives in `Stress.java`.
/// See `StressPackets.swift`.
public enum StressCommand: UInt8 {
    case automaticStress = 0x09
}

/// Commands within the ECG service (`0x23`). Upstream declares only
/// this one command id; nothing else lives in `ECG.java`. See
/// `ECGPackets.swift`.
public enum ECGCommand: UInt8 {
    case setECGOpen = 0x10
}

/// Commands within the Breath service (`0x2D`). Upstream declares
/// only this one command id; nothing else lives in `Breath.java`
/// (which, unlike every other file ported so far, carries no AGPL
/// license header of its own — noted for completeness, not acted on;
/// this project's own license still applies to this Swift port). See
/// `BreathPackets.swift`.
public enum BreathCommand: UInt8 {
    case sleepBreath = 0x01
}

/// Commands within the EphemerisFileUpload service (`0x1C`). Upstream
/// declares all six of these ids as Java `int` rather than `byte` —
/// see `EphemerisFileUploadPackets.swift`'s file header for why this
/// project still types them `UInt8` throughout. See
/// `EphemerisFileUploadPackets.swift`.
public enum EphemerisFileUploadCommand: UInt8 {
    case fileList = 0x01
    case fileConsult = 0x02
    case querySingleFileInfo = 0x03
    case dataRequest = 0x04
    case uploadData = 0x05
    case uploadDone = 0x06
}
