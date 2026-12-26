import Foundation

/// The symbols an `icon` node (and `icon` on a metric or key-value pair)
/// can name. The list is the gateway's (`surface.WeatherIcons`); the
/// artwork is this app's: each name maps to a system symbol.
public enum WeatherIcon {
    public static let symbols: [String: String] = [
        "clear-day": "sun.max.fill",
        "clear-night": "moon.stars.fill",
        "partly-cloudy-day": "cloud.sun.fill",
        "partly-cloudy-night": "cloud.moon.fill",
        "cloudy": "cloud.fill",
        "fog": "cloud.fog.fill",
        "haze": "sun.haze.fill",
        "smoke": "smoke.fill",
        "drizzle": "cloud.drizzle.fill",
        "rain": "cloud.rain.fill",
        "heavy-rain": "cloud.heavyrain.fill",
        "showers-day": "cloud.sun.rain.fill",
        "showers-night": "cloud.moon.rain.fill",
        "thunderstorm": "cloud.bolt.rain.fill",
        "snow": "cloud.snow.fill",
        "sleet": "cloud.sleet.fill",
        "hail": "cloud.hail.fill",
        "wind": "wind",
        "tornado": "tornado",
        "hurricane": "hurricane",
        "hot": "thermometer.sun.fill",
        "cold": "thermometer.snowflake",
        "sunrise": "sunrise.fill",
        "sunset": "sunset.fill",
        "humidity": "humidity.fill",
        "umbrella": "umbrella.fill",
        "rainbow": "rainbow",
        "moon": "moon.fill",
    ]

    /// The system symbol for a name, or nil for one this build does not know
    /// (a newer gateway): the caller then draws nothing.
    public static func symbol(_ name: String?) -> String? {
        guard let name else { return nil }
        return symbols[name]
    }

    /// Points, at standard text size.
    public static func points(size: String?) -> Double {
        switch size {
        case "s": return 14
        case "l": return 34
        case "xl": return 52
        default: return 22
        }
    }

    /// "partly-cloudy-night" read aloud: "partly cloudy night".
    public static func spoken(_ name: String) -> String {
        name.replacingOccurrences(of: "-", with: " ")
    }
}
