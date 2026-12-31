/// An invented recipe, as the recipes plugin draws it: the card with a step
/// done and three ingredients set out, and cook mode at the same step.
extension DemoSheets {
    static let recipe = """
        {"id": "plugin.recipes.recipe.0a1b2c3d4e5f", "slot": "home", "title": "Acme Roast Vegetable Pasta", "detail": "for 4", "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"axis": "v", "gap": 12, "type": "stack", "children": [
            {"lines": 4, "style": "body", "type": "text", "value": "A tray of vegetables roasted until sweet, tossed with pasta, garlic and a little of its own water. One tray, one pan, and good cold the next day."},
            {"align": "center", "axis": "h", "gap": 22, "type": "stack", "wrap": true, "children": [
              {"axis": "v", "gap": 2, "type": "stack", "children": [
                {"align": "center", "axis": "h", "gap": 4, "type": "stack", "children": [
                  {"name": "timer", "size": "s", "tone": "info", "type": "icon"},
                  {"style": "label", "tone": "muted", "type": "text", "value": "Prep"}
                ]},
                {"size": "l", "style": "mono", "tone": "info", "type": "text", "value": "15 min"}
              ]},
              {"axis": "v", "gap": 2, "type": "stack", "children": [
                {"align": "center", "axis": "h", "gap": 4, "type": "stack", "children": [
                  {"name": "flame", "size": "s", "tone": "crit", "type": "icon"},
                  {"style": "label", "tone": "muted", "type": "text", "value": "Cook"}
                ]},
                {"size": "l", "style": "mono", "tone": "crit", "type": "text", "value": "35 min"}
              ]},
              {"axis": "v", "gap": 2, "type": "stack", "children": [
                {"align": "center", "axis": "h", "gap": 4, "type": "stack", "children": [
                  {"name": "timer", "size": "s", "tone": "warn", "type": "icon"},
                  {"style": "label", "tone": "muted", "type": "text", "value": "Total"}
                ]},
                {"size": "l", "style": "mono", "tone": "warn", "type": "text", "value": "50 min"}
              ]},
              {"axis": "v", "gap": 2, "type": "stack", "children": [
                {"align": "center", "axis": "h", "gap": 4, "type": "stack", "children": [
                  {"name": "fork", "size": "s", "tone": "ok", "type": "icon"},
                  {"style": "label", "tone": "muted", "type": "text", "value": "Serves"}
                ]},
                {"size": "l", "style": "mono", "tone": "ok", "type": "text", "value": "4"}
              ]}
            ]},
            {"align": "center", "axis": "h", "gap": 6, "type": "stack", "children": [
              {"style": "chip", "tone": "muted", "type": "text", "value": "dinner"},
              {"style": "chip", "tone": "muted", "type": "text", "value": "vegetarian"},
              {"style": "chip", "tone": "muted", "type": "text", "value": "one tray"}
            ]},
            {"align": "center", "axis": "h", "gap": 8, "type": "stack", "wrap": true, "children": [
              {"action_id": "cook-mode", "label": "Go on at step 2", "sheet": {"args": {"id": "000000000001"}, "view": "cook"}, "tone": "accent", "type": "action"},
              {"action_id": "shop", "label": "Add to shopping list", "plugin": {"args": {"recipe": "000000000001", "servings": 4}, "tool": "shopping_add"}, "tone": "ok", "type": "action"},
              {"action_id": "for-fewer", "label": "Serve 3", "sheet": {"args": {"id": "000000000001", "servings": 3}, "view": "recipe"}, "tone": "info", "type": "action"},
              {"action_id": "for-more", "label": "Serve 5", "sheet": {"args": {"id": "000000000001", "servings": 5}, "view": "recipe"}, "tone": "info", "type": "action"},
              {"action_id": "for-double", "label": "Double", "sheet": {"args": {"id": "000000000001", "servings": 8}, "view": "recipe"}, "tone": "info", "type": "action"}
            ]}
          ]},
          {"columns": 3, "gap": 14, "min_cell": 240, "type": "grid", "children": [
            {"span": 1, "subtitle": "3 of 10 ready", "title": "Ingredients", "tone": "ok", "type": "panel", "children": [
              {"axis": "v", "gap": 8, "type": "stack", "children": [
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-1", "label": "✓", "on": true, "plugin": {"args": {"done": false, "ingredient": 1, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "muted", "type": "text", "value": "1", "weight": "bold"},
                    {"style": "body", "tone": "muted", "type": "text", "value": "large red onion, cut in wedges"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-2", "label": "✓", "on": true, "plugin": {"args": {"done": false, "ingredient": 2, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "muted", "type": "text", "value": "2", "weight": "bold"},
                    {"style": "body", "tone": "muted", "type": "text", "value": "zucchini, sliced"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-3", "label": "✓", "on": true, "plugin": {"args": {"done": false, "ingredient": 3, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "muted", "type": "text", "value": "2", "weight": "bold"},
                    {"style": "body", "tone": "muted", "type": "text", "value": "red bell peppers, in strips"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-4", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 4, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "ok", "type": "text", "value": "3 tbsp", "weight": "bold"},
                    {"style": "body", "type": "text", "value": "olive oil"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-5", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 5, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "ok", "type": "text", "value": "1 tsp", "weight": "bold"},
                    {"style": "body", "type": "text", "value": "kosher salt"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-6", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 6, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "ok", "type": "text", "value": "12 oz", "weight": "bold"},
                    {"style": "body", "type": "text", "value": "penne"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-7", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 7, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "ok", "type": "text", "value": "3 cloves", "weight": "bold"},
                    {"style": "body", "type": "text", "value": "garlic, minced"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-8", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 8, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "ok", "type": "text", "value": "½ cup", "weight": "bold"},
                    {"style": "body", "type": "text", "value": "grated parmesan"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-9", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 9, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 1, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "tone": "ok", "type": "text", "value": "1", "weight": "bold"},
                    {"style": "body", "type": "text", "value": "lemon"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "ingredient-10", "label": "·", "on": false, "plugin": {"args": {"done": true, "ingredient": 10, "recipe": "000000000001"}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "children": [{"style": "body", "type": "text", "value": "Fresh basil, to serve"}], "gap": 1, "grow": 1, "type": "stack"}
                ]}
              ]}
            ]},
            {"span": 2, "subtitle": "1 of 6 done", "title": "Method", "tone": "muted", "type": "panel", "children": [
              {"axis": "v", "gap": 12, "type": "stack", "children": [
                {"tone": "ok", "type": "progress", "value": 0.16666666666666666},
                {"align": "center", "axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "step-1", "label": "✓", "on": true, "plugin": {"args": {"done": false, "recipe": "000000000001", "step": 1}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"grow": 1, "lines": 2, "style": "body", "tone": "muted", "type": "text", "value": "Heat the oven to 425°F and line a large tray with paper."}
                ]},
                {"title": "Next: step 2", "tone": "accent", "type": "panel", "children": [
                  {"axis": "h", "gap": 12, "type": "stack", "children": [
                    {"action_id": "step-2", "label": "2", "on": false, "plugin": {"args": {"done": true, "recipe": "000000000001", "step": 2}, "tool": "cook"}, "style": "square", "tone": "accent", "type": "action"},
                    {"axis": "v", "gap": 8, "grow": 1, "type": "stack", "children": [
                      {"size": "l", "style": "body", "type": "text", "value": "Toss the onion, zucchini and bell peppers with the olive oil and salt, and spread them in one layer.", "weight": "medium"},
                      {"style": "caption", "tone": "ok", "type": "text", "value": "1 large red onion  ·  2 zucchini  ·  2 red bell peppers  ·  3 tbsp olive oil  ·  1 tsp kosher salt"}
                    ]}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "step-3", "label": "3", "on": false, "plugin": {"args": {"done": true, "recipe": "000000000001", "step": 3}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 5, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "type": "text", "value": "Roast for 25 to 30 minutes, turning once, until the edges are brown."},
                    {"align": "center", "axis": "h", "children": [{"style": "chip", "tone": "warn", "type": "text", "value": "25–30 min"}], "gap": 6, "type": "stack"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "step-4", "label": "4", "on": false, "plugin": {"args": {"done": true, "recipe": "000000000001", "step": 4}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 5, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "type": "text", "value": "Meanwhile boil the penne until just tender, about 11 minutes, and keep a cup of its water."},
                    {"align": "center", "axis": "h", "children": [{"style": "chip", "tone": "warn", "type": "text", "value": "11 min"}], "gap": 6, "type": "stack"},
                    {"style": "caption", "tone": "ok", "type": "text", "value": "12 oz penne in all"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "step-5", "label": "5", "on": false, "plugin": {"args": {"done": true, "recipe": "000000000001", "step": 5}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 5, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "type": "text", "value": "Warm the garlic in the empty pan for 1 minute, then add the penne, the vegetables and a splash of the water."},
                    {"align": "center", "axis": "h", "children": [{"style": "chip", "tone": "warn", "type": "text", "value": "1 min"}], "gap": 6, "type": "stack"},
                    {"style": "caption", "tone": "ok", "type": "text", "value": "12 oz penne in all  ·  3 cloves garlic"}
                  ]}
                ]},
                {"axis": "h", "gap": 10, "type": "stack", "children": [
                  {"action_id": "step-6", "label": "6", "on": false, "plugin": {"args": {"done": true, "recipe": "000000000001", "step": 6}, "tool": "cook"}, "style": "square", "type": "action"},
                  {"axis": "v", "gap": 5, "grow": 1, "type": "stack", "children": [
                    {"style": "body", "type": "text", "value": "Stir in the parmesan and the juice of the lemon, and finish with basil."},
                    {"style": "caption", "tone": "ok", "type": "text", "value": "½ cup grated parmesan  ·  1 lemon"}
                  ]}
                ]},
                {"action_id": "restart", "label": "Start over", "plugin": {"args": {"recipe": "000000000001", "restart": true}, "tool": "cook"}, "tone": "muted", "type": "action"}
              ]}
            ]}
          ]},
          {"subtitle": "per serving", "title": "Nutrition", "tone": "info", "type": "panel", "children": [
            {"columns": 2, "gap": 20, "min_cell": 260, "type": "grid", "children": [
              {"align": "center", "axis": "h", "gap": 22, "type": "stack", "wrap": true, "children": [
                {"axis": "v", "gap": 2, "type": "stack", "children": [
                  {"style": "label", "type": "text", "value": "Calories"},
                  {"size": "m", "style": "mono", "tone": "accent", "type": "text", "value": "480 kcal"}
                ]},
                {"axis": "v", "gap": 2, "type": "stack", "children": [
                  {"style": "label", "type": "text", "value": "Protein"},
                  {"size": "m", "style": "mono", "tone": "ok", "type": "text", "value": "16 g"}
                ]},
                {"axis": "v", "gap": 2, "type": "stack", "children": [
                  {"style": "label", "type": "text", "value": "Carbs"},
                  {"size": "m", "style": "mono", "tone": "info", "type": "text", "value": "74 g"}
                ]},
                {"axis": "v", "gap": 2, "type": "stack", "children": [
                  {"style": "label", "type": "text", "value": "Fat"},
                  {"size": "m", "style": "mono", "tone": "warn", "type": "text", "value": "14 g"}
                ]}
              ]},
              {"pairs": [{"k": "Fiber", "v": "8 g"}, {"k": "Sugar", "v": "11 g"}, {"k": "Sodium", "v": "610 mg"}], "type": "kv"}
            ]},
            {"style": "caption", "tone": "muted", "type": "text", "value": "Figures from the page."}
          ]},
          {"title": "Notes", "tone": "muted", "type": "panel", "children": [
            {"style": "body", "type": "text", "value": "Better with more garlic than it says."}
          ]}
        ]}}
        """

    static let cook = """
        {"id": "plugin.recipes.cook.0a1b2c3d4e5f", "slot": "home", "title": "Acme Roast Vegetable Pasta", "detail": "1 of 6 done", "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"tone": "ok", "type": "progress", "value": 0.16666666666666666},
          {"title": "Step 2 of 6", "tone": "accent", "type": "panel", "children": [
            {"axis": "v", "gap": 14, "type": "stack", "children": [
              {"size": "xl", "style": "title", "type": "text", "value": "Toss the onion, zucchini and bell peppers with the olive oil and salt, and spread them in one layer.", "weight": "medium"},
              {"size": "l", "style": "body", "tone": "ok", "type": "text", "value": "1 large red onion  ·  2 zucchini  ·  2 red bell peppers  ·  3 tbsp olive oil  ·  1 tsp kosher salt"}
            ]}
          ]},
          {"lines": 2, "style": "caption", "tone": "muted", "type": "text", "value": "Then: Roast for 25 to 30 minutes, turning once, until the edges are brown."},
          {"align": "center", "axis": "h", "gap": 8, "type": "stack", "wrap": true, "children": [
            {"action_id": "done", "label": "Done, next step", "plugin": {"args": {"recipe": "000000000001", "step": 2}, "tool": "cook"}, "tone": "ok", "type": "action"},
            {"action_id": "back", "label": "Back a step", "plugin": {"args": {"done": false, "recipe": "000000000001", "step": 1}, "tool": "cook"}, "tone": "muted", "type": "action"},
            {"action_id": "whole", "label": "Whole recipe", "sheet": {"args": {"id": "000000000001"}, "view": "recipe"}, "tone": "info", "type": "action"}
          ]}
        ]}}
        """
}
