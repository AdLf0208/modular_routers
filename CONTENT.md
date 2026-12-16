# Modular Routers — carried content

The package root **is** the mod root since 0.2.0: `horizon-mod.toml` + `assets/` + `data/`
beside `src/`, and `modularrouters.hmod` is the one built artifact. This file lists what
the `assets/` and `data/` trees carry and where each family comes from.

Every file comes from the ATM10 jar
`modular-routers-13.2.7+mc1.21.1.jar`
(sha256 `3bb8ff7096c87920ecda1bc9d81a3ca5df6e7830b9dcfe1836be4e205ea02049`, kept at
`ports/_shared/licence-cache/`), carried in the 0.1.0 slice and kept byte-identical
since, except where a row below says otherwise. No asset or model is invented; the
26.3 dialect rewrites are the ones `horizon/docs/modpacks.md` documents (recipe
ingredients as bare strings, loot `condition` singular) and they are proved in game by
`tools/e2e.sh` phases J1/J3/J4.

## assets/modularrouters (123 files)

| Path | What |
|---|---|
| `blockstates/modular_router.json`, `blockstates/template_frame.json` | the router's `active`/`facing`/`can_emit` states and the template frame |
| `models/block/*.json` (4) | router off/on, template frame |
| `models/item/*.json` (34) | the router item and one per module/upgrade/augment the port runs |
| `items/*.json` (35) | the 26.3 item-model definitions, one per carried item |
| `textures/block/*.png` (9) | router faces (front/front_active with its `.mcmeta` animation), top/bottom/side/back, template frame |
| `textures/item/**` (38) | module/upgrade/augment layers and one per carried module |
| `lang/en_us.json` | the carried names, patched per slice: one `item.modularrouters.<id>` line for each item the port runs |

## data (88 files)

| Path | What |
|---|---|
| `modularrouters/horizon/block/*.json` (2) | the router (from the jar's properties) and the template frame |
| `modularrouters/horizon/item/*.json` (32) | one per item the port runs; the template is the vanilla item with the same stack and use shape |
| `modularrouters/horizon/creative_tab/modularrouters.json` | upstream's one tab, listing every item the port carries |
| `modularrouters/recipe/*.json` (35) | the carried crafting recipes, in the 26.3 dialect (J4) |
| `modularrouters/loot_table/blocks/modular_router.json` | the router's drop with its saved components, in the 26.3 `condition` form |
| `modularrouters/tags/item/*.json` (5) | `modules`, `upgrades`, `augments`, `activator_blacklist`, `player_module_blacklist` |
| `minecraft/tags/block/*.json` (2) | `mineable/pickaxe` and `needs_iron_tool` for the router |

## 0.2.28 (the Creative Module) added

| Path | What |
|---|---|
| `assets/modularrouters/items/creative_module.json` | item-model definition |
| `assets/modularrouters/models/item/creative_module.json` | from the jar: `item/generated`, layers 0/1 + `creative_module` |
| `assets/modularrouters/textures/item/module/creative_module.png` | from the jar, byte-identical (2,952 B) |
| `data/modularrouters/horizon/item/creative_module.json` | `{"template": "minecraft:paper"}` (the module base item) |
| `data/modularrouters/tags/item/modules.json` | the id joins the tag the jar's own lists (an install needs it) |
| `data/modularrouters/horizon/creative_tab/modularrouters.json` | the id joins the tab |
| `assets/modularrouters/lang/en_us.json` | `item.modularrouters.creative_module: Creative Module` |

**No recipe**: the jar ships none for `creative_module` (it is a creative-tab item upstream
too), so the port carries none rather than inventing one.
