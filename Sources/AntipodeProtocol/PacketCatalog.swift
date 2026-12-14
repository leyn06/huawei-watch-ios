// Antipode — an independent iOS client for Huawei wearables
//
// A small debugging/analysis helper: given the (serviceId, commandId)
// pair read off a live packet — see Framing.swift's
// `ReassembledHuaweiPacket` — returns the best human-readable name this
// project's own catalog (Commands.swift) can give it, instead of
// manually grepping Commands.swift by hand every time a new capture
// comes in (see RESEARCH.md's "picking this up again" section, which
// this is meant to speed up).
//
// Deliberately conservative: a *service* byte not in `HuaweiService`
// returns `nil` outright (nothing is known) rather than a placeholder
// string, and an unrecognized *command* byte within a known service
// comes back as `"<service>/0xNN"` rather than a guessed-at name — this
// project's own rule (see Commands.swift's header) is to never guess an
// ID in, and that applies here too: this type only ever surfaces names
// already committed to Commands.swift.
//
// Original work for this project (not a port — there's no equivalent
// upstream debugging helper to port), licensed like the rest of this
// project under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import Foundation

public enum HuaweiPacketCatalog {
    /// A short, human-readable label for `serviceId`/`commandId`, such
    /// as `"deviceConfig.linkParams"` or `"weather.weatherUnitRequest"`.
    ///
    /// Returns `nil` when `serviceId` itself isn't in `HuaweiService`.
    /// When the service is known but `commandId` isn't catalogued for
    /// it, returns `"<service>/0xNN"` instead of `nil`, since the
    /// service name alone is still useful information.
    public static func describe(serviceId: UInt8, commandId: UInt8) -> String? {
        guard let service = HuaweiService(rawValue: serviceId) else { return nil }
        let serviceName = describe(service)
        guard let commandName = describeCommand(service: service, commandId: commandId) else {
            return "\(serviceName)/0x\(String(format: "%02X", commandId))"
        }
        return "\(serviceName).\(commandName)"
    }

    private static func describeCommand(service: HuaweiService, commandId: UInt8) -> String? {
        switch service {
        case .deviceConfig:
            return DeviceConfigCommand(rawValue: commandId).map(describe)
        case .notifications:
            return NotificationsCommand(rawValue: commandId).map(describe)
        case .contacts:
            return ContactsCommand(rawValue: commandId).map(describe)
        case .calls:
            return CallsCommand(rawValue: commandId).map(describe)
        case .fitnessData:
            return FitnessDataCommand(rawValue: commandId).map(describe)
        case .alarms:
            return AlarmsCommand(rawValue: commandId).map(describe)
        case .ota:
            return OTACommand(rawValue: commandId).map(describe)
        case .weather:
            return WeatherCommand(rawValue: commandId).map(describe)
        case .gpsAndTime:
            return GpsAndTimeCommand(rawValue: commandId).map(describe)
        case .workout:
            return WorkoutCommand(rawValue: commandId).map(describe)
        case .musicControl:
            return MusicControlCommand(rawValue: commandId).map(describe)
        case .ephemeris:
            return EphemerisCommand(rawValue: commandId).map(describe)
        case .fileDownload2C:
            return FileDownload2CCommand(rawValue: commandId).map(describe)
        case .fileDownload0A:
            return FileDownload0ACommand(rawValue: commandId).map(describe)
        case .accountRelated:
            return AccountRelatedCommand(rawValue: commandId).map(describe)
        case .app:
            return AppCommand(rawValue: commandId).map(describe)
        case .watchface:
            return WatchfaceCommand(rawValue: commandId).map(describe)
        case .dataSync:
            return DataSyncCommand(rawValue: commandId).map(describe)
        case .fileUpload:
            return FileUploadCommand(rawValue: commandId).map(describe)
        case .earphones:
            return EarphonesCommand(rawValue: commandId).map(describe)
        case .disconnectNotificationOrFindPhone:
            return DisconnectNotificationOrFindPhoneCommand(rawValue: commandId).map(describe)
        case .localeConfig:
            return LocaleConfigCommand(rawValue: commandId).map(describe)
        case .workMode:
            return WorkModeCommand(rawValue: commandId).map(describe)
        case .menstrual:
            return MenstrualCommand(rawValue: commandId).map(describe)
        case .hrRriTest:
            return HrRriTestCommand(rawValue: commandId).map(describe)
        case .stress:
            return StressCommand(rawValue: commandId).map(describe)
        case .ecg:
            return ECGCommand(rawValue: commandId).map(describe)
        case .breath:
            return BreathCommand(rawValue: commandId).map(describe)
        case .ephemerisFileUpload:
            return EphemerisFileUploadCommand(rawValue: commandId).map(describe)
        case .p2p:
            // This service is catalogued by name (Commands.swift) but
            // doesn't have a per-command enum yet — nothing guessed here.
            return nil
        }
    }

    // Swift's default `String(describing:)` on a RawRepresentable enum
    // case already gives the case name (e.g. "linkParams"); these small
    // overloads exist only so the switch above reads as plain lookups
    // rather than repeating `String(describing:)` at every call site.
    private static func describe(_ service: HuaweiService) -> String { String(describing: service) }
    private static func describe(_ command: DeviceConfigCommand) -> String { String(describing: command) }
    private static func describe(_ command: NotificationsCommand) -> String { String(describing: command) }
    private static func describe(_ command: ContactsCommand) -> String { String(describing: command) }
    private static func describe(_ command: CallsCommand) -> String { String(describing: command) }
    private static func describe(_ command: FitnessDataCommand) -> String { String(describing: command) }
    private static func describe(_ command: AlarmsCommand) -> String { String(describing: command) }
    private static func describe(_ command: WeatherCommand) -> String { String(describing: command) }
    private static func describe(_ command: GpsAndTimeCommand) -> String { String(describing: command) }
    private static func describe(_ command: WorkoutCommand) -> String { String(describing: command) }
    private static func describe(_ command: MusicControlCommand) -> String { String(describing: command) }
    private static func describe(_ command: EphemerisCommand) -> String { String(describing: command) }
    private static func describe(_ command: FileDownload2CCommand) -> String { String(describing: command) }
    private static func describe(_ command: FileDownload0ACommand) -> String { String(describing: command) }
    private static func describe(_ command: AccountRelatedCommand) -> String { String(describing: command) }
    private static func describe(_ command: AppCommand) -> String { String(describing: command) }
    private static func describe(_ command: WatchfaceCommand) -> String { String(describing: command) }
    private static func describe(_ command: DataSyncCommand) -> String { String(describing: command) }
    private static func describe(_ command: FileUploadCommand) -> String { String(describing: command) }
    private static func describe(_ command: EarphonesCommand) -> String { String(describing: command) }
    private static func describe(_ command: OTACommand) -> String { String(describing: command) }
    private static func describe(_ command: DisconnectNotificationOrFindPhoneCommand) -> String { String(describing: command) }
    private static func describe(_ command: LocaleConfigCommand) -> String { String(describing: command) }
    private static func describe(_ command: WorkModeCommand) -> String { String(describing: command) }
    private static func describe(_ command: MenstrualCommand) -> String { String(describing: command) }
    private static func describe(_ command: HrRriTestCommand) -> String { String(describing: command) }
    private static func describe(_ command: StressCommand) -> String { String(describing: command) }
    private static func describe(_ command: ECGCommand) -> String { String(describing: command) }
    private static func describe(_ command: BreathCommand) -> String { String(describing: command) }
    private static func describe(_ command: EphemerisFileUploadCommand) -> String { String(describing: command) }
}
