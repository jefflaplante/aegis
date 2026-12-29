#if os(iOS)
import AegisCore
import AegisFood
import AegisTraining
import Combine
import Foundation
import WidgetKit

/// Keeps the Home Screen and Lock Screen widgets in step with the food
/// log and the training programme: each time one of them changes, the
/// small file its widgets draw from is written again (`GlanceStore`) and
/// those widgets are told. Nothing is written where the app has no shared
/// container, and the widgets then say to open the app.
@MainActor
public final class GlanceWriter {
    public static let shared = GlanceWriter()

    private var food: AnyCancellable?
    private var training: AnyCancellable?
    private weak var trainingModel: TrainingModel?
    private var foodPaused = false
    private var trainingPaused = false

    /// Paused (a household member without the food log is signed in), the
    /// food widgets have nothing to show and nothing is written. Taps on
    /// them already waiting are kept for the log.
    public func setFoodPaused(_ paused: Bool) {
        guard paused != foodPaused else { return }
        foodPaused = paused
        guard paused else { return }
        GlanceStore.remove(FoodGlance.file)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The same for Training's.
    public func setTrainingPaused(_ paused: Bool) {
        guard paused != trainingPaused else { return }
        trainingPaused = paused
        if paused {
            GlanceStore.remove(TrainingGlance.file)
            WidgetCenter.shared.reloadAllTimelines()
        } else if let trainingModel {
            write(training: trainingModel)
        }
    }

    /// The person whose food log it was is no longer signed in: their
    /// figures leave the widgets and their model is no longer followed.
    public func leaveFood() {
        food = nil
        GlanceStore.remove(FoodGlance.file)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The same for Training's.
    public func leaveTraining() {
        training = nil
        trainingModel = nil
        GlanceStore.remove(TrainingGlance.file)
        WidgetCenter.shared.reloadTimelines(ofKind: TrainingWidget.kind)
    }

    /// Follows the food log, until `leaveFood`. The first call writes at
    /// once; later calls do nothing.
    public func follow(food model: FoodModel) {
        guard food == nil else { return }
        write(food: model)
        food = model.$snapshot
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model else { return }
                self.write(food: model)
            }
    }

    /// Follows the Training pane's model, from when it is first made.
    public func follow(training model: TrainingModel) {
        trainingModel = model
        guard training == nil else { return }
        write(training: model)
        training = model.$snapshot
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model else { return }
                self.write(training: model)
            }
    }

    /// Also when the app comes to the front: the days kept move on with
    /// the clock even when nothing was logged.
    ///
    /// Coffees tapped on the caffeine widget since the last time are
    /// logged first, each at the time of its tap, and are then the
    /// log's, not the widget's.
    /// Glasses of water tapped on the water widget or the Log water
    /// control are taken the same way.
    public func write(food model: FoodModel) {
        guard !foodPaused, model.person != .nobody else { return }
        // Someone else's wait until they are signed in again.
        let person = model.person.tag
        let taps = CoffeeTaps.stored().of(person)
        if !taps.taps.isEmpty {
            model.take(taps.taps)
            GlanceStore.write(CoffeeTaps.stored().except(person), name: CoffeeTaps.file)
        }
        let glasses = WaterTaps.stored().of(person)
        if !glasses.taps.isEmpty {
            model.take(glasses.taps)
            GlanceStore.write(WaterTaps.stored().except(person), name: WaterTaps.file)
        }
        let took = !taps.taps.isEmpty || !glasses.taps.isEmpty
        guard GlanceStore.write(model.glance(), name: FoodGlance.file) || took else { return }
        for kind in FoodWidgetKind.all { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }

    public func write(training model: TrainingModel) {
        guard !trainingPaused else { return }
        guard GlanceStore.write(TrainingGlance(model.snapshot), name: TrainingGlance.file) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: TrainingWidget.kind)
    }
}
#endif
