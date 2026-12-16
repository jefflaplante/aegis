import AegisFood
import AegisTraining
import SwiftUI
import WidgetKit

/// The iPhone app's widget extension. Everything it lists is drawn by the
/// package: the rest timer's Live Activity and the Training widget by
/// AegisTraining, the caffeine and food widgets by AegisFood. The caffeine
/// widget itself is here (CaffeineWidget.swift), for its button. The widgets
/// read small files the app leaves in the container the two share
/// (`GlanceStore` in AegisCore).
@main
struct AegisWidgets: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
        CaffeineWidget()
        MacrosWidget()
        TrainingWidget()
    }
}
