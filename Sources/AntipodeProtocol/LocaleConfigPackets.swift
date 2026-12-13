// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/LocaleConfig.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A small, phone -> watch-only service: set the watch's locale and
// measurement system together, and set its temperature display unit
// separately. No Response class exists for either request upstream.
// Tag gap `0x02`-`0x04` confirmed present in the source between the
// two command ids — not an omission in this port.

/// `LocaleConfig.id` upstream.
public enum LocaleConfigService {
    public static let id: UInt8 = 0x0C
}

/// `LocaleConfig.MeasurementSystem` upstream — a plain pair of `byte`
/// constants upstream, with its own `// TODO: enum?` comment inviting
/// exactly this. The wire encoding (`0x00`/`0x01`) is unchanged; this
/// is purely a port-side ergonomics improvement upstream itself
/// suggested but never made.
public enum LocaleConfigMeasurementSystem: UInt8 {
    case metric = 0x00
    case imperial = 0x01
}

/// `LocaleConfig.SetLanguageSetting` upstream. `locale` is upstream's
/// own raw `byte[]` parameter — not a `String` there either — kept as
/// `[UInt8]` here rather than converting to/from a Swift `String`, to
/// match exactly; upstream never specifies the encoding (ASCII locale
/// identifier, e.g. `"en_US"`, is the plausible guess from context, not
/// a confirmed fact).
public enum LocaleConfigSetLanguageSettingRequest {
    public static let commandId: UInt8 = LocaleConfigCommand.setLanguageSetting.rawValue

    public static func payload(locale: [UInt8], measurement: LocaleConfigMeasurementSystem) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, locale)
            .put(0x02, measurement.rawValue)
            .serialize()
    }
}

/// `LocaleConfig.SetTemperatureUnitSetting` upstream. Upstream declares
/// its one parameter `byte isFahrenheit`, not `boolean` — the name
/// suggests a flag, but the type doesn't enforce 0/1, so this is kept
/// as a raw `UInt8` rather than widened into a Swift `Bool`, matching
/// upstream's own choice not to.
public enum LocaleConfigSetTemperatureUnitSettingRequest {
    public static let commandId: UInt8 = LocaleConfigCommand.setTemperatureUnitSetting.rawValue

    public static func payload(isFahrenheit: UInt8) -> [UInt8] {
        HuaweiTLV().put(0x01, isFahrenheit).serialize()
    }
}
