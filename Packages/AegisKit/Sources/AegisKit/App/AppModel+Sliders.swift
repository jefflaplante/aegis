import AegisCore
import Foundation

// Sliders of plugin tiles and sheets (`surface.media.v1`,
// AegisCore/MediaScene.swift). The value is sent once, when the user lets
// go, and answered like a tap on a plugin's button: `surface_ack` or an
// `error_response`, both taken in `pluginButtonTake`. The slider waits in
// `pluginButtons` under its node id, so its tile lists it among the busy
// ones until then.

extension AppModel {
    /// Sends the value a slider was let go at. False when nothing was
    /// sent and nothing will be: the slider goes back to what the tile says.
    /// Let go again before the last value was answered, the new one waits
    /// and is sent when the answer arrives, so the gateway is never asked
    /// twice at once for one slider and the last value wins.
    public func setSlider(widgetID: String, nodeID: String, value: Double) -> Bool {
        guard connection == .online, let gateway else {
            showTileNotice("Not connected. Nothing was sent", on: widgetID)
            return false
        }
        let requestID = "sld_\(UUID().uuidString)"
        guard pluginButtons.begin(requestID: requestID, widgetID: widgetID, actionID: nodeID, now: Date()) else {
            sliderQueue[PluginButtons.key(widgetID: widgetID, actionID: nodeID)] = value
            return true
        }
        schedulePluginButtonExpiry()
        own(requestID)
        Task { try? await gateway.send(SurfaceSliderOut(
            widgetID: widgetID, nodeID: nodeID, value: value, requestID: requestID)) }
        return true
    }

    /// The answer to `tap` arrived: the value that waited behind it goes.
    func sliderAnswered(_ tap: PluginButtons.Tap) {
        let key = PluginButtons.key(widgetID: tap.widgetID, actionID: tap.actionID)
        guard let value = sliderQueue.removeValue(forKey: key) else { return }
        _ = setSlider(widgetID: tap.widgetID, nodeID: tap.actionID, value: value)
    }

    /// Taps that were never answered were let go: so are the values that
    /// waited behind them.
    func slidersExpired() {
        let busy = pluginButtons.busy
        sliderQueue = sliderQueue.filter { busy.contains($0.key) }
    }
}
