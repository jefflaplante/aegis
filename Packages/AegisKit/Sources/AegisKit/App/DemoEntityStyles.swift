import AegisCore
import Foundation

/// The Styles page of the demo (`--demo`, `--demo-page=4`): the invented
/// devices of DemoEntities drawn in every `style` of the entity node and
/// with both sets of controls (home contract v1.8), so each can be tried
/// with no gateway. A scene exactly as an agent would write it.
enum DemoEntityStyles {
    static let page = HomePage(id: "styles", name: "Styles")

    /// The page's tiles, as `widget.put` payloads.
    static let widgets = #"""
        {"id": "style-tiles", "slot": "home", "page": "styles", "title": "Tiles", "order": 1, "span": 2, "root": {"type": "grid", "min_cell": 104, "gap": 8, "children": [
            {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "icon": "pendant", "style": "tile"},
            {"type": "entity", "entity": "light.reading_lamp", "style": "tile"},
            {"type": "entity", "entity": "fan.bedroom", "style": "tile"},
            {"type": "entity", "entity": "switch.coffee_machine", "label": "Coffee", "icon": "cup", "style": "tile"},
            {"type": "entity", "entity": "switch.tv", "icon": "tv", "style": "tile"},
            {"type": "entity", "entity": "climate.hallway", "style": "tile"},
            {"type": "entity", "entity": "cover.office_blind", "label": "Blind", "style": "tile"},
            {"type": "entity", "entity": "cover.garage_door", "label": "Garage", "style": "tile"},
            {"type": "entity", "entity": "lock.front_door", "label": "Front door", "style": "tile"},
            {"type": "entity", "entity": "alarm_control_panel.house", "label": "Alarm", "style": "tile"},
            {"type": "entity", "entity": "scene.movie_night", "label": "Movies", "style": "tile"},
            {"type": "entity", "entity": "script.goodnight", "icon": "bed", "style": "tile"},
            {"type": "entity", "entity": "binary_sensor.washer_leak", "label": "Washer", "icon": "washer", "style": "tile"},
            {"type": "entity", "entity": "sensor.outdoor_temperature", "style": "tile"}
        ]}},
        {"id": "style-pills", "slot": "home", "page": "styles", "title": "Pills", "order": 2, "span": 2, "root": {"type": "stack", "axis": "h", "gap": 6, "children": [
            {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "icon": "pendant", "style": "pill"},
            {"type": "entity", "entity": "light.reading_lamp", "style": "pill"},
            {"type": "entity", "entity": "fan.bedroom", "style": "pill"},
            {"type": "entity", "entity": "switch.coffee_machine", "label": "Coffee", "icon": "cup", "style": "pill"},
            {"type": "entity", "entity": "switch.tv", "icon": "tv", "style": "pill"},
            {"type": "entity", "entity": "climate.hallway", "style": "pill"},
            {"type": "entity", "entity": "cover.office_blind", "label": "Blind", "style": "pill"},
            {"type": "entity", "entity": "cover.garage_door", "label": "Garage", "style": "pill"},
            {"type": "entity", "entity": "lock.front_door", "label": "Front door", "style": "pill"},
            {"type": "entity", "entity": "alarm_control_panel.house", "label": "Alarm", "style": "pill"},
            {"type": "entity", "entity": "scene.movie_night", "label": "Movies", "style": "pill"},
            {"type": "entity", "entity": "script.goodnight", "icon": "bed", "style": "pill"},
            {"type": "entity", "entity": "binary_sensor.washer_leak", "label": "Washer", "icon": "washer", "style": "pill"},
            {"type": "entity", "entity": "sensor.outdoor_temperature", "style": "pill"}
        ]}},
        {"id": "style-dense", "slot": "home", "page": "styles", "title": "Dense", "order": 3, "root": {"type": "stack", "axis": "v", "gap": 0, "children": [
            {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "icon": "pendant", "style": "dense"},
            {"type": "entity", "entity": "light.reading_lamp", "style": "dense"},
            {"type": "entity", "entity": "fan.bedroom", "style": "dense"},
            {"type": "entity", "entity": "switch.coffee_machine", "label": "Coffee", "icon": "cup", "style": "dense"},
            {"type": "entity", "entity": "switch.tv", "icon": "tv", "style": "dense"},
            {"type": "entity", "entity": "climate.hallway", "style": "dense"},
            {"type": "entity", "entity": "cover.office_blind", "label": "Blind", "style": "dense"},
            {"type": "entity", "entity": "cover.garage_door", "label": "Garage", "style": "dense"},
            {"type": "entity", "entity": "lock.front_door", "label": "Front door", "style": "dense"},
            {"type": "entity", "entity": "alarm_control_panel.house", "label": "Alarm", "style": "dense"},
            {"type": "entity", "entity": "scene.movie_night", "label": "Movies", "style": "dense"},
            {"type": "entity", "entity": "script.goodnight", "icon": "bed", "style": "dense"},
            {"type": "entity", "entity": "binary_sensor.washer_leak", "label": "Washer", "icon": "washer", "style": "dense"},
            {"type": "entity", "entity": "sensor.outdoor_temperature", "style": "dense"}
        ]}},
        {"id": "style-rows", "slot": "home", "page": "styles", "title": "Rows", "order": 4, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
            {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "icon": "pendant", "style": "rows"},
            {"type": "entity", "entity": "fan.bedroom", "style": "rows"},
            {"type": "entity", "entity": "climate.hallway", "style": "rows"},
            {"type": "entity", "entity": "cover.office_blind", "label": "Blind", "style": "rows"}
        ]}},
        {"id": "style-classic", "slot": "home", "page": "styles", "title": "Rows, classic controls", "order": 5, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
            {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "icon": "pendant", "style": "rows", "control": "classic"},
            {"type": "entity", "entity": "fan.bedroom", "style": "rows", "control": "classic"},
            {"type": "entity", "entity": "climate.hallway", "style": "rows", "control": "classic"},
            {"type": "entity", "entity": "cover.office_blind", "label": "Blind", "style": "rows", "control": "classic"}
        ]}},
        {"id": "style-auto", "slot": "home", "page": "styles", "title": "Auto", "order": 6, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
          {"type": "text", "value": "Room for rows", "style": "label"},
            {"type": "entity", "entity": "light.reading_lamp"},
            {"type": "entity", "entity": "switch.tv", "icon": "tv"},
          {"type": "text", "value": "A panel 150 points high", "style": "label"},
          {"type": "panel", "height": 150, "children": [
            {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "icon": "pendant"},
            {"type": "entity", "entity": "fan.bedroom"},
            {"type": "entity", "entity": "climate.hallway"},
            {"type": "entity", "entity": "lock.front_door", "label": "Front door"}
          ]},
          {"type": "text", "value": "Four columns", "style": "label"},
          {"type": "grid", "columns": 4, "gap": 6, "children": [
            {"type": "entity", "entity": "light.reading_lamp"},
            {"type": "entity", "entity": "fan.bedroom"},
            {"type": "entity", "entity": "switch.tv", "icon": "tv"},
            {"type": "entity", "entity": "sensor.outdoor_temperature"}
          ]}
        ]}}
    """#
}
