import Foundation

/// The Caffeine and Water widget: the caffeine widget and the water
/// widget side by side. Each half is worked out as its own widget works
/// it out; what they share is one timeline, so a coffee or a glass tapped
/// on either half moves both on.
public enum DrinksGlance {
    /// The app's file with the coffees and the glasses tapped since
    /// counted in.
    public static func glance(_ stored: FoodGlance?, coffee: CoffeeTaps, water: WaterTaps, zone: TimeZone = .current)
        -> FoodGlance?
    {
        stored?.adding(coffee.taps, zone: zone).adding(glasses: water.taps, zone: zone)
    }

    /// The moments to draw the widget at from `now`: every half hour for
    /// twelve hours (caffeine falls and the water pace moves with the
    /// clock), where the offer to take back either tap ends, and just
    /// after the day of the log ends.
    public static func moments(now: Date, glance: FoodGlance?, coffee: CoffeeTaps, water: WaterTaps, zone: TimeZone = .current)
        -> [Date]
    {
        var dates = [now] + (1...24).map { now.addingTimeInterval(Double($0) * 1800) }
        dates += [coffee.undoEnds(after: now), water.undoEnds(after: now)].compactMap { $0 }
        if let end = glance?.dayEnds(after: now, zone: zone) { dates.append(end.addingTimeInterval(1)) }
        return Array(Set(dates)).sorted()
    }
}
