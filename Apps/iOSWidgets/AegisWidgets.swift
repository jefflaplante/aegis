import AegisTraining
import SwiftUI
import WidgetKit

/// The iPhone app's widget extension. It holds one thing: the rest timer's
/// Live Activity, which is drawn by AegisTraining (the Lock Screen and the
/// Dynamic Island show the end time and count down by themselves).
@main
struct AegisWidgets: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
    }
}
