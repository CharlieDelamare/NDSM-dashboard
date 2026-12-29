import SwiftUI

/// The dashboard's colours: emerald and rust on a deep green-charcoal.
enum C {
    static let bg = Color(hex: 0x0F1512)
    static let panel = Color(hex: 0x16201B)
    static let tile = Color(hex: 0x1F2B25)
    static let tileOn = Color(hex: 0x3B2C22)
    static let edge = Color(hex: 0xEFE8DC).opacity(0.07)
    static let text = Color(hex: 0xEFE8DC)
    static let muted = Color(hex: 0x93A197)
    static let emerald = Color(hex: 0x3FB282)
    static let emeraldDeep = Color(hex: 0x1D6B4C)
    static let rust = Color(hex: 0xC4673F)
    static let rustLight = Color(hex: 0xE3946C)
    static let ochre = Color(hex: 0xD6A75E)
    static let blue = Color(hex: 0x8DB2C3)
    static let red = Color(hex: 0xD9705A)

    static func line(_ name: String) -> Color {
        switch name {
        case "F7": return rust
        case "F4": return emeraldDeep
        default: return Color(hex: 0x3C5A80)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    /// "#RRGGBB" or "#RRGGBBAA", as the printer reports its spools
    init?(css: String?) {
        guard let css, css.hasPrefix("#"), css.count == 7 || css.count == 9,
              let v = UInt32(css.dropFirst().prefix(6), radix: 16) else { return nil }
        self.init(hex: v)
    }
}

extension Font {
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: .serif) }
}

/// The names (and emoji) used for "icon" in config.json, as SF Symbols.
enum Symbols {
    private static let names: [String: String] = [
        "lightbulb": "lightbulb", "lamp-floor": "lamp.floor", "lamp": "lamp.table", "blinds": "blinds.horizontal.closed",
        "clapperboard": "movieclapper", "coffee": "cup.and.saucer", "bed-double": "bed.double", "wifi-off": "wifi.slash",
        "washing-machine": "washer", "thermometer": "thermometer.medium", "lock": "lock", "lock-open": "lock.open",
        "moon": "moon", "leaf": "leaf", "speaker": "hifispeaker", "music": "music.note", "disc-3": "opticaldisc",
        "tv": "tv", "wifi": "wifi", "bluetooth": "wave.3.right", "sun": "sun.max", "cloud": "cloud", "snowflake": "snowflake",
        "play": "play.fill", "pause": "pause.fill", "sofa": "sofa", "bath": "bathtub", "power": "power", "sparkles": "sparkles",
        "cable": "cable.connector", "radio": "radio", "umbrella": "umbrella", "wind": "wind", "sunrise": "sunrise",
        "sunset": "sunset", "ship": "ferry", "clock": "clock", "flame": "flame", "printer": "cube",
        "💡": "lightbulb", "🛋️": "sofa", "🪟": "blinds.horizontal.closed", "🎬": "movieclapper", "☕": "cup.and.saucer",
        "🛏️": "bed.double", "🫧": "washer", "🌡️": "thermometer.medium", "🔒": "lock", "🌙": "moon", "🌿": "leaf",
        "🔊": "hifispeaker", "🎛️": "hifispeaker", "🛁": "bathtub", "▶": "play.fill", "📻": "radio", "📺": "tv",
        "🔌": "power", "✨": "sparkles",
    ]
    private static let domains: [String: String] = [
        "light": "lightbulb", "switch": "power", "fan": "wind", "input_boolean": "power", "scene": "sparkles", "script": "sparkles",
        "climate": "thermometer.medium", "cover": "blinds.horizontal.closed", "lock": "lock", "sensor": "thermometer.medium",
        "media_player": "hifispeaker",
    ]
    static func named(_ icon: String?, else fallback: String = "sparkles") -> String { icon.flatMap { names[$0] } ?? fallback }
    static func domain(_ d: String) -> String { domains[d] ?? "sparkles" }
}
