#!/usr/bin/env python3
"""Craft every recipe the modularrouters package carries, in a real crafting table.

Called by `tools/e2e.sh` with the open game's control socket. The harness's
crafting table exposes the 3x3 grid as slots 100-108 (row-major) and the result
as 200 (`ctl screen`). For each of the forty-five carried recipes this:

1. replaces the table (a fresh block entity, so a stale grid cannot leak in)
   and clears the inventory;
2. gives exactly the recipe's ingredients;
3. places them in the pattern the recipe declares (one right-click per slot);
4. asserts the result's **id and count**;
5. shift-clicks the result into the inventory and asserts it arrived;
6. asserts the grid is empty (or holds exactly the recipe's vanilla crafting
   remainder) and the recipe's distinctive ingredient was consumed.

Thirty-seven deliberately wrong patterns must leave the result empty, so the check cannot
pass on a table that crafts whatever it is handed. Exits 1 on the first
mismatch, printing the observed result.

    python3 tools/craft_check.py SOCK CTL X Y Z
"""
import json
import subprocess
import sys

# The crafting table's grid, row-major, and its result.
GRID = {
    "tl": 100, "tm": 101, "tr": 102,
    "ml": 103, "mm": 104, "mr": 105,
    "bl": 106, "bm": 107, "br": 108,
}
RESULT = 200

BLANK = "modularrouters:blank_module"
ROUTER = "modularrouters:modular_router"
PULLER = "modularrouters:puller_module_1"
PULLER2 = "modularrouters:puller_module_2"
SENDER = "modularrouters:sender_module_1"
SENDER2 = "modularrouters:sender_module_2"
BLANK_UPGRADE = "modularrouters:blank_upgrade"
SPEED_UPGRADE = "modularrouters:speed_upgrade"
STACK_UPGRADE = "modularrouters:stack_upgrade"
AUGMENT_CORE = "modularrouters:augment_core"
RANGE_UP = "modularrouters:range_up_augment"
RANGE_DOWN = "modularrouters:range_down_augment"
STACK_AUGMENT = "modularrouters:stack_augment"
REGULATOR_AUGMENT = "modularrouters:regulator_augment"
FILTER_ROUND_ROBIN_AUGMENT = "modularrouters:filter_round_robin_augment"
REDSTONE_AUGMENT = "modularrouters:redstone_augment"
MIMIC_AUGMENT = "modularrouters:mimic_augment"
PICKUP_DELAY_AUGMENT = "modularrouters:pickup_delay_augment"
FAST_PICKUP_AUGMENT = "modularrouters:fast_pickup_augment"
XP_VACUUM_AUGMENT = "modularrouters:xp_vacuum_augment"
PUSHING_AUGMENT = "modularrouters:pushing_augment"
VOID_MODULE = "modularrouters:void_module"
DROPPER_MODULE = "modularrouters:dropper_module"
VACUUM_MODULE = "modularrouters:vacuum_module"
FLINGER_MODULE = "modularrouters:flinger_module"
PLACER_MODULE = "modularrouters:placer_module"
BREAKER_MODULE = "modularrouters:breaker_module"
EXTRUDER1_MODULE = "modularrouters:extruder_module_1"
EXTRUDER2_MODULE = "modularrouters:extruder_module_2"
DETECTOR_MODULE = "modularrouters:detector_module"
DISTRIBUTOR_MODULE = "modularrouters:distributor_module"
PLAYER_MODULE = "modularrouters:player_module"
ENERGY_OUTPUT_MODULE = "modularrouters:energy_output_module"
ENERGY_DISTRIBUTOR_MODULE = "modularrouters:energy_distributor_module"
ENERGY_UPGRADE = "modularrouters:energy_upgrade"
FLUID_MODULE = "modularrouters:fluid_module"
FLUID2_MODULE = "modularrouters:fluid_module_2"
FLUID_UPGRADE = "modularrouters:fluid_upgrade"
ACTIVATOR_MODULE = "modularrouters:activator_module"
BULK_FILTER = "modularrouters:bulk_item_filter"
TAG_FILTER = "modularrouters:tag_filter"
REGEX_FILTER = "modularrouters:regex_filter"
MOD_FILTER = "modularrouters:mod_filter"
INSPECTION_FILTER = "modularrouters:inspection_filter"


def main() -> int:
    sock, ctl, x, y, z = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]

    def run(*args):
        out = subprocess.run([ctl, "--socket", sock, *args], text=True, capture_output=True)
        try:
            return json.loads(out.stdout)
        except json.JSONDecodeError:
            raise SystemExit(f"ctl {' '.join(args)}: {out.stdout}{out.stderr}")

    def wait(ticks=4):
        run("wait", str(ticks))

    def slots():
        screen = run("screen")
        if "slots" not in screen:
            raise SystemExit(f"no menu is open: {screen}")
        return screen["slots"]

    def find(item):
        for slot in slots():
            if slot.get("item") == item:
                return slot["slot"]
        raise SystemExit(f"missing ingredient {item} in the inventory")

    def result():
        stack = [s for s in slots() if s["slot"] == RESULT]
        if not stack or not stack[0].get("item"):
            return None
        return stack[0]

    def grid():
        return [s for s in slots() if 100 <= s["slot"] <= 108]

    def grid_is_empty():
        return all(not s.get("item") for s in grid())

    def count(item):
        return run("inventory").get("counts", {}).get(item, 0)

    def place(item, targets):
        # One pickup per target: a max-stack-1 ingredient cannot fill two slots
        # from one held stack, while a stack of four can.
        for target in targets:
            slot = find(item)
            run("click-slot", str(slot))
            wait(1)
            run("click-slot", str(target), "right")
            wait(1)
            run("click-slot", str(slot))
            wait(1)

    def setup(ingredients):
        try:
            run("close")
        except SystemExit:
            pass
        wait(4)
        run("setblock", x, y, z, "minecraft:air")
        run("setblock", x, y, z, "minecraft:crafting_table")
        wait(2)
        run("command", f"tp @s {float(x) - 0.5} {y} {float(z) + 0.5}")
        wait(3)
        run("command", "clear @s")
        for item, n in ingredients:
            run("give", item, str(n))
        wait(3)
        run("interact", x, y, z)
        wait(5)

    failures = []

    def check(label, ingredients, placements, want_item, want_count, consumed_item,
              remainder=None):
        setup(ingredients)
        for item, targets in placements:
            place(item, targets)
        got = result()
        print(f"  {label} -> {json.dumps(got)}")
        if not got or got.get("item") != want_item or got.get("count") != want_count:
            print(f"    grid: {json.dumps(grid())}")
            failures.append(f"{label}: expected {want_count} {want_item}, got {got}")
            return
        run("click-slot", str(RESULT), "shift")
        wait(4)
        made = count(want_item)
        if made < want_count:
            failures.append(f"{label}: the crafted stack reached the inventory as {made}")
        if remainder is None:
            if not grid_is_empty():
                failures.append(f"{label}: the grid still holds ingredients after the craft")
        else:
            # A vanilla crafting remainder (the lava bucket's bucket) stays in the
            # grid slot the ingredient came from; nothing else may.
            held = [s for s in grid() if s.get("item")]
            if len(held) != 1 or held[0].get("item") != remainder:
                failures.append(
                    f"{label}: the grid holds {json.dumps(held)}, not only one {remainder} "
                    "(the crafting remainder)")
        left = count(consumed_item)
        if left != 0:
            failures.append(f"{label}: {consumed_item} was not consumed ({left} left)")
        run("command", "clear @s")
        wait(2)

    def empty_control(label, ingredients, placements):
        setup(ingredients)
        for item, targets in placements:
            place(item, targets)
        got = result()
        print(f"  {label} -> {json.dumps(got)}")
        if got is not None:
            failures.append(f"{label}: the control crafted {got['item']} x{got['count']}")

    def every(*slots):
        return list(slots)

    # --- the recipes the package carries --------------------------------------
    check(
        "blank module: redstone over 3 paper over 3 gold nuggets, six at a time",
        [("minecraft:redstone", 1), ("minecraft:paper", 3), ("minecraft:gold_nugget", 3)],
        [
            ("minecraft:redstone", every(GRID["tm"])),
            ("minecraft:paper", every(GRID["ml"], GRID["mm"], GRID["mr"])),
            ("minecraft:gold_nugget", every(GRID["bl"], GRID["bm"], GRID["br"])),
        ],
        BLANK, 6, "minecraft:redstone",
    )
    check(
        "router: 4 iron + 4 iron bars around a blank module, four at a time",
        [
            ("minecraft:iron_ingot", 4),
            ("minecraft:iron_bars", 4),
            (BLANK, 1),
        ],
        [
            ("minecraft:iron_ingot",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:iron_bars",
             every(GRID["tm"], GRID["ml"], GRID["mr"], GRID["bm"])),
            (BLANK, every(GRID["mm"])),
        ],
        ROUTER, 4, "minecraft:iron_bars",
    )
    check(
        "puller module: a blank module and a sticky piston, shapeless",
        [(BLANK, 1), ("minecraft:sticky_piston", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:sticky_piston", every(GRID["mm"]))],
        PULLER, 1, "minecraft:sticky_piston",
    )
    check(
        "sender module: a blank module, a bow and an arrow from #minecraft:arrows",
        [(BLANK, 1), ("minecraft:bow", 1), ("minecraft:arrow", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:bow", every(GRID["mm"])),
            ("minecraft:arrow", every(GRID["br"])),
        ],
        SENDER, 1, "minecraft:bow",
    )
    # The jar ships two Sender Mk2 recipes, the shape of the Puller Mk2 pair: one
    # module from a Sender Mk1 and an ender pearl, and four at a time from four
    # Mk1s and one pearl. Both are carried.
    check(
        "sender Mk2: a sender Mk1 and an ender pearl, shapeless",
        [(SENDER, 1), ("minecraft:ender_pearl", 1)],
        [
            (SENDER, every(GRID["tl"])),
            ("minecraft:ender_pearl", every(GRID["mm"])),
        ],
        SENDER2, 1, "minecraft:ender_pearl",
    )
    check(
        "sender Mk2 x4: four sender Mk1s and an ender pearl, shapeless, four at a time",
        [(SENDER, 4), ("minecraft:ender_pearl", 1)],
        [
            (SENDER, every(GRID["tl"], GRID["tm"], GRID["ml"], GRID["mm"])),
            ("minecraft:ender_pearl", every(GRID["br"])),
        ],
        SENDER2, 4, "minecraft:ender_pearl",
    )
    check(
        "blank upgrade: 4 paper + 3 gold nuggets + a lapis, four at a time",
        [("minecraft:paper", 4), ("minecraft:gold_nugget", 3),
         ("minecraft:lapis_lazuli", 1)],
        [
            ("minecraft:paper",
             every(GRID["tl"], GRID["tm"], GRID["ml"], GRID["bm"])),
            ("minecraft:gold_nugget", every(GRID["tr"], GRID["mr"], GRID["br"])),
            ("minecraft:lapis_lazuli", every(GRID["mm"])),
        ],
        BLANK_UPGRADE, 4, "minecraft:lapis_lazuli",
    )
    check(
        "speed upgrade: redstone over gold over gunpowder, a blaze rod up the middle, three at a time",
        [
            ("minecraft:redstone", 2),
            ("minecraft:gold_ingot", 1),
            ("minecraft:gold_nugget", 2),
            (BLANK_UPGRADE, 1),
            ("minecraft:gunpowder", 2),
            ("minecraft:blaze_rod", 1),
        ],
        [
            ("minecraft:redstone", every(GRID["tl"], GRID["tr"])),
            ("minecraft:gold_ingot", every(GRID["tm"])),
            ("minecraft:gold_nugget", every(GRID["ml"], GRID["mr"])),
            (BLANK_UPGRADE, every(GRID["mm"])),
            ("minecraft:gunpowder", every(GRID["bl"], GRID["br"])),
            ("minecraft:blaze_rod", every(GRID["bm"])),
        ],
        SPEED_UPGRADE, 3, "minecraft:blaze_rod",
    )
    check(
        "stack upgrade: a blank upgrade, stone bricks and bricks, shapeless",
        [(BLANK_UPGRADE, 1), ("minecraft:stone_bricks", 1), ("minecraft:bricks", 1)],
        [
            (BLANK_UPGRADE, every(GRID["tl"])),
            ("minecraft:stone_bricks", every(GRID["mm"])),
            ("minecraft:bricks", every(GRID["br"])),
        ],
        STACK_UPGRADE, 1, "minecraft:bricks",
    )
    # The jar ships two Puller Mk2 recipes: one module from a Mk1 and an ender
    # pearl, and four at a time from four Mk1s and one pearl. Both are carried.
    check(
        "puller Mk2: a puller Mk1 and an ender pearl, shapeless",
        [(PULLER, 1), ("minecraft:ender_pearl", 1)],
        [
            (PULLER, every(GRID["tl"])),
            ("minecraft:ender_pearl", every(GRID["mm"])),
        ],
        PULLER2, 1, "minecraft:ender_pearl",
    )
    check(
        "puller Mk2 x4: four puller Mk1s and an ender pearl, shapeless, four at a time",
        [(PULLER, 4), ("minecraft:ender_pearl", 1)],
        [
            (PULLER, every(GRID["tl"], GRID["tm"], GRID["ml"], GRID["mm"])),
            ("minecraft:ender_pearl", every(GRID["br"])),
        ],
        PULLER2, 4, "minecraft:ender_pearl",
    )
    # The Range Augments and the core they are made from: the jar's two shaped
    # recipes (a quartz crown over the core, a stick below it — the two differ
    # only in which way up they are), its shapeless core, and its two shapeless
    # conversions between the up and down augments.
    check(
        "augment core: a blank module and a blank upgrade, shapeless, four at a time",
        [(BLANK, 1), (BLANK_UPGRADE, 1)],
        [(BLANK, every(GRID["tl"])), (BLANK_UPGRADE, every(GRID["mm"]))],
        AUGMENT_CORE, 4, BLANK_UPGRADE,
    )
    check(
        "range up augment: quartz around an augment core, a stick below it, four at a time",
        [
            ("minecraft:quartz", 3),
            (AUGMENT_CORE, 1),
            ("minecraft:stick", 1),
        ],
        [
            ("minecraft:quartz", every(GRID["tm"], GRID["ml"], GRID["mr"])),
            (AUGMENT_CORE, every(GRID["mm"])),
            ("minecraft:stick", every(GRID["bm"])),
        ],
        RANGE_UP, 4, AUGMENT_CORE,
    )
    check(
        "range down augment: quartz around an augment core, a stick above it, four at a time",
        [
            ("minecraft:quartz", 3),
            (AUGMENT_CORE, 1),
            ("minecraft:stick", 1),
        ],
        [
            ("minecraft:quartz", every(GRID["ml"], GRID["mr"], GRID["bm"])),
            (AUGMENT_CORE, every(GRID["mm"])),
            ("minecraft:stick", every(GRID["tm"])),
        ],
        RANGE_DOWN, 4, AUGMENT_CORE,
    )
    check(
        "range down from a range up: shapeless, one back",
        [(RANGE_UP, 1)],
        [(RANGE_UP, every(GRID["tl"]))],
        RANGE_DOWN, 1, RANGE_UP,
    )
    check(
        "range up from a range down: shapeless, one back",
        [(RANGE_DOWN, 1)],
        [(RANGE_DOWN, every(GRID["tl"]))],
        RANGE_UP, 1, RANGE_DOWN,
    )
    # The Stack Augment is the jar's one-augment recipe: an augment core and a
    # Stack Upgrade, shapeless, one at a time.
    check(
        "stack augment: an augment core and a stack upgrade, shapeless",
        [(AUGMENT_CORE, 1), (STACK_UPGRADE, 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            (STACK_UPGRADE, every(GRID["mm"])),
        ],
        STACK_AUGMENT, 1, STACK_UPGRADE,
    )
    # The Regulator Augment: the jar's shaped recipe, quartz above and below an
    # augment core with a comparator either side (`c:gems/quartz` is the quartz
    # item, as for the Range augments).
    check(
        "regulator augment: quartz above and below an augment core, a comparator either side",
        [
            ("minecraft:quartz", 2),
            ("minecraft:comparator", 2),
            (AUGMENT_CORE, 1),
        ],
        [
            ("minecraft:quartz", every(GRID["tm"], GRID["bm"])),
            ("minecraft:comparator", every(GRID["ml"], GRID["mr"])),
            (AUGMENT_CORE, every(GRID["mm"])),
        ],
        REGULATOR_AUGMENT, 1, "minecraft:comparator",
    )
    # The Filter Round Robin Augment: an augment core and a clock, shapeless
    # (the 13.2.7 jar's recipe; 13.2.8's datagen lists a second core).
    check(
        "filter round robin augment: an augment core and a clock, shapeless",
        [(AUGMENT_CORE, 1), ("minecraft:clock", 1)],
        [(AUGMENT_CORE, every(GRID["tl"])), ("minecraft:clock", every(GRID["mm"]))],
        FILTER_ROUND_ROBIN_AUGMENT, 1, "minecraft:clock",
    )
    # The Redstone Augment: the jar's shaped recipe, redstone torches above and
    # below an augment core with redstone dust either side (`c:dusts/redstone`
    # is the redstone item, as the other augments' tags are their items).
    check(
        "redstone augment: redstone torches above and below an augment core, redstone dust either side",
        [
            ("minecraft:redstone_torch", 2),
            ("minecraft:redstone", 2),
            (AUGMENT_CORE, 1),
        ],
        [
            ("minecraft:redstone_torch", every(GRID["tm"], GRID["bm"])),
            ("minecraft:redstone", every(GRID["ml"], GRID["mr"])),
            (AUGMENT_CORE, every(GRID["mm"])),
        ],
        REDSTONE_AUGMENT, 1, "minecraft:redstone_torch",
    )
    empty_control(
        "redstone augment with a stick where the augment core goes",
        [
            ("minecraft:redstone_torch", 2),
            ("minecraft:redstone", 2),
            ("minecraft:stick", 1),
        ],
        [
            ("minecraft:redstone_torch", every(GRID["tm"], GRID["bm"])),
            ("minecraft:redstone", every(GRID["ml"], GRID["mr"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    # The Mimic Augment: the jar's shapeless recipe, an augment core with
    # obsidian, redstone dust and glowstone dust (`c:obsidians`,
    # `c:dusts/redstone` and `c:dusts/glowstone` are the vanilla items, as the
    # other augments' common tags are).
    check(
        "mimic augment: an augment core, obsidian, redstone and glowstone dust, shapeless",
        [
            (AUGMENT_CORE, 1),
            ("minecraft:obsidian", 1),
            ("minecraft:redstone", 1),
            ("minecraft:glowstone_dust", 1),
        ],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:obsidian", every(GRID["tm"])),
            ("minecraft:redstone", every(GRID["ml"])),
            ("minecraft:glowstone_dust", every(GRID["mm"])),
        ],
        MIMIC_AUGMENT, 1, "minecraft:obsidian",
    )
    empty_control(
        "mimic augment with a stick where the obsidian goes",
        [
            (AUGMENT_CORE, 1),
            ("minecraft:stick", 1),
            ("minecraft:redstone", 1),
            ("minecraft:glowstone_dust", 1),
        ],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["tm"])),
            ("minecraft:redstone", every(GRID["ml"])),
            ("minecraft:glowstone_dust", every(GRID["mm"])),
        ],
    )
    # The Pickup Delay Augment: the 13.2.7 jar's shapeless recipe, an augment
    # core with a slime ball (`c:slimeballs` is the slime ball, as the other
    # augments' common tags are their vanilla items).
    check(
        "pickup delay augment: an augment core and a slime ball, shapeless",
        [(AUGMENT_CORE, 1), ("minecraft:slime_ball", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:slime_ball", every(GRID["mm"])),
        ],
        PICKUP_DELAY_AUGMENT, 1, AUGMENT_CORE,
    )
    empty_control(
        "pickup delay augment with a stick where the slime ball goes",
        [(AUGMENT_CORE, 1), ("minecraft:stick", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    # The Fast Pickup Augment: the 13.2.7 jar's shapeless recipe, an augment
    # core with a fishing rod.
    check(
        "fast pickup augment: an augment core and a fishing rod, shapeless",
        [(AUGMENT_CORE, 1), ("minecraft:fishing_rod", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:fishing_rod", every(GRID["mm"])),
        ],
        FAST_PICKUP_AUGMENT, 1, AUGMENT_CORE,
    )
    empty_control(
        "fast pickup augment with a stick where the fishing rod goes",
        [(AUGMENT_CORE, 1), ("minecraft:stick", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    # The XP Vacuum Augment: the 13.2.7 jar's shapeless recipe, an augment core
    # with soul sand.
    check(
        "xp vacuum augment: an augment core and soul sand, shapeless",
        [(AUGMENT_CORE, 1), ("minecraft:soul_sand", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:soul_sand", every(GRID["mm"])),
        ],
        XP_VACUUM_AUGMENT, 1, AUGMENT_CORE,
    )
    empty_control(
        "xp vacuum augment with a stick where the soul sand goes",
        [(AUGMENT_CORE, 1), ("minecraft:stick", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    # The Pushing Augment: the 13.2.7 jar's shaped recipe, a piston either side
    # of an augment core.
    check(
        "pushing augment: pistons either side of an augment core, shaped",
        [(AUGMENT_CORE, 1), ("minecraft:piston", 2)],
        [
            ("minecraft:piston", every(GRID["tl"], GRID["tr"])),
            (AUGMENT_CORE, every(GRID["tm"])),
        ],
        PUSHING_AUGMENT, 1, AUGMENT_CORE,
    )
    empty_control(
        "pushing augment with a stick where the augment core goes",
        [("minecraft:piston", 2), ("minecraft:stick", 1)],
        [
            ("minecraft:piston", every(GRID["tl"], GRID["tr"])),
            ("minecraft:stick", every(GRID["tm"])),
        ],
    )
    # The Void Module is the jar's one shapeless recipe whose ingredient leaves a
    # bucket behind: a blank module and a lava bucket. The bucket is the vanilla
    # crafting remainder, so the grid holds it after the craft and nothing else.
    check(
        "void module: a blank module and a lava bucket, shapeless",
        [(BLANK, 1), ("minecraft:lava_bucket", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:lava_bucket", every(GRID["mm"]))],
        VOID_MODULE, 1, "minecraft:lava_bucket", remainder="minecraft:bucket",
    )
    # The Dropper Module: the jar's shapeless recipe from a blank module and a
    # vanilla dropper.
    check(
        "dropper module: a blank module and a dropper, shapeless",
        [(BLANK, 1), ("minecraft:dropper", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:dropper", every(GRID["mm"]))],
        DROPPER_MODULE, 1, "minecraft:dropper",
    )
    # The Vacuum Module: the jar's shapeless recipe from a blank module, a hopper
    # and an ender eye.
    check(
        "vacuum module: a blank module, a hopper and an ender eye, shapeless",
        [(BLANK, 1), ("minecraft:hopper", 1), ("minecraft:ender_eye", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:hopper", every(GRID["mm"])),
            ("minecraft:ender_eye", every(GRID["br"])),
        ],
        VACUUM_MODULE, 1, "minecraft:ender_eye",
    )
    # The Flinger Module: the jar's shapeless recipe from a dropper module and
    # gunpowder — the one recipe whose ingredient is this mod's own item.
    check(
        "flinger module: a dropper module and gunpowder, shapeless",
        [(DROPPER_MODULE, 1), ("minecraft:gunpowder", 1)],
        [
            (DROPPER_MODULE, every(GRID["tl"])),
            ("minecraft:gunpowder", every(GRID["mm"])),
        ],
        FLINGER_MODULE, 1, "minecraft:gunpowder",
    )
    # The Placer Module: the jar's shapeless recipe from a blank module, a
    # vanilla dispenser and dirt.
    check(
        "placer module: a blank module, a dispenser and dirt, shapeless",
        [(BLANK, 1), ("minecraft:dispenser", 1), ("minecraft:dirt", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:dispenser", every(GRID["mm"])),
            ("minecraft:dirt", every(GRID["br"])),
        ],
        PLACER_MODULE, 1, "minecraft:dispenser",
    )
    # The Breaker Module is the jar's special shapeless recipe: a blank module
    # plus an undamaged pickaxe (upstream `ItemTags.PICKAXES`), which the recipe
    # also saves into the module's pickaxe slot. Horizon has no pickaxe tag and a
    # declarative recipe cannot copy its grid ingredient, so this port uses one
    # pickaxe id and the `pickaxe` command stands in for the component transfer.
    check(
        "breaker module: a blank module and an iron pickaxe, shapeless",
        [(BLANK, 1), ("minecraft:iron_pickaxe", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:iron_pickaxe", every(GRID["mm"])),
        ],
        BREAKER_MODULE, 1, "minecraft:iron_pickaxe",
    )
    # The Extruder Mk1 is `PickaxeModuleRecipe.ExtruderModule1Recipe`: a blank
    # module, a placer module and a breaker module, shapeless. Upstream's special
    # serializer copies the Breaker's pickaxe into the Extruder; here the
    # `pickaxe` command stands in for that component transfer (phase Y).
    check(
        "extruder Mk1: a blank module, a placer and a breaker, shapeless",
        [(BLANK, 1), (PLACER_MODULE, 1), (BREAKER_MODULE, 1)],
        [
            (BLANK, every(GRID["tl"])),
            (PLACER_MODULE, every(GRID["mm"])),
            (BREAKER_MODULE, every(GRID["br"])),
        ],
        EXTRUDER1_MODULE, 1, BREAKER_MODULE,
    )
    # The Detector Module: a blank module and a comparator, shapeless (the
    # jar's own recipe). Its emission is phase Z's business, not the table's.
    check(
        "detector module: a blank module and a comparator, shapeless",
        [(BLANK, 1), ("minecraft:comparator", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:comparator", every(GRID["mm"])),
        ],
        DETECTOR_MODULE, 1, "minecraft:comparator",
    )
    # The Extruder Mk2: a blank module and a chest, shapeless (the jar's
    # `c:chests/wooden` is the vanilla chest here, gap 10 as elsewhere).
    check(
        "extruder Mk2: a blank module and a chest, shapeless",
        [(BLANK, 1), ("minecraft:chest", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:chest", every(GRID["mm"])),
        ],
        EXTRUDER2_MODULE, 1, "minecraft:chest",
    )
    # The Distributor Module: the jar's shaped recipe — a blank module flanked
    # by two Sender Mk2s with a third sender above the blank (" S "/"SMS").
    check(
        "distributor module: a blank module and three sender Mk2s, shaped",
        [(BLANK, 1), (SENDER2, 3)],
        [
            (SENDER2, every(GRID["tm"], GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
        ],
        DISTRIBUTOR_MODULE, 1, SENDER2,
    )
    # The Player Module: the jar's shaped recipe (" H "/"SZP"/" C ") with
    # sender_module_2 standing for the blocked sender_module_3 (recorded
    # deviation, notes slice 22).
    check(
        "player module: helmet, sender Mk2, skull, puller Mk2, chestplate, shaped",
        [
            ("minecraft:diamond_helmet", 1),
            (SENDER2, 1),
            ("minecraft:wither_skeleton_skull", 1),
            (PULLER2, 1),
            ("minecraft:diamond_chestplate", 1),
        ],
        [
            ("minecraft:diamond_helmet", every(GRID["tm"])),
            (SENDER2, every(GRID["ml"])),
            ("minecraft:wither_skeleton_skull", every(GRID["mm"])),
            (PULLER2, every(GRID["mr"])),
            ("minecraft:diamond_chestplate", every(GRID["bm"])),
        ],
        PLAYER_MODULE, 1, SENDER2,
    )
    # The Energy Output Module: the jar's shaped recipe (" R "/"GBG"/" Q ")
    # with the jar's c: tags standing as their vanilla items (gold ingot,
    # quartz, redstone block) — the port's recorded tag rule.
    check(
        "energy output module: redstone block, gold, blank module, quartz, shaped",
        [
            ("minecraft:redstone_block", 1),
            ("minecraft:gold_ingot", 2),
            (BLANK, 1),
            ("minecraft:quartz", 1),
        ],
        [
            ("minecraft:redstone_block", every(GRID["tm"])),
            ("minecraft:gold_ingot", every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
            ("minecraft:quartz", every(GRID["bm"])),
        ],
        ENERGY_OUTPUT_MODULE, 1, "minecraft:gold_ingot",
    )
    # The Energy Upgrade: the jar's shaped recipe ("QRQ"/" B "/"QGQ").
    check(
        "energy upgrade: quartz, redstone block, blank upgrade, gold, shaped",
        [
            ("minecraft:quartz", 4),
            ("minecraft:redstone_block", 1),
            (BLANK_UPGRADE, 1),
            ("minecraft:gold_ingot", 1),
        ],
        [
            ("minecraft:quartz",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:redstone_block", every(GRID["tm"])),
            (BLANK_UPGRADE, every(GRID["mm"])),
            ("minecraft:gold_ingot", every(GRID["bm"])),
        ],
        ENERGY_UPGRADE, 1, "minecraft:redstone_block",
    )

    # The Fluid Module Mk1: the jar's shaped recipe (" C "/"GMG") with the
    # jar's c:glass_blocks tag standing as minecraft:glass (the port's
    # recorded tag rule).
    check(
        "fluid module: cauldron, glass, blank module, shaped",
        [
            ("minecraft:cauldron", 1),
            ("minecraft:glass", 2),
            (BLANK, 1),
        ],
        [
            ("minecraft:cauldron", every(GRID["tm"])),
            ("minecraft:glass", every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
        ],
        FLUID_MODULE, 1, "minecraft:cauldron",
    )
    # The Fluid Transfer Upgrade: the jar's shaped recipe (" U "/"GBG"), x3.
    check(
        "fluid upgrade: bucket, glass, blank upgrade, shaped",
        [
            ("minecraft:bucket", 1),
            ("minecraft:glass", 2),
            (BLANK_UPGRADE, 1),
        ],
        [
            ("minecraft:bucket", every(GRID["tm"])),
            ("minecraft:glass", every(GRID["ml"], GRID["mr"])),
            (BLANK_UPGRADE, every(GRID["mm"])),
        ],
        FLUID_UPGRADE, 3, "minecraft:bucket",
    )
    # The Energy Distributor Module: the jar's shapeless recipe — an Energy
    # Output Module and a Distributor Module.
    check(
        "energy distributor module: an energy output module and a distributor module, shapeless",
        [
            (ENERGY_OUTPUT_MODULE, 1),
            (DISTRIBUTOR_MODULE, 1),
        ],
        [
            (ENERGY_OUTPUT_MODULE, every(GRID["tl"])),
            (DISTRIBUTOR_MODULE, every(GRID["mm"])),
        ],
        ENERGY_DISTRIBUTOR_MODULE, 1, DISTRIBUTOR_MODULE,
    )
    # The Fluid Module Mk2: the jar's two shapeless recipes — a Fluid Module
    # Mk1 and a prismarine shard (one, or four Mk1s for four).
    check(
        "fluid module Mk2: a fluid module Mk1 and a prismarine shard, shapeless",
        [
            (FLUID_MODULE, 1),
            ("minecraft:prismarine_shard", 1),
        ],
        [
            (FLUID_MODULE, every(GRID["tl"])),
            ("minecraft:prismarine_shard", every(GRID["mm"])),
        ],
        FLUID2_MODULE, 1, FLUID_MODULE,
    )
    check(
        "fluid module Mk2 x4: four fluid module Mk1s and a prismarine shard, shapeless, four at a time",
        [
            (FLUID_MODULE, 4),
            ("minecraft:prismarine_shard", 1),
        ],
        [
            (FLUID_MODULE, every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:prismarine_shard", every(GRID["mm"])),
        ],
        FLUID2_MODULE, 4, FLUID_MODULE,
    )
    # The Activator Module: the jar's shaped recipe — redstone, lever,
    # redstone over dispenser, blank module, dispenser over redstone,
    # quartz, redstone (`c:gems/quartz` carried as minecraft:quartz,
    # `c:dusts/redstone` as minecraft:redstone).
    check(
        "activator module: redstone and lever over dispensers and a blank module over redstone and quartz, shaped",
        [
            ("minecraft:redstone", 4),
            ("minecraft:lever", 1),
            ("minecraft:dispenser", 2),
            (BLANK, 1),
            ("minecraft:quartz", 1),
        ],
        [
            ("minecraft:redstone",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:lever", every(GRID["tm"])),
            ("minecraft:dispenser", every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
            ("minecraft:quartz", every(GRID["bm"])),
        ],
        ACTIVATOR_MODULE, 1, "minecraft:redstone",
    )

    # --- controls: a wrong ingredient leaves the result empty ----------------
    empty_control(
        "router with sticks where the iron bars go",
        [
            ("minecraft:iron_ingot", 4),
            ("minecraft:stick", 4),
            (BLANK, 1),
        ],
        [
            ("minecraft:iron_ingot",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:stick",
             every(GRID["tm"], GRID["ml"], GRID["mr"], GRID["bm"])),
            (BLANK, every(GRID["mm"])),
        ],
    )
    empty_control(
        "activator module with a stick where the lever goes",
        [
            ("minecraft:redstone", 4),
            ("minecraft:stick", 1),
            ("minecraft:dispenser", 2),
            (BLANK, 1),
            ("minecraft:quartz", 1),
        ],
        [
            ("minecraft:redstone",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:stick", every(GRID["tm"])),
            ("minecraft:dispenser", every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
            ("minecraft:quartz", every(GRID["bm"])),
        ],
    )
    empty_control(
        "sender module with a stick where the arrow goes",
        [(BLANK, 1), ("minecraft:bow", 1), ("minecraft:stick", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:bow", every(GRID["mm"])),
            ("minecraft:stick", every(GRID["br"])),
        ],
    )
    empty_control(
        "blank upgrade with a stick where the lapis goes",
        [("minecraft:paper", 4), ("minecraft:gold_nugget", 3), ("minecraft:stick", 1)],
        [
            ("minecraft:paper",
             every(GRID["tl"], GRID["tm"], GRID["ml"], GRID["bm"])),
            ("minecraft:gold_nugget", every(GRID["tr"], GRID["mr"], GRID["br"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "speed upgrade with paper where the blank upgrade goes",
        [
            ("minecraft:redstone", 2),
            ("minecraft:gold_ingot", 1),
            ("minecraft:gold_nugget", 2),
            ("minecraft:paper", 1),
            ("minecraft:gunpowder", 2),
            ("minecraft:blaze_rod", 1),
        ],
        [
            ("minecraft:redstone", every(GRID["tl"], GRID["tr"])),
            ("minecraft:gold_ingot", every(GRID["tm"])),
            ("minecraft:gold_nugget", every(GRID["ml"], GRID["mr"])),
            ("minecraft:paper", every(GRID["mm"])),
            ("minecraft:gunpowder", every(GRID["bl"], GRID["br"])),
            ("minecraft:blaze_rod", every(GRID["bm"])),
        ],
    )
    empty_control(
        "stack upgrade with paper where the blank upgrade goes",
        [("minecraft:paper", 1), ("minecraft:stone_bricks", 1), ("minecraft:bricks", 1)],
        [
            ("minecraft:paper", every(GRID["tl"])),
            ("minecraft:stone_bricks", every(GRID["mm"])),
            ("minecraft:bricks", every(GRID["br"])),
        ],
    )
    empty_control(
        "puller Mk2 with a stick where the ender pearl goes",
        [(PULLER, 1), ("minecraft:stick", 1)],
        [
            (PULLER, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "sender Mk2 with a stick where the ender pearl goes",
        [(SENDER, 1), ("minecraft:stick", 1)],
        [
            (SENDER, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "range up augment with a stick where the augment core goes",
        [
            ("minecraft:quartz", 3),
            ("minecraft:stick", 2),
        ],
        [
            ("minecraft:quartz", every(GRID["tm"], GRID["ml"], GRID["mr"])),
            ("minecraft:stick", every(GRID["mm"], GRID["bm"])),
        ],
    )
    empty_control(
        "range up from a stick, not from a range down augment",
        [("minecraft:stick", 1)],
        [("minecraft:stick", every(GRID["tl"]))],
    )
    empty_control(
        "stack augment with a stick where the stack upgrade goes",
        [(AUGMENT_CORE, 1), ("minecraft:stick", 1)],
        [
            (AUGMENT_CORE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "regulator augment with a stick where a comparator goes",
        [
            ("minecraft:quartz", 2),
            ("minecraft:comparator", 1),
            ("minecraft:stick", 1),
            (AUGMENT_CORE, 1),
        ],
        [
            ("minecraft:quartz", every(GRID["tm"], GRID["bm"])),
            ("minecraft:comparator", every(GRID["ml"])),
            ("minecraft:stick", every(GRID["mr"])),
            (AUGMENT_CORE, every(GRID["mm"])),
        ],
    )
    empty_control(
        "void module with a stick where the lava bucket goes",
        [(BLANK, 1), ("minecraft:stick", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:stick", every(GRID["mm"]))],
    )
    empty_control(
        "dropper module with a stick where the dropper goes",
        [(BLANK, 1), ("minecraft:stick", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:stick", every(GRID["mm"]))],
    )
    empty_control(
        "flinger module with a stick where the gunpowder goes",
        [(DROPPER_MODULE, 1), ("minecraft:stick", 1)],
        [(DROPPER_MODULE, every(GRID["tl"])), ("minecraft:stick", every(GRID["mm"]))],
    )
    empty_control(
        "placer module with a stick where the dispenser goes",
        [(BLANK, 1), ("minecraft:dirt", 1), ("minecraft:stick", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
            ("minecraft:dirt", every(GRID["br"])),
        ],
    )
    empty_control(
        "breaker module with a stick where the iron pickaxe goes",
        [(BLANK, 1), ("minecraft:stick", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:stick", every(GRID["mm"]))],
    )
    empty_control(
        "extruder Mk1 with a stick where the breaker goes",
        [(BLANK, 1), (PLACER_MODULE, 1), ("minecraft:stick", 1)],
        [
            (BLANK, every(GRID["tl"])),
            (PLACER_MODULE, every(GRID["mm"])),
            ("minecraft:stick", every(GRID["br"])),
        ],
    )
    empty_control(
        "detector module with a stick where the comparator goes",
        [(BLANK, 1), ("minecraft:stick", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:stick", every(GRID["mm"]))],
    )
    empty_control(
        "extruder Mk2 with a stick where the chest goes",
        [(BLANK, 1), ("minecraft:stick", 1)],
        [(BLANK, every(GRID["tl"])), ("minecraft:stick", every(GRID["mm"]))],
    )
    empty_control(
        "distributor module with a stick where the top sender goes",
        [(BLANK, 1), (SENDER2, 2), ("minecraft:stick", 1)],
        [
            (SENDER2, every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
            ("minecraft:stick", every(GRID["tm"])),
        ],
    )
    empty_control(
        "player module with a stick where the skull goes",
        [
            ("minecraft:diamond_helmet", 1),
            (SENDER2, 1),
            ("minecraft:stick", 1),
            (PULLER2, 1),
            ("minecraft:diamond_chestplate", 1),
        ],
        [
            ("minecraft:diamond_helmet", every(GRID["tm"])),
            (SENDER2, every(GRID["ml"])),
            ("minecraft:stick", every(GRID["mm"])),
            (PULLER2, every(GRID["mr"])),
            ("minecraft:diamond_chestplate", every(GRID["bm"])),
        ],
    )
    empty_control(
        "energy output module with a stick where the redstone block goes",
        [
            ("minecraft:stick", 1),
            ("minecraft:gold_ingot", 2),
            (BLANK, 1),
            ("minecraft:quartz", 1),
        ],
        [
            ("minecraft:stick", every(GRID["tm"])),
            ("minecraft:gold_ingot", every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
            ("minecraft:quartz", every(GRID["bm"])),
        ],
    )
    empty_control(
        "energy upgrade with a stick where the blank upgrade goes",
        [
            ("minecraft:quartz", 4),
            ("minecraft:redstone_block", 1),
            ("minecraft:stick", 1),
            ("minecraft:gold_ingot", 1),
        ],
        [
            ("minecraft:quartz",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:redstone_block", every(GRID["tm"])),
            ("minecraft:stick", every(GRID["mm"])),
            ("minecraft:gold_ingot", every(GRID["bm"])),
        ],
    )
    empty_control(
        "fluid module with a stick where the cauldron goes",
        [
            ("minecraft:stick", 1),
            ("minecraft:glass", 2),
            (BLANK, 1),
        ],
        [
            ("minecraft:stick", every(GRID["tm"])),
            ("minecraft:glass", every(GRID["ml"], GRID["mr"])),
            (BLANK, every(GRID["mm"])),
        ],
    )
    empty_control(
        "fluid upgrade with a stick where the bucket goes",
        [
            ("minecraft:stick", 1),
            ("minecraft:glass", 2),
            (BLANK_UPGRADE, 1),
        ],
        [
            ("minecraft:stick", every(GRID["tm"])),
            ("minecraft:glass", every(GRID["ml"], GRID["mr"])),
            (BLANK_UPGRADE, every(GRID["mm"])),
        ],
    )
    empty_control(
        "energy distributor module with a stick where the distributor goes",
        [(ENERGY_OUTPUT_MODULE, 1), ("minecraft:stick", 1)],
        [
            (ENERGY_OUTPUT_MODULE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "vacuum module with a stick where the ender eye goes",
        [(BLANK, 1), ("minecraft:hopper", 1), ("minecraft:stick", 1)],
        [
            (BLANK, every(GRID["tl"])),
            ("minecraft:hopper", every(GRID["mm"])),
            ("minecraft:stick", every(GRID["br"])),
        ],
    )
    empty_control(
        "fluid module Mk2 with a stick where the prismarine shard goes",
        [(FLUID_MODULE, 1), ("minecraft:stick", 1)],
        [
            (FLUID_MODULE, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "fluid module Mk2 x4 with sticks where the fluid modules go",
        [("minecraft:stick", 4), ("minecraft:prismarine_shard", 1)],
        [
            ("minecraft:stick",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:prismarine_shard", every(GRID["mm"])),
        ],
    )
    # The smart filters: the Bulk Item Filter is the base the other four are
    # made from, so it is the one that unblocks the Regex and Mod Filter
    # recipes the previous slice had to leave uncraftable.
    check(
        "bulk item filter: iron and glass around two blank modules, a diamond between them",
        [
            ("minecraft:iron_ingot", 4),
            ("minecraft:glass", 2),
            (BLANK, 2),
            ("minecraft:diamond", 1),
        ],
        [
            ("minecraft:iron_ingot",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:glass", every(GRID["tm"], GRID["bm"])),
            (BLANK, every(GRID["ml"], GRID["mr"])),
            ("minecraft:diamond", every(GRID["mm"])),
        ],
        BULK_FILTER, 1, "minecraft:diamond",
    )
    check(
        "tag filter: a bulk item filter, paper and black dye, shapeless",
        [(BULK_FILTER, 1), ("minecraft:paper", 1), ("minecraft:black_dye", 1)],
        [
            (BULK_FILTER, every(GRID["tl"])),
            ("minecraft:paper", every(GRID["mm"])),
            ("minecraft:black_dye", every(GRID["br"])),
        ],
        TAG_FILTER, 1, "minecraft:paper",
    )
    check(
        "regex filter: a bulk item filter and a comparator, shapeless",
        [(BULK_FILTER, 1), ("minecraft:comparator", 1)],
        [
            (BULK_FILTER, every(GRID["tl"])),
            ("minecraft:comparator", every(GRID["mm"])),
        ],
        REGEX_FILTER, 1, "minecraft:comparator",
    )
    check(
        "mod filter: a bulk item filter, a repeater and a redstone torch, shapeless",
        [(BULK_FILTER, 1), ("minecraft:repeater", 1), ("minecraft:redstone_torch", 1)],
        [
            (BULK_FILTER, every(GRID["tl"])),
            ("minecraft:repeater", every(GRID["mm"])),
            ("minecraft:redstone_torch", every(GRID["br"])),
        ],
        MOD_FILTER, 1, "minecraft:repeater",
    )
    # The Inspection Filter: the 13.2.7 jar's shaped recipe ("EBE"/" P ") -
    # spider eyes either side of a bulk item filter, paper below the filter.
    check(
        "inspection filter: spider eyes around a bulk item filter over paper, shaped",
        [
            ("minecraft:spider_eye", 2),
            (BULK_FILTER, 1),
            ("minecraft:paper", 1),
        ],
        [
            ("minecraft:spider_eye", every(GRID["tl"], GRID["tr"])),
            (BULK_FILTER, every(GRID["tm"])),
            ("minecraft:paper", every(GRID["mm"])),
        ],
        INSPECTION_FILTER, 1, BULK_FILTER,
    )
    empty_control(
        "bulk item filter with a stick where the diamond goes",
        [
            ("minecraft:iron_ingot", 4),
            ("minecraft:glass", 2),
            (BLANK, 2),
            ("minecraft:stick", 1),
        ],
        [
            ("minecraft:iron_ingot",
             every(GRID["tl"], GRID["tr"], GRID["bl"], GRID["br"])),
            ("minecraft:glass", every(GRID["tm"], GRID["bm"])),
            (BLANK, every(GRID["ml"], GRID["mr"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "tag filter with a stick where the black dye goes",
        [(BULK_FILTER, 1), ("minecraft:paper", 1), ("minecraft:stick", 1)],
        [
            (BULK_FILTER, every(GRID["tl"])),
            ("minecraft:paper", every(GRID["mm"])),
            ("minecraft:stick", every(GRID["br"])),
        ],
    )
    empty_control(
        "regex filter with a stick where the comparator goes",
        [(BULK_FILTER, 1), ("minecraft:stick", 1)],
        [
            (BULK_FILTER, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
        ],
    )
    empty_control(
        "mod filter with a stick where the repeater goes",
        [(BULK_FILTER, 1), ("minecraft:stick", 1), ("minecraft:redstone_torch", 1)],
        [
            (BULK_FILTER, every(GRID["tl"])),
            ("minecraft:stick", every(GRID["mm"])),
            ("minecraft:redstone_torch", every(GRID["br"])),
        ],
    )
    empty_control(
        "inspection filter with a stick where the spider eyes go",
        [
            ("minecraft:stick", 2),
            (BULK_FILTER, 1),
            ("minecraft:paper", 1),
        ],
        [
            ("minecraft:stick", every(GRID["tl"], GRID["tr"])),
            (BULK_FILTER, every(GRID["tm"])),
            ("minecraft:paper", every(GRID["mm"])),
        ],
    )

    if failures:
        for line in failures:
            print(f"  FAIL {line}", file=sys.stderr)
        return 1
    print("  forty-five carried recipes craft their declared id and count, the grid empties,")
    print("  each distinctive ingredient is consumed, and thirty-seven wrong-ingredient controls craft nothing")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
