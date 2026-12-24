import AegisFitness
import AegisFood
import SwiftUI

/// Presents the food log sheet over the window when the model asks for it:
/// the Log button on the Nutrition page, the Home Screen quick action, the
/// Mac's File > Log Food, or the demo flag.
struct FoodLogHost: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.sheet(item: $model.foodLog) { request in
            FoodLogSheet(
                model: model.food(), start: request.start.flatMap(FoodLogTab.init(rawValue:)),
                route: request.route.flatMap(FoodDemoRoute.init(rawValue:)), demo: request.demo.flatMap(FoodLogDemo.init(rawValue:)),
                onClose: { model.foodLog = nil })
            #if os(macOS)
                // A Mac sheet takes the size it is given: a phone's column,
                // taller, and wider for the tiles. It grows with the window.
                .frame(minWidth: 600, idealWidth: 640, maxWidth: 760, minHeight: 700, idealHeight: 860)
            #endif
        }
    }
}
