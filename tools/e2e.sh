#!/usr/bin/env bash
# In-game check for Modular Routers slice 1: one router moving items between two
# chests with a Puller Mk1 and a Sender Mk1.
#
# The End arena (stone floor at y=99, everything at y=100): an empty level keeps
# ambient item entities out of the container counts.
#
#  A  router (0,100,0) facing north, source chest at (0,100,-1) with 6 stone,
#     target chest at (0,100,5):
#       module 0 = puller dir=front (north)  -> takes from the source chest
#       module 1 = sender dir=back  (south)  -> pushes into the target chest
#     One item per operation, one operation a second: the target grows by
#     exactly 1 at a time (a per-tick mover would empty the chest at once).
#  B  control: the same two chests with a router that has only the puller. Items
#     leave the source into the router's buffer, and the "target" chest stays
#     empty: the sender is what moves items into an inventory.
#  C  control: puller + sender, but the puller's filter is a whitelist for
#     minecraft:dirt while the chest holds stone: nothing moves at all.
#  D  control: puller + sender into a chest behind a stone block: the scan stops
#     at the block, so the chest stays empty.
#  E  the router's `active` state follows the work: active=true while phase A
#     moves items, active=false on the idle router of phase C.
#  F  right-clicking a router with a module installs it (upstream's GUI path,
#     which this slice replaces with a click + `/modularrouters` fallback).
#  G  a placed router faces the opposite of its placer (real placement, not a
#     setblock), and one package carries the code and the content.
#  H  the modules and the buffer survive a relaunch.
#  J  the thirty-eight carried recipes craft in a real crafting table (id, count, grid
#     emptied (or the recipe's vanilla bucket remainder), the distinctive ingredient
#     consumed; sixteen wrong-ingredient controls craft nothing), every carried item is
#     give-able and an unknown id is refused, the router's loot table drops it when
#     broken (with a vanilla block as the harness's differential), and no carried
#     recipe or loot table is in the 1.21.1 dialect the 26.3 parser rejects.
#  K  a module id this port does not implement is *registered*: through the
#     harness pack (minecraft:stick added to modularrouters:modules) it installs
#     by command and by right-click, is read back by `/modularrouters info`,
#     keeps its settings, survives a save and relaunch, and is removed; the
#     blank module and dirt (not in the tag) are still refused; and a foreign id
#     written straight into the block entity's Modules list survives the
#     read/rewrite an install performs.
#  L  the Speed and Stack upgrades and the router's five upgrade slots: the three
#     items are give-able, a right-click installs a Stack upgrade (2 items per
#     operation, sampled against an un-upgraded router beside it) and a Speed
#     upgrade (20 -> 18 -> 12 ticks, with a tick-exact delivery window that the
#     12-tick router wins), `/modularrouters upgrade … remove` hands one back, a
#     fifth slot full of Speed upgrades clamps to the 2-tick floor and refuses a
#     sixth, an upgrade item the tag names but this build does not run is
#     refused, and the upgrades survive a relaunch.
#  M  the Puller Mk2: the jar's *targeted* ranged puller. Sneak-right-clicking a
#     chest with the module in hand selects it (the target rides the item's
#     component into the router's save), and a router then pulls one item per
#     operation from ten blocks away — while an unselected Mk2, a Mk2 whose target
#     is thirteen blocks out (past puller2BaseRange 12) and a Mk1 at the same
#     distance all stay empty. The target survives a relaunch.
#  N  the Range Augments, which are *module* augments: four slots on a module,
#     one block of reach each, up to hardMax − base (twelve for the Mk2, eight for
#     the Sender Mk1) and down to base − 1. A Mk2 whose chest is fourteen blocks
#     out moves nothing at range=12 and exactly one item per operation once four
#     Range Up augments (installed by sneak right-click) take it to 16; a Mk2
#     reaching a chest twelve blocks out stops the moment one Range Down augment
#     takes it to 11; a Sender Mk1's twelve-block scan begins working at 16 with
#     eight Range Up augments; a Range augment is refused on a module that is not
#     ranged; and a saved list is cut to the four slots and the module's limit
#     (fifteen in one slot read as twelve, 24 blocks). The augments survive a
#     relaunch.
#  O  the Stack Augment, the one augment whose number is not a range: it
#     *overrides* the count the router's Stack Upgrades give it
#     (`CompiledModule.getItemsPerTick` = `n > 0 ? min(1 << n, 64) : router`). A
#     Mk1 whose router has one Stack Upgrade (`2 item(s) every 20 ticks`) and whose
#     module holds two Stack Augments moves exactly **4** per operation — not 8,
#     which is what a multiplying augment would move — while the identical module
#     with no upgrade moves 4 as well and the plain Mk1 beside them moves 1. Six
#     augments in one slot (its limit; a seventh is refused) read `items=64` and
#     fill the one-slot buffer with a whole stack in one operation. A module with
#     no Stack augment keeps the readout line it always had.
#  P  the Regulator Augment: `CompiledModule.getRegulationAmount` is the module's
#     saved amount only while the augment is installed, and `findItemToPull`
#     refuses an operation that would drop the source below it. A Mk1 pulling from
#     a chest of twelve stone, with the augment and `/modularrouters regulate …
#     3`, moves nine into its buffer and leaves exactly three in the chest; the
#     identical rig with no augment empties the chest into its buffer (twelve), the
#     regulate command is refused on a module without the augment, and a chest of
#     exactly three is never touched. Each module starts pointed at air so the
#     amount is saved before its first operation.
#  Q  the Void Module (`CompiledVoidModule`): it works on the router's own buffer,
#     not a block, so its direction is irrelevant. Eight stone written into the
#     buffer are destroyed (8 -> 0); the same module with a Regulator Augment and
#     an amount of 3 stops at three (8 -> 3); a Sender Mk1 with no target beside it
#     keeps all eight (the differential); and a Void whose whitelist omits stone
#     touches nothing (8 -> 8). An empty buffer is no operation. Its recipe crafts in
#     a real table and leaves the lava bucket's bucket as the vanilla remainder.
#  R  the Sender Mk2 (`CompiledSenderModule2`): a *targeted* ranged sender. Its
#     container is selected with a sneak right-click (the target rides the item's
#     component into the router's save) and it reaches sender2BaseRange **24**
#     blocks, 48 with Range Augments — no scan, no line of sight. Eight stone in a
#     router's buffer go into the selected chest ten blocks out (chest 8, buffer 0);
#     an identical Mk2 with no target keeps all eight although its chest sits ten
#     blocks along its facing (the differential); and a target **25** blocks out
#     moves nothing at range 24 but exactly one item per operation once one Range Up
#     augment takes it to 25. Both jar recipes craft in a real table.
#  S  a Sender's Regulator Augment is its **target's** floor, not its source's: a
#     Mk1 sending into a chest of six with an amount of ten adds exactly four and
#     stops (chest 10, buffer 4), the identical Mk1 with no augment empties all
#     eight into it (14/0, the differential), a chest already holding the amount
#     takes nothing (10/8, the boundary), and a Sender Mk2 with the same amount and
#     a selected chest does the same (10/4).
#  T  the Dropper Module (`CompiledDropperModule`): it throws the filtered buffer
#     stack into the block in the module's direction — `min(itemsPerTick,
#     count − regulationAmount)` of it, at the target block's middle 0.2 blocks
#     back toward the router, with no velocity — and the buffer keeps the saved
#     amount. Eight stone written into a dropper's buffer end up as eight stone on
#     the floor of the block north of it (buffer 0); a Void Module beside it
#     destroys its eight and puts nothing on the ground (the differential); a
#     dropper whose whitelist names dirt throws nothing (8 / 0); and a dropper
#     with a Regulator Augment at 3 keeps three and throws five (3 / 5). Its recipe
#     crafts in a real table.
#  U  the Vacuum Module (`CompiledVacuumModule`): it fills the router's buffer from
#     the **dropped items** in a box six blocks in every direction around it
#     (`dir=none` centres the box on the router; a direction centres it `range + 1`
#     blocks out), one operation moving `itemsPerTick` of them, and the buffer's own
#     item (not the first acceptable entity) decides what it collects. Eight stone
#     summoned in the reach are in the buffer with none left on the ground; the same
#     rig with a whitelist naming dirt collects none of the eight; an identical
#     vacuum **one block past** the reach collects none; a vacuum whose buffer
#     already holds eight dirt collects none of the stone; and a vacuum with a
#     Regulator Augment at 3 stops at three and leaves five, and a vacuum whose
#     buffer is already **full** takes nothing from 64 stone in its reach (the
#     operation must then read no entity at all — review, 2026-11-23). Its recipe
#     crafts in a real table.
#
 #  V  the Flinger Module (`CompiledFlingerModule`): the Dropper Module with a
#     velocity. `FlingerModule` ranges speed 0–20, pitch −90–90 and yaw −60–60;
#     `FlingerSettings.validate` resets all three when one is outside. The
#     velocity is `cos(yaw)·cos(pitch), sin(pitch), −sin(yaw)·cos(pitch)` scaled
#     by the speed, with a horizontal direction's own quadrant as the base yaw
#     and ±90 base pitch for up/down. Eight stone in a flinger's buffer,
#     `dir=front` on an east-facing router, speed 1: they land as eight stone in a
#     column **past the adjacent block**, buffer 0; the identical flinger at
#     speed 0 leaves them in the **adjacent** block exactly as a dropper does
#     (the speed differential); an `dir=up` flinger throws them **above** the
#     router with none east; a `pitch 90` throw on a horizontal direction puts
#     them straight up and back into the adjacent block, none in the far column;
#     a `yaw 60` throw lands them **north** of the row; and a flinger whose
#     whitelist names dirt throws none (the filter). Its recipe crafts in a real
#     table.
#
#  W  the Placer Module (`CompiledPlacerModule` + `BlockUtil.tryPlaceAsBlock`): the
#     module is directional, so its target is the block beside the router in its
#     absolute facing (`dir=none` has no target at all); it checks the regulator
#     floor, `peekBuffer`s **one** item, tests the filter, places the item's block
#     form into a replaceable state and only then extracts one. Eight stone in a
#     placer's buffer with `dir=front` on a north-facing router become **one** stone
#     block at `(x,100,-1)` and the buffer keeps seven — the occupied block refuses
#     every later operation, one item went per placement, and nothing is taken from
#     an occupied destination (a pre-filled target leaves all eight); `dir=none`
#     places nothing; a stick (no block form) places nothing; a whitelist naming
#     dirt places nothing; the Stack Augment is **refused** on the module and still
#     one item goes per placement; `dir=up` places above the router with none north;
#     and a Regulator Augment at 3 refuses a buffer of exactly three and places one
#     of four, leaving the floor. Its recipe crafts in a real table.
#  Z  the Detector Module: it manipulates no items; while the router's buffer
#     holds an item its filter accepts it emits its saved redstone level
#     (default 15, weak) from the router block in its direction. A lamp on the
#     output face lights, a wire pair reads exactly 15 then 14, a dirt
#     whitelist and an empty buffer stay dark (the differentials), and a
#     strong 7 conducts through a stone block to the exact power 7 beyond it.
#     Its recipe crafts in a real table.
#  AK the smart filters - a filter entry that is an item with its own saved
#     entries and its own matcher (`Filter.createMatcher`): a void module whose
#     filter holds a Regex Filter entry matching (stone|dirt) empties a buffer of
#     eight dirt; the identical rig with a plain stone entry keeps all eight (the
#     differential); a regex naming minecraft:dirt keeps them too (upstream
#     matches only the registry path after the colon); a Mod Filter entry for
#     minecraft empties eight stone while one for modularrouters keeps them; the
#     saved entries read back from /modularrouters info; both filter items are
#     give-able.
#  AR the XP Vacuum Augment (`CompiledVacuumModule.handleXpMode`): a Vacuum Module
#     with it absorbs experience orbs instead of items, turning every whole 7
#     points (the average Bottle o' Enchanting) into a Bottle o' Enchanting and
#     keeping the remainder beside the module. An 8-point orb makes exactly one
#     bottle in the augmented vacuum while the identical plain vacuum's buffer
#     stays empty and its orb stays in the world (the differential); a 7-point orb
#     after it makes a second bottle at once, which a lost remainder could not; the
#     augment is refused by a Puller and limited to one on the Vacuum.
#
#  AT the router's own redstone mode (`ModularRouterBlockEntity.redstoneBehaviour`,
#     the router screen's redstone button): it gates the WHOLE operation tick,
#     separate from a module's Redstone Augment. A router in HIGH mode with a
#     plain puller pulls nothing with no signal beside it and one item per
#     operation once a redstone block is placed; the identical router in ALWAYS
#     pulls in both states (the differential), and the module-level redstone
#     form of the command still refuses a module without its augment.
#
#  AU the router's FE buffer honours that same redstone mode
#     (`RouterEnergyBuffer.receiveEnergy`/`extractEnergy`: return 0 unless
#     `shouldRun(getRedstonePower() > 0, false)`), through the energy capability
#     and outside the operation tick: a HIGH router with an Energy Upgrade,
#     beside an Energy Output sender, keeps 0 FE with no signal while its
#     sender keeps its seeded 6000; the identical ALWAYS router takes the 6000
#     (the differential); once a redstone block is placed beside the HIGH one
#     it takes the next 6000 too, and a named SELFTEST inverts the powered take.
#
#  AV the Fluid Module in the world (`CompiledFluidModule.tryPickupFluid`/
#     `tryPourOutFluid`): at a target with no fluid handler it acts as a bucket
#     through the pin's `LevelRef::pickup_fluid`/`place_fluid`. A water source
#     in front of an empty-tank module becomes air and the tank reads a bucket;
#     the identical module with a full tank leaves the source and its tank (the
#     differential). A seeded tank pours its bucket into an air cell
#     (`minecraft:water[level=0]`, tank empty) while an empty tank leaves it air
#     (the second differential); a named SELFTEST inverts the pour.
#
#  AW the Fluid Module's settings (`FluidModuleSettings`): `regulateAbsolute`
#     decides whether a Regulator Augment's amount is compared in mB or as a
#     percentage of the regulated tank's capacity, and `forceEmpty` lets a
#     world pour skip its target check. The regulation rigs pull from another
#     router's own tank (a cauldron gives whole thirds and cannot hold the mB
#     boundary): a 10 mB source drains under the absolute mode but stays (1 %)
#     under the default; a 3 mB source is the inclusive stop; a 100 mB source
#     drains under the percentage mode. A forced pour replaces a short_grass
#     cell that the flagless twin leaves alone, a forced pour at stone places
#     nothing and loses no fluid, and a named SELFTEST inverts the absolute pull.
#
#  AX the Sender's scan through non-solid blocks (`CompiledSenderModule1.isPassable`
#     = `!blockHasSolidSide(...) || !state.isSolidRender(...)`): a chest behind
#     glass, behind a torch and behind water each receive the sender's stone,
#     while the identical sender behind a stone wall moves nothing (the
#     differential), and a named SELFTEST inverts the delivery.
#
# The harness pack is the only data this script adds to the game: a world data
# pack, not part of the package (see `harness_pack`).
#
# The leg launches `--offscreen` (not `--headless`): `click-slot`, which phase J
# needs, requires a renderer.
#
# How it is launched (the SDK format, 2026-11-18): a native mod is compiled into
# the client by the launcher, so this script takes
#   GAME=<launcher-built horizon-client carrying modularrouters>
# and launches it with **no `--dev-mod`**: the content (`assets/`, `data/`) is
# inside the same package as the code. `CONTROL_GAME=<an unmodded client of the
# same build>` is the negative control — both ids must be unknown there, so the
# block, the items and the transfer demonstrably come from this package. Without
# it the control is skipped and the log says so.
#
# Phase K's foreign module id comes from a **world data pack** the script writes
# into the save (`<world>/datapacks/mr-harness`): a content mod cannot write
# `data/modularrouters/…` (a mod owns only its own namespace, plus `minecraft`/`c`
# tags), but a world pack's `tags/` files are merged over the resource root by
# `content_overlay`, so its `modularrouters:modules` file reaches the tag table.
#
# The leg runs on a launcher-built game (`gh-slice.sh prepare (hosted) <mod>` exports
# one); every slice from 0.2.3 on records its own `e2e-launcher-<version>.log`
# under `ports/_shared/evidence/modularrouters-e2e/`.
#
# SELFTEST=1 flips phase A's assertion (the target must still be empty), so the
# scenario must FAIL; that proves the check can fail.
#
# Every mod command is typed with `ctl chat "/cmd"` because `ctl command` runs
# the console path and bypasses the mod's command hook.
set -euo pipefail
export LC_ALL=C
# A command that dies under `set -e` (a ctl timeout after its retries, a jq on an
# empty reply) used to end the leg with no FAIL line at all (run 49734883468);
# name the command and its status before exiting.
trap 'code=$?; echo "FAIL: harness command failed (exit $code): $BASH_COMMAND" >&2; exit $code' ERR

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
# Scratch goes wherever the launcher leg points (`E2E_TMP`, set by
# ports/tools/launcher-game.sh): `/tmp` here is a 7.5 GB tmpfs that has been full,
# and a world save written there fails for the wrong reason.
TMP=${E2E_TMP:-/tmp/opencode}
CTL=${CTL:-$CLONE/ports/_shared/bin/horizon-7ec3f5b/horizon-ctl}
GAME=${GAME:-}
CONTROL_GAME=${CONTROL_GAME:-}
HMOD=${HMOD:-$PORT/modularrouters.hmod}
[ -f "$HMOD" ] || { echo "missing delivered modularrouters.hmod package: $HMOD (build it first: cargo horizon-mod build)" >&2; exit 1; }
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
SOCK=${SOCK:-$TMP/modularrouters-e2e.sock}
SELFTEST=${SELFTEST:-0}
# ONLY=Y runs just the new family after the arena: a focused red/green proof
# that does not spend minutes in the fifteen older phases. The full leg (no
# ONLY) still runs every phase for the strict evidence record.
ONLY=${ONLY:-}
KEEP=${KEEP:-0}
WORLD=ModularRoutersE2E
CONTROL_WORLD=ModularRoutersControl
ROUTER=modularrouters:modular_router
BLANK=modularrouters:blank_module
PULLER=modularrouters:puller_module_1
PULLER2=modularrouters:puller_module_2
SENDER=modularrouters:sender_module_1
SENDER2=modularrouters:sender_module_2
BLANK_UPGRADE=modularrouters:blank_upgrade
SPEED_UPGRADE=modularrouters:speed_upgrade
STACK_UPGRADE=modularrouters:stack_upgrade
AUGMENT_CORE=modularrouters:augment_core
RANGE_UP=modularrouters:range_up_augment
RANGE_DOWN=modularrouters:range_down_augment
STACK_AUGMENT=modularrouters:stack_augment
REGULATOR_AUGMENT=modularrouters:regulator_augment
FILTER_ROUND_ROBIN_AUGMENT=modularrouters:filter_round_robin_augment
REDSTONE_AUGMENT=modularrouters:redstone_augment
MIMIC_AUGMENT=modularrouters:mimic_augment
PICKUP_DELAY_AUGMENT=modularrouters:pickup_delay_augment
FAST_PICKUP_AUGMENT=modularrouters:fast_pickup_augment
XP_VACUUM_AUGMENT=modularrouters:xp_vacuum_augment
PUSHING_AUGMENT=modularrouters:pushing_augment
VOID=modularrouters:void_module
DROPPER=modularrouters:dropper_module
VACUUM=modularrouters:vacuum_module
FLINGER=modularrouters:flinger_module
PLACER=modularrouters:placer_module
BREAKER=modularrouters:breaker_module
EXTRUDER1=modularrouters:extruder_module_1
EXTRUDER2=modularrouters:extruder_module_2
DETECTOR=modularrouters:detector_module
DISTRIBUTOR=modularrouters:distributor_module
PLAYER=modularrouters:player_module
ENERGY_OUTPUT=modularrouters:energy_output_module
ENERGY_DISTRIBUTOR=modularrouters:energy_distributor_module
ENERGY_UPGRADE=modularrouters:energy_upgrade
FLUID_MODULE=modularrouters:fluid_module
FLUID2_MODULE=modularrouters:fluid_module_2
FLUID_UPGRADE=modularrouters:fluid_upgrade
ACTIVATOR_MODULE=modularrouters:activator_module
CREATIVE_MODULE=modularrouters:creative_module
REGEX_FILTER=modularrouters:regex_filter
MOD_FILTER=modularrouters:mod_filter
BULK_FILTER=modularrouters:bulk_item_filter
TAG_FILTER=modularrouters:tag_filter
INSPECTION_FILTER=modularrouters:inspection_filter

[ -x "$CTL" ] || { echo "missing horizon-ctl: $CTL" >&2; exit 1; }
[ -n "$GAME" ] || {
    echo "missing GAME: point it at a launcher-built horizon-client that carries modularrouters" >&2
    echo "  horizon-launcher native-build $PORT --instance <i> --trust-native-code" >&2
    exit 1
}
[ -x "$GAME" ] || { echo "missing horizon-client: $GAME" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }

SCRATCH=$(mktemp -d "$TMP/modularrouters-home.XXXXXX")
export HORIZON_HOME=$SCRATCH/game
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$(dirname "$SOCK")" "$XDG_CONFIG_HOME"
rm -f "$SOCK"

# Hosted timing (runs 49645013179, 49648706280): on the llvmpipe runner a ctl
# call can fail outright under load (a socket timeout), and under set -e a
# plain call then kills the leg silently, mid-phase, with no FAIL line — see
# cf. the slots-less timeout replies count() already handles. Retry a failed
# call up to twelve times (run 49714437678 exhausted six at the M2 teleport);
# `interact` is single-shot (a reply lost after
# a registered click must not click a second time — the call sites' own retry
# loops own that decision), and `launch` is not retried into a second game.
ctl() {
    if [ "$1" = interact ] || [ "$1" = launch ]; then
        "$CTL" --socket "$SOCK" "$@"
        return $?
    fi
    # The game stalls for tens of seconds under llvmpipe load; 12 tries gave
    # up on a live game (runs 49734883468 and 49799213039 both died here with
    # no name for the command). 30 tries is ~1.5 min of retries, and every
    # failed try is echoed so the log names the command and its error.
    local try=0 out
    while true; do
        if out=$("$CTL" --socket "$SOCK" "$@" 2>&1); then
            printf '%s\n' "$out"
            return 0
        fi
        try=$(( try + 1 ))
        echo "  ctl retry $try failed (${out:0:160}): $*" >&2
        [ "$try" -ge 30 ] && return 1
        sleep 3
    done
}
# Hosted timing (runs 49618106732 O, 49659907259 N3): a click can miss on a
# slow frame after a teleport/look, and the first click of a loop can land
# while the second misses. Re-aim and click again (three tries) before the
# caller's assertion runs; a registered click returns true at once, so this
# never double-clicks a success.
interact_retry() { # interact_retry X Y Z FACE
    local try
    for try in 1 2 3; do
        if ctl interact "$1" "$2" "$3" "$4" >/dev/null; then return 0; fi
        # A click that opened a screen (a lost sneak, a slow first frame)
        # leaves every later interact hitting the screen instead of the
        # block (run 49679531146 N3: one augment installed, then misses).
        # These clicks all target the world, so close anything open, re-aim,
        # and click again. (Closing before the first try instead correlated
        # with second-click misses in loops, run 49687536835 O1; the screen
        # is echoed here so the next miss names its state.)
        echo "  interact_retry miss try=$try at $1,$2,$3 $4 (screen: $(ctl screen 2>/dev/null | jq -r '.screen // "unknown"'))"
        ctl close >/dev/null 2>&1 || true
        ctl wait 10 >/dev/null || true
        ctl look-at-block "$1" "$2" "$3" "$4" >/dev/null || true
        ctl wait 3 >/dev/null || true
    done
    return 1
}
say() { ctl chat "/$1" >/dev/null; }
fail() {
    echo "FAIL: $*" >&2
    ctl logs --lines 80 >&2 || true
    # The startup log is where the server says why a recipe did not load; a run
    # that fails keeps it beside the transcript.
    cp "$HORIZON_HOME/logs/latest.log" \
       "$CLONE/ports/_shared/evidence/modularrouters-e2e/game-latest.log" 2>/dev/null || true
    exit 1
}

# The full state of a block in the End (`modularrouters:modular_router[...]`).
state() {
    # A timed-out ctl reply (empty output under hosted load) reads "unknown"
    # here and fails the caller's assertion cleanly, instead of killing the
    # leg in jq/pipefail with no FAIL line (run 49657407855).
    local s
    s=$(ctl block "$1" "$2" "$3" | jq -r '.state // .block // "unknown"' 2>/dev/null) || s=""
    if [ -n "$s" ]; then echo "${s%%$'\n'*}"; else echo "unknown"; fi
}
# count X Y Z ITEM: how many of ITEM the container at X,Y,Z holds.
count() {
    # `(.slots // [])`: a ctl reply that carries no slots (a timeout under
    # load answers without them) reads as zero here and fails the caller's
    # assertion cleanly, instead of dying in jq with no FAIL line. An empty
    # reply (no output at all) likewise reads zero (run 49657407855).
    local n
    n=$(ctl container "$1" "$2" "$3" \
        | jq -r --arg i "$4" '[((.slots // [])[]) | select(.item == $i) | .count] | add // 0' 2>/dev/null) || n=""
    n="${n%%$'\n'*}"
    case "$n" in ''|*[!0-9-]*) n=0 ;; esac
    # Hosted timing (runs 49683822090 M4, 49712753637 M5): a timed-out reply
    # reads as a false zero and fails an exact-count assert on a chest that
    # never changed, twice in a row when the game stalls. Re-read on zero,
    # spaced by waits so the game catches up; a legitimately empty container
    # costs the extra reads.
    local try=0 n2
    while [ "$n" = 0 ] && [ "$try" -lt 3 ]; do
        try=$(( try + 1 ))
        ctl wait 5 >/dev/null || true
        n2=$(ctl container "$1" "$2" "$3" \
            | jq -r --arg i "$4" '[((.slots // [])[]) | select(.item == $i) | .count] | add // 0' 2>/dev/null) || n2=""
        n2="${n2%%$'\n'*}"
        case "$n2" in ''|*[!0-9-]*) ;; *) n="$n2" ;; esac
    done
    echo "$n"
}

cleanup() {
    local status=$?
    ctl quit >/dev/null 2>&1 || true
    sleep 1
    if [ "$KEEP" = 1 ]; then
        echo "kept scratch: $SCRATCH" >&2
    else
        rm -rf "$SCRATCH" 2>/dev/null || true
    fi
    # Last line of every run: `check-e2e-logs.py` reads it as the verdict.
    echo "EXIT:$status"
}
trap cleanup EXIT

# Quit for a relaunch: first move the player far away so the rig chunks
# unload (an unload saves its chunk), save, then quit and wait out the flush.
# Hosted timing (runs 49722843865 M6, 49724780937 H, 49729277643 M6,
# 49733035476 H, 49789305908 M6): routers read back absent/air after relaunch
# because the new process loaded a world whose chunk writes from the old
# process had not landed. `/save-all` exists at this pin and waits for the
# chunks to be written (`profiles.rs`: "every save waits for the chunks to be
# written"), so it is called before the quit; the sleep stays for the process
# flush.
save_and_quit() {
    ctl tp 490.5 100 3.5 >/dev/null || true
    ctl wait 100 >/dev/null || true
    # A save is ASYNCHRONOUS at this pin: the command answers at once and the
    # chunks are written after the guest turn ends. `quit` is deliberately
    # allowed while that save is pending (control.rs), so a short wait could
    # quit mid-save and the next launch opened a half-flushed world: phase H
    # then read the router at 0,100,0 absent (runs 49811708055, 49824385500,
    # twice more on 2026-12-16). A save is also REFUSED while an entity pass
    # holds its lease ("entity pass is lifted", autosave.rs), and that refusal
    # is a CHAT ERROR (`commands.save.failed` from `save_all`'s
    # `entity_save_admitted` check), NOT the "Horizon: /save-all:" log line an
    # earlier refusal count looked for (that line exists only when `save_game`
    # itself errors) - so that count broke on the first attempt and quit over
    # an unsaved world (runs 49879708546, 49887764419 read a stale arena after
    # their relaunch). Retry until a save actually lands, with the world's
    # region files as the ground truth: a save that lands writes them, a
    # refused one writes nothing (any .mca write after the marker proves the
    # full save ran - it writes every dirty chunk, this arena's included),
    # and the quit's own closing save is best-effort afterwards.
    local log="$HORIZON_HOME/logs/latest.log"
    local world_dir="$SCRATCH/saves/$WORLD"
    [ -d "$world_dir" ] || fail "no world directory at $world_dir (a relaunch would start a fresh world)"
    local marker="$SCRATCH/.save-marker" saved=0 i
    touch "$marker"
    # `ctl save` is the pin's own save command (horizon-ctl "save the world");
    # the chat literal `/save-all` does not exist at this pin - the game
    # answers "Unknown or incomplete command" for every attempt (run
    # 50074152710), so the loop below never triggered a save and only an
    # incidental autosave could satisfy it.
    for i in $(seq 1 30); do
        ctl save >/dev/null || true
        ctl wait 20 >/dev/null || true
        if [ -n "$(find "$world_dir" -name '*.mca' -newer "$marker" 2>/dev/null | head -1)" ]; then
            saved=1
            break
        fi
    done
    rm -f "$marker"
    if [ "$saved" != 1 ]; then
        echo "  note: ctl save wrote no region file in 30 attempts; game log tail:" >&2
        tail -n 30 "$log" >&2 2>/dev/null || true
        fail "the world did not save; a relaunch would read a stale world"
    fi
    ctl wait 5 >/dev/null || true
    ctl quit >/dev/null
    # The socket is unlinked by the control server's own Drop, which can run
    # before the world's final flush; the process is the honest signal. Wait
    # for the exported game binary to be gone so the next launch cannot open
    # the region files while the old process still writes them. Match the
    # binary's own name, not the exported path: a process that outlives this
    # wait makes the next launch read the previous on-disk world state (the
    # arena absent after phase H, runs 49867236380, 49875160059, 49879708546),
    # and a relaunch into a live world is never the right answer.
    for i in $(seq 1 600); do
        pgrep -f "horizon-client" >/dev/null 2>&1 || break
        [ "$i" = 1 ] && echo "  waiting for the previous game process to exit" >&2
        sleep 1
    done
    if pgrep -f "horizon-client" >/dev/null 2>&1; then
        echo "  survivors after quit: $(pgrep -af horizon-client | head -3)" >&2
        fail "the previous game process did not exit within 600 s; a relaunch would read its stale world"
    fi
    sleep 2
}

launch() { # launch [WORLD]
    local world=${1:-${WORLD_NAME:-$WORLD}}
    rm -f "$SOCK"
    cd "$SCRATCH"
    local game=${LAUNCH_GAME:-$GAME}
    echo "  launch: $(basename "$game"), no --dev-mod: the package carries its content" >&2
    "$CTL" --socket "$SOCK" launch \
        --game "$game" --world "$world" --seed 20261105 --creative --offscreen --wait \
        --resources "$RES" >/dev/null
    ctl wait-ready 120 >/dev/null
    ctl wait 40
    # The End's dragon can slay the player during the long dwell phases even in
    # creative (run 49785014888: slain by the Ender Dragon in the middle of the
    # J1 crafting loop, after the arena's one kill missed it), and stray endermen
    # spawn forever. The harness asserts item logistics, not combat, so the
    # player is kept unkillable from every launch on.
    ctl command "gamemode creative @s" >/dev/null
    ctl command "effect give @s minecraft:resistance 999999 255 true" >/dev/null
    # A relaunch restores the player from playerdata; when that write has not
    # landed the player is back at the Overworld spawn while the arena save is
    # intact, and every info at a rig coordinate then answers "No Modular Router"
    # in the wrong dimension (phase H, runs 49811708055, 49824385500,
    # 49831663371). Every phase works in the End arena, so put the player there
    # explicitly and say where the relaunch had left them.
    local was
    was=$(ctl state 2>/dev/null | jq -r '.dimension // "unknown"' 2>/dev/null || true)
    ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
    [ "$was" = "minecraft:the_end" ] \
        || echo "  note: the relaunch left the player in ${was:-unknown}; teleported back to the End arena" >&2
    # Persistence diagnostic: read the arena centre BEFORE this launch's dragon
    # kill places the egg on the exit portal, so a stale/fresh world (air or the
    # egg) is told apart from a current one (the router) in the same line below.
    local pre
    pre=$(state 0 100 0 2>/dev/null || echo unknown)
    # The fight's egg lands on the exit-portal column (0, top, 0) and, when a
    # relaunched world's saved fight state is stale, it replaces whatever the
    # arena put there (run 49933479384: the router at 0,100,0 came back an egg
    # and phase H failed). Stage a copy of that one block (clone carries the
    # block entity) at a position no arena phase ever uses, and put it back if
    # the egg took its place. The pre-read above is a diagnostic only: it reads
    # air while the chunk is still unloaded, so it must not decide the restore.
    ctl command "execute in minecraft:the_end run clone 0 100 0 0 100 0 2 200 0" || true
    ctl command "execute in minecraft:the_end run kill @e[type=minecraft:ender_dragon]" >/dev/null
    # A ctl block read is the client's view and can trail the server by a tick or
    # two: read straight after the kill still saw the router (run 49944006828),
    # so the egg was never restored. Wait for the read to catch up.
    local tries=0
    while [ "$(state 0 100 0)" != minecraft:dragon_egg ] && [ "$tries" -lt 6 ]; do
        ctl wait 5 >/dev/null
        tries=$(( tries + 1 ))
    done
    if [ "$(state 0 100 0)" = minecraft:dragon_egg ]; then
        echo "  note: the kill's dragon egg landed on the arena centre (0,100,0); restoring the block" >&2
        ctl command "execute in minecraft:the_end run clone 2 200 0 2 200 0 0 100 0"
    fi
    ctl command "execute in minecraft:the_end run setblock 2 200 0 minecraft:air replace" >/dev/null 2>&1 || true
    # The arena floor at 0,99,0 is stone only if the saved chunk came back; the
    # router beside it tells a lost chunk from a lost block entity when a
    # relaunch phase reads absent, and `pre` says what the world held before
    # this launch touched it.
    echo "  post-launch: block 0,99,0 $(state 0 99 0), 0,100,0 $(state 0 100 0) (before the kill: $pre), player $(ctl state 2>/dev/null | jq -r '.dimension + " " + (.position|tostring)' 2>/dev/null)" >&2
}

# A stone floor at y=99 in the End with clear air above, the player on it.
arena() {
    # Stand in the middle of the whole floor first: the rigs now reach x=200, and a
    # `/fill` whose chunk is not loaded is refused while `ctl command` still answers
    # ok — a silent missing floor that then looks like a module defect (it cost one
    # run on 2026-11-23). The far edge is proved loaded before anything is filled.
    ctl command "execute in minecraft:the_end run tp @s 100.5 100 3.5"
    local loaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 196 99 0 | jq -r '.loaded // false')" = true ] \
            && [ "$(ctl block 0 99 0 | jq -r '.loaded // false')" = true ]; then
            loaded=true
            break
        fi
    done
    [ "$loaded" = true ] || fail "the End arena chunks never loaded"
    ctl command "execute in minecraft:the_end run fill -12 99 -20 48 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill -12 100 -20 48 108 16 minecraft:air"
    # The Range Augment rigs stand east of the main arena: same floor, air above,
    # so a sender's scan runs twelve blocks north over nothing but air. The Stack
    # Augment rigs stand east of those, on the same floor, and the Void Module rigs
    # east of those.
    ctl command "execute in minecraft:the_end run fill 49 99 -20 84 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 49 100 -20 84 108 16 minecraft:air"
    # The Dropper Module rigs stand east of those, and a dropped item needs a floor
    # to land on: the same floor and clear air, two chunks further out.
    ctl command "execute in minecraft:the_end run fill 85 99 -20 100 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 85 100 -20 100 108 16 minecraft:air"
    # The Vacuum Module rigs stand east of those and eight blocks apart, because the
    # module sweeps a box six blocks in every direction around the router: closer
    # rigs would collect each other's dropped items.
    ctl command "execute in minecraft:the_end run fill 101 99 -20 140 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 101 100 -20 140 108 16 minecraft:air"
    # The Flinger Module rigs stand east again, eight blocks apart: a fling at the
    # top of the speed range flies, so the rigs and their landing lanes must not
    # overlap. Same floor, clear air above.
    ctl command "execute in minecraft:the_end run fill 141 99 -20 200 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 141 100 -20 200 108 16 minecraft:air"
    # The Placer Module rigs stand east again, three blocks apart: each places a
    # block into the air block north of it, so no two rigs share a column. The
    # same floor and clear air, and the far chunk is proved loaded before the fill
    # because a refused fill is silent.
    ctl command "execute in minecraft:the_end run tp @s 220.5 100 3.5"
    local ploaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 232 99 0 | jq -r '.loaded // false')" = true ]; then
            ploaded=true
            break
        fi
    done
    [ "$ploaded" = true ] || fail "the placer rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 201 99 -20 240 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 201 100 -20 240 108 16 minecraft:air"
    local ptries=0
    while [ "$(state 236 99 0)" != "minecraft:stone" ] && [ "$ptries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 201 99 -20 240 99 16 minecraft:stone"
        ctl wait 5
        ptries=$(( ptries + 1 ))
    done
    # A refused fill is silent, so the far floor is asserted (and retried) here: a
    # missing block is a harness fault, never a module's.
    local tries=0
    while [ "$(state 196 99 0)" != "minecraft:stone" ] && [ "$tries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 141 99 -20 200 99 16 minecraft:stone"
        ctl wait 5
        tries=$(( tries + 1 ))
    done
    # The Breaker Module rigs stand east again, three blocks apart: each breaks a
    # block in the air column north of it, so no two rigs share a column. Their far
    # chunk is proved loaded before the fill because a refused fill is silent.
    ctl command "execute in minecraft:the_end run tp @s 260.5 100 3.5"
    local bloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 272 99 0 | jq -r '.loaded // false')" = true ]; then
            bloaded=true
            break
        fi
    done
    [ "$bloaded" = true ] || fail "the breaker rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 241 99 -20 280 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 241 100 -20 280 108 16 minecraft:air"
    local btries=0
    while [ "$(state 268 99 0)" != "minecraft:stone" ] && [ "$btries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 241 99 -20 280 99 16 minecraft:stone"
        ctl wait 5
        btries=$(( btries + 1 ))
    done
    # The Extruder Mk1 rigs stand east again, three blocks apart: each puts one
    # buffered block into the air column north of it, so no two arms share a
    # column. Their far chunk is proved loaded before the fill (a refused /fill
    # is silent even though `ctl command` answers ok).
    ctl command "execute in minecraft:the_end run tp @s 300.5 100 3.5"
    local eloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 310 99 0 | jq -r '.loaded // false')" = true ]; then
            eloaded=true
            break
        fi
    done
    [ "$eloaded" = true ] || fail "the extruder rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 281 99 -20 320 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 281 100 -20 320 108 16 minecraft:air"
    local etries=0
    while [ "$(state 300 99 0)" != "minecraft:stone" ] && [ "$etries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 281 99 -20 320 99 16 minecraft:stone"
        ctl wait 5
        etries=$(( etries + 1 ))
    done
    # The Detector Module rigs stand east again, three blocks apart: each emits
    # toward the block north of it, so no two rigs share a column. Their far
    # chunk is proved loaded before the fill (a refused /fill is silent even
    # though `ctl command` answers ok).
    ctl command "execute in minecraft:the_end run tp @s 330.5 100 3.5"
    local zloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 340 99 0 | jq -r '.loaded // false')" = true ]; then
            zloaded=true
            break
        fi
    done
    [ "$zloaded" = true ] || fail "the detector rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 321 99 -20 344 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 321 100 -20 344 108 16 minecraft:air"
    local ztries=0
    while [ "$(state 330 99 0)" != "minecraft:stone" ] && [ "$ztries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 321 99 -20 344 99 16 minecraft:stone"
        ctl wait 5
        ztries=$(( ztries + 1 ))
    done
    # The Extruder Mk2 rigs stand east again, three blocks apart: each puts
    # camouflaged frames into the air column north of it, so no two arms
    # share a column. Their far chunk is proved loaded before the fill (a
    # refused /fill is silent even though `ctl command` answers ok).
    ctl command "execute in minecraft:the_end run tp @s 353.5 100 3.5"
    local aaloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 360 99 0 | jq -r '.loaded // false')" = true ]; then
            aaloaded=true
            break
        fi
    done
    [ "$aaloaded" = true ] || fail "the extruder Mk2 rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 341 99 -20 360 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 341 100 -20 360 108 16 minecraft:air"
    local aatries=0
    while [ "$(state 353 99 0)" != "minecraft:stone" ] && [ "$aatries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 341 99 -20 360 99 16 minecraft:stone"
        ctl wait 5
        aatries=$(( aatries + 1 ))
    done
    # The Distributor Module rigs stand east again, three blocks apart: each
    # sends to selected chests north of it, so no two rigs share a column.
    ctl command "execute in minecraft:the_end run tp @s 373.5 100 3.5"
    local abloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 380 99 0 | jq -r '.loaded // false')" = true ]; then
            abloaded=true
            break
        fi
    done
    [ "$abloaded" = true ] || fail "the distributor rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 361 99 -20 380 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 361 100 -20 380 108 16 minecraft:air"
    local abtries=0
    while [ "$(state 373 99 0)" != "minecraft:stone" ] && [ "$abtries" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 361 99 -20 380 99 16 minecraft:stone"
        ctl wait 5
        abtries=$(( abtries + 1 ))
    done
    # The Player Module rigs stand east again, three blocks apart: each works
    # on the owner's inventory, so no two rigs share a column.
    ctl command "execute in minecraft:the_end run tp @s 393.5 100 3.5"
    local a_loaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 400 99 0 | jq -r '.loaded // false')" = true ]; then
            a_loaded=true
            break
        fi
    done
    [ "$a_loaded" = true ] || fail "the player rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 381 99 -20 400 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 381 100 -20 400 108 16 minecraft:air"
    local atries=0
    while [ "$(state 393 99 0)" != "minecraft:stone" ] && [ "$atories" -lt 3 ]; do
        ctl command "execute in minecraft:the_end run fill 381 99 -20 400 99 16 minecraft:stone"
        ctl wait 5
        atries=$(( atries + 1 ))
    done
    # The Energy rigs stand east again, four apart: each pair is a pusher and
    # its receiver side by side, so no two pairs share a column.
    ctl command "execute in minecraft:the_end run tp @s 410.5 100 3.5"
    local adloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 420 99 0 | jq -r '.loaded // false')" = true ]; then
            adloaded=true
            break
        fi
    done
    [ "$adloaded" = true ] || fail "the energy rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 401 99 -20 420 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 401 100 -20 420 108 16 minecraft:air"
    # The Fluid rigs stand east again, four apart: a router and the cauldron
    # tank beside it, so no two pairs share a column.
    ctl command "execute in minecraft:the_end run tp @s 430.5 100 3.5"
    local aeloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 440 99 0 | jq -r '.loaded // false')" = true ]; then
            aeloaded=true
            break
        fi
    done
    [ "$aeloaded" = true ] || fail "the fluid rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 421 99 -20 440 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 421 100 -20 440 108 16 minecraft:air"
    # The Energy Distributor rigs stand east again, three apart: a sender and
    # its selected receivers in its own column.
    ctl command "execute in minecraft:the_end run tp @s 450.5 100 3.5"
    local afloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 460 99 0 | jq -r '.loaded // false')" = true ]; then
            afloaded=true
            break
        fi
    done
    [ "$afloaded" = true ] || fail "the energy distributor rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 441 99 -20 460 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 441 100 -20 460 108 16 minecraft:air"
    # The Fluid Mk2 rigs stand east again, three apart: a sender and its selected
    # cauldrons in its own column north of it.
    ctl command "execute in minecraft:the_end run tp @s 470.5 100 3.5"
    local agileloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 480 99 0 | jq -r '.loaded // false')" = true ]; then
            agileloaded=true
            break
        fi
    done
    [ "$agileloaded" = true ] || fail "the fluid Mk2 rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 461 99 -20 480 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 461 100 -20 480 108 16 minecraft:air"
    # The Activator rigs stand east again, three apart, in their own columns
    # north of each router.
    ctl command "execute in minecraft:the_end run tp @s 490.5 100 3.5"
    local ahloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 500 99 0 | jq -r '.loaded // false')" = true ]; then
            ahloaded=true
            break
        fi
    done
    [ "$ahloaded" = true ] || fail "the activator rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 481 99 -20 500 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 481 100 -20 500 108 16 minecraft:air"
    # The Filter Round Robin rigs stand east again, three apart: a puller-only
    # router with its source chest north of it, no shared column.
    ctl command "execute in minecraft:the_end run tp @s 510.5 100 3.5"
    local ajloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 520 99 0 | jq -r '.loaded // false')" = true ]; then
            ajloaded=true
            break
        fi
    done
    [ "$ajloaded" = true ] || fail "the filter round robin rigs' chunks never loaded"
    # The Inspection Filter rigs stand east again, at x = 521: stand in their
    # region first so its chunks are loaded when the floor is filled (a fill
    # into an unloaded chunk is refused while `ctl command` still answers ok).
    ctl command "execute in minecraft:the_end run tp @s 530.5 100 3.5"
    local amloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 540 99 0 | jq -r '.loaded // false')" = true ]; then
            amloaded=true
            break
        fi
    done
    [ "$amloaded" = true ] || fail "the inspection rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 501 99 -20 540 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 501 100 -20 540 108 16 minecraft:air"
    # The Fluid Module world rigs stand east again, at x = 545: stand in their
    # region first so its chunks are loaded when the floor is filled (a fill
    # into an unloaded chunk is refused while `ctl command` still answers ok).
    ctl command "execute in minecraft:the_end run tp @s 550.5 100 3.5"
    local awloaded=false
    for _ in $(seq 1 120); do
        ctl wait 5
        if [ "$(ctl block 560 99 0 | jq -r '.loaded // false')" = true ]; then
            awloaded=true
            break
        fi
    done
    [ "$awloaded" = true ] || fail "the fluid-world rigs' chunks never loaded"
    ctl command "execute in minecraft:the_end run fill 541 99 -20 560 99 16 minecraft:stone"
    ctl command "execute in minecraft:the_end run fill 541 100 -20 560 108 16 minecraft:air"
    ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5"
    ctl command "execute in minecraft:the_end run kill @e[type=!player]"
    # Keep every rig chunk loaded for the whole leg: a chunk that unloads between
    # a rig's setup and its command takes its block entity with it, and the
    # command then fails on a live block (runs 49789305908 M6, 49803050372 M3
    # both read a placed router as absent). Forced chunks persist in the save
    # across the relaunches. The range covers every rig column (x -12..600,
    # z -26..16 = about 117 chunks, under the 256-chunk cap).
    forced=$(ctl command "execute in minecraft:the_end run forceload add -12 -26 600 16" | jq -r '.chat[0] // ""')
    case "$forced" in
        *"Too many"*) fail "forceload refused the arena: $forced" ;;
    esac
    ctl wait 20
}

block_at() { # block_at X Z BLOCK[props]
    # Hosted timing (runs 49624293763 M, 49642734178 H, 49654552468 O): a
    # setblock into an unloaded chunk lands without its block entity, and
    # every later command at that rig then reads "no router" / "no free
    # slot". Stand on the cell and wait for its chunk first (the phase AH
    # pattern), place, read back, and re-place once if the id is not there.
    ctl tp "$1.5" 100 "$(( $2 + 3 ))" >/dev/null || true
    local i
    for i in $(seq 1 120); do
        ctl wait 5 >/dev/null || true
        if [ "$(ctl block "$1" 99 "$2" 2>/dev/null | jq -r '.loaded // false')" = true ]; then
            break
        fi
    done
    # Trust the setblock reply, not a state readback: a breaker rig consumes
    # its target within the readback window, and re-placing on "wrong state"
    # fed X1/X10 a second stone to break (run 49662321294: buffer 2, not 1).
    # Re-place only when the reply never confirmed the change.
    local reply=""
    reply=$(ctl command "execute in minecraft:the_end run setblock $1 100 $2 $3" 2>/dev/null) || reply=""
    echo "$reply"
    ctl wait 3 >/dev/null
    case "$reply" in
        *"Changed the block"*) ;;
        *) ctl command "execute in minecraft:the_end run setblock $1 100 $2 $3" >/dev/null
           ctl wait 3 >/dev/null ;;
    esac
}

# frame_camo X Z: the CamouflageName tag of the block entity at X,100,Z, as
# the game's own /data get block answers it (empty when there is none) — the
# readback for a template frame an Extruder Mk2 placed.
frame_camo() {
    ctl command "execute in minecraft:the_end run data get block $1 100 $2 CamouflageName" \
        | jq -r '.chat[0] // ""'
}

# thrown X ITEM: how many of ITEM lie as item entities **in the block at X,100,-1**
# — the block north of a router at X,100,0, where a dropper throws what it drops.
# Summed by stack, because two drops that land on each other merge into one item
# entity, and filtered to that block's own column, because the rigs stand two
# blocks apart and a bare radius around the player would mix them.
thrown() { # thrown X ITEM
    ctl entities 16 item \
        | jq -r --arg i "$2" --argjson x "$1" \
          '[((.entities // [])[]) | select(.item.item == $i)
            | select(.pos[0] >= $x and .pos[0] < ($x + 1))
            | select(.pos[2] >= -1 and .pos[2] < 0)
            | (.item.count // 1)] | add // 0' 2>/dev/null || true
}

# ground X Z ITEM: how many of ITEM lie as item entities **in the block at X,100,Z**.
# Summed by stack, like `thrown`: eight summons at one point merge into a single
# entity of eight, so an entity count would read 1 where eight items lie. Filtered
# to that block, because a radius around the player mixes the vacuum rigs' items.
ground() { # ground X Z ITEM
    ctl entities 40 item \
        | jq -r --arg i "$3" --argjson x "$1" --argjson z "$2" \
          '[((.entities // [])[]) | select(.item.item == $i)
            | select(.pos[0] >= $x and .pos[0] < ($x + 1))
            | select(.pos[1] >= 99.5 and .pos[1] < 101)
            | select(.pos[2] >= $z and .pos[2] < ($z + 1))
            | (.item.count // 1)] | add // 0' 2>/dev/null || true
}

# cow_z X: the Z coordinate of the cow nearest the extruder rig at X,100,0 (the
# `ctl entities` mob entry carries `pos`), so the pushing augment's shove is
# measured on the cow's own axis and one rig's cow is never another's.
cow_z() { # cow_z X
    ctl entities 64 minecraft:cow \
        | jq -r --argjson x "$1" \
          '[((.entities // [])[]) | select(.kind == "mob")
            | select(.type == "minecraft:cow")
            | select(.pos[0] >= ($x - 2) and .pos[0] <= ($x + 3))
            | .pos[2]] | first // empty' 2>/dev/null || true
}

# orbs X Z: how many experience orbs stand in the block at X,100,Z (the `ctl
# entities` orb entry is `{kind: "orb", value, pos}`), so an XP vacuum's take is
# counted by position rather than by a radius that mixes the rigs.
orbs() { # orbs X Z
    ctl entities 64 minecraft:experience_orb \
        | jq -r --argjson x "$1" --argjson z "$2" \
          '[((.entities // [])[]) | select(.kind == "orb")
            | select(.pos[0] >= $x and .pos[0] < ($x + 1))
            | select(.pos[1] >= 99 and .pos[1] < 102)
            | select(.pos[2] >= $z and .pos[2] < ($z + 1))] | length' 2>/dev/null || true
}

# column X0 X1 Y0 Y1 Z0 Z1 ITEM: how many of ITEM lie as item entities inside a
# whole-block box. A fling lands in a column that may be several blocks from the
# router, so the dropper's one-block `thrown` is not enough; the stacks are summed
# (eight throws at one spot merge into one entity of eight) and the box keeps one
# rig's items out of its neighbour's count.
column() { # column X0 X1 Y0 Y1 Z0 Z1 ITEM
    ctl entities 64 item \
        | jq -r --arg i "$7" --argjson x0 "$1" --argjson x1 "$2" \
                 --argjson y0 "$3" --argjson y1 "$4" \
                 --argjson z0 "$5" --argjson z1 "$6" \
          '[((.entities // [])[]) | select(.item.item == $i)
            | select(.pos[0] >= $x0 and .pos[0] < $x1)
            | select(.pos[1] >= $y0 and .pos[1] < $y1)
            | select(.pos[2] >= $z0 and .pos[2] < $z1)
            | (.item.count // 1)] | add // 0' 2>/dev/null || true
}

# A world data pack that puts minecraft:stick in modularrouters:modules (a module
# id this port implements nothing for) and minecraft:gunpowder in
# modularrouters:upgrades (an upgrade item whose behaviour this build does not
# ship). A content mod may not write `data/modularrouters/…` (it owns only its own
# namespace, plus `minecraft`/`c` tags), but a world pack's files replace those of
# the package and its `tags/` are merged over the resource root by
# `content_overlay`; `/reload` picks a new pack up (`PackRepository.reload`).
harness_pack() {
    local pack=$SCRATCH/saves/$WORLD/datapacks/mr-harness
    mkdir -p "$pack/data/modularrouters/tags/item"
    cat >"$pack/pack.mcmeta" <<'JSON'
{ "pack": { "pack_format": 121, "description": "modularrouters e2e harness" } }
JSON
    cat >"$pack/data/modularrouters/tags/item/modules.json" <<'JSON'
{ "values": ["minecraft:stick"] }
JSON
    cat >"$pack/data/modularrouters/tags/item/upgrades.json" <<'JSON'
{ "values": ["minecraft:gunpowder"] }
JSON
    ctl command "reload" >/dev/null
    ctl wait 20 >/dev/null
    local packs
    packs=$(ctl command "datapack list" | jq -r '.chat[]' | grep "data pack(s) enabled" | head -1)
    echo "  harness pack: $packs"
    case "$packs" in
        *"file/mr-harness"*) ;;
        *) fail "the harness world pack did not load: $packs" ;;
    esac
}

# wait_chat TEXT PATTERN TAIL: poll the newest chat lines (bounded, ~5 s) until
# one matching TEXT appears; print **the line the assertion matched** (the log is
# then the transcript, one line per assertion) and the window when it does not.
# `ctl messages` returns the newest lines first (`recent_lines` takes from the
# front), so the window is `head`, not `tail`. `say` runs a player-chat command
# and the reply lands a server tick or two later, so a fixed short wait is a race.
wait_chat() { # wait_chat TEXT PATTERN TAIL
    local text=$1 pattern=$2 count=$3 lines=""
    for _ in $(seq 1 20); do
        lines=$(ctl messages 16 | jq -r '.chat[]' | grep -E -- "$pattern" | head -"$count")
        if echo "$lines" | grep -qF -- "$text"; then
            echo "$lines" | grep -F -- "$text" | head -1 | sed 's/^/  /'
            return 0
        fi
        ctl wait 5 >/dev/null
    done
    echo "$lines" | sed 's/^/  /'
    return 1
}

# /modularrouters info X Y Z, echoed and matched by TEXT.
expect_info() { # expect_info X Y Z TEXT
    local attempt
    for attempt in 1 2 3; do
        say "modularrouters info $1 $2 $3"
        if wait_chat "$4" "Modular Router at $1,$2,$3:|module [0-9]+ at $1,$2,$3:" 6; then
            return 0
        fi
        # Hosted timing (runs 49624293763 phase M, 49642734178 phase H,
        # 49697748875 phase M6): on the llvmpipe runner the rig's chunk can
        # still be unloaded when the player stands at another rig, and the
        # readout then answers "No Modular Router" for a router that is
        # there — the same shape phase AH polls for. Stand on this rig, wait
        # for its chunk, and ask again (three attempts); the assertion is the
        # same text, re-read, not a weaker one.
        [ "$attempt" = 3 ] && break
        ctl tp "$1.5" "$2" "$(( $3 + 3 ))" >/dev/null
        for _ in $(seq 1 120); do
            ctl wait 5 >/dev/null || true
            [ "$(ctl block "$1" "$(( $2 - 1 ))" "$3" | jq -r '.loaded // false')" = true ] && break
        done
        ctl wait 20 >/dev/null || true
    done
    fail "expected /modularrouters info to say '$4'"
}

# expect_chat TEXT: the reply to the command just sent contains TEXT. `say` runs a
# player chat command, so the reply is a chat line like any other; `ctl command`
# exits 0 even on a refusal, which is why the *parsed* reply is what is asserted.
expect_chat() { # expect_chat TEXT
    wait_chat "$1" "." 4 || fail "expected the reply to say '$1'"
}

# sample_steps X Z ITEM WANT SAMPLES: watch the container at (X,100,Z) at
# half-second cadence and assert every change is exactly WANT items — one
# router operation. SAMPLES of 0.5 s at a 20-tick (1 s) operation can hold at
# most one operation per window, so a `+2` is one operation moving two items and
# not two operations of one. Sets STEPS to the number of operations seen (the
# caller asserts a floor, so a router that never moves cannot pass).
STEPS=0
sample_steps() { # sample_steps X Z ITEM WANT SAMPLES
    local x=$1 z=$2 item=$3 want=$4 samples=$5 before after delta seen=0
    before=$(count "$x" 100 "$z" "$item")
    for _ in $(seq 1 "$samples"); do
        sleep 0.5
        after=$(count "$x" 100 "$z" "$item")
        # Hosted timing (runs 49681708876, 49685768278): a timed-out reply
        # reads as zero slots, so a fill-only container appears to drop by
        # the buffer's whole contents for one sample — twice in a row, past
        # count()'s own re-read. Skip a confirmed decrease as a bad sample:
        # every rig sampled here only fills, and a real stall still fails the
        # caller's operation floor when the samples run out.
        if [ "$after" -lt "$before" ]; then
            after=$(count "$x" 100 "$z" "$item")
            [ "$after" -lt "$before" ] && continue
        fi
        [ "$after" = "$before" ] && continue
        delta=$(( after - before ))
        [ "$delta" -eq "$want" ] \
            || fail "one operation moved $delta items into $x,100,$z, not $want"
        seen=$(( seen + 1 ))
        before=$after
    done
    echo "  $x,100,$z: $seen operation(s), +$want item(s) each"
    STEPS=$seen
}

# The negative control: an unmodded client of the same build. Both ids must be
# unknown there, so the block, the items and the transfer demonstrably come from
# this package and not from anything else on disk. Skipped (and said so) when no
# `CONTROL_GAME` is given.
control_leg() {
    if [ -z "$CONTROL_GAME" ]; then
        echo "== control: skipped (set CONTROL_GAME=<unmodded client> to run it) =="
        return
    fi
    [ -x "$CONTROL_GAME" ] || fail "missing CONTROL_GAME: $CONTROL_GAME"
    echo "== control: the same build with no modularrouters =="
    LAUNCH_GAME=$CONTROL_GAME WORLD_NAME=$CONTROL_WORLD launch
    arena
    local setblock give name
    setblock=$(ctl command "setblock 20 100 0 $ROUTER")
    echo "  setblock reply: $setblock"
    case "$setblock" in
        *"Unknown block"*|*"unknown block"*|*"error"*) ;;
        *) fail "the control game knew $ROUTER, so the content did not come from this package" ;;
    esac
    give=$(ctl command "give @s $PULLER 1")
    echo "  give reply: $give"
    case "$give" in
        *"Unknown item"*|*"unknown item"*|*"error"*|*"not found"*) ;;
        *) fail "the control game knew $PULLER, so the content did not come from this package" ;;
    esac
    name=$(ctl block 20 100 0 | jq -r '.name // .block // "unknown"')
    [ "$name" = "minecraft:air" ] || fail "the control game holds $name, so the block id was known"
    echo "  without the package: no block, no item (block 20,100,0 = $name)"
    ctl quit >/dev/null 2>&1 || true
}

echo "== launch (The End arena; one package, code and content together) =="
echo "  package: $(sha256sum "$HMOD" | cut -d' ' -f1)  $(basename "$HMOD")"
echo "  game:    $GAME"
control_leg
launch
arena
harness_pack

if [ "$ONLY" != Y ]; then
echo "== build the arena: A (working router), B (puller only), C (filter), D (blocked) =="
# A: router at (0,100,0) facing north; source chest north of it, target 5 south.
block_at 0 0 "$ROUTER[facing=north]"
block_at 0 -1 minecraft:chest
block_at 0 5 minecraft:chest
# B: router at (6,100,0), source chest north; the "target" chest 5 south stays empty.
block_at 6 0 "$ROUTER[facing=north]"
block_at 6 -1 minecraft:chest
block_at 6 5 minecraft:chest
# C: router at (12,100,0), same shape; its puller filter refuses stone.
block_at 12 0 "$ROUTER[facing=north]"
block_at 12 -1 minecraft:chest
block_at 12 5 minecraft:chest
# D: router at (18,100,0); a stone block sits between it and the target chest.
block_at 18 0 "$ROUTER[facing=north]"
block_at 18 -1 minecraft:chest
block_at 18 3 minecraft:stone
block_at 18 5 minecraft:chest
ctl wait 6

ctl container 0 100 -1 minecraft:stone 6 >/dev/null
ctl container 6 100 -1 minecraft:stone 6 >/dev/null
ctl container 12 100 -1 minecraft:stone 4 >/dev/null
ctl container 18 100 -1 minecraft:stone 4 >/dev/null
ctl wait 4
[ "$(count 0 100 -1 minecraft:stone)" = 6 ] || fail "the phase A source chest did not take 6 stone"

echo "== G: a placed router faces the opposite of its placer =="
ctl give "$ROUTER" 1 >/dev/null || fail "give $ROUTER failed (is the package loaded in this game?)"
ctl wait 4
ctl select "$ROUTER" >/dev/null || fail "the router item is not in the hotbar"
ctl tp 3.5 100 9.5 >/dev/null
ctl look-at-block 3 99 8 up >/dev/null
ctl wait 3 >/dev/null
ctl place 3 100 8 --item "$ROUTER" >/dev/null || fail "placing the router failed"
ctl wait 3 >/dev/null
placed=$(state 3 100 8)
echo "  placed from the south, looking north: $placed"
case "$placed" in
    *"facing=south"*) ;;
    *) fail "a router placed by a north-looking player does not face south: $placed" ;;
esac

echo "== A: a puller and a sender move 6 stone from one chest to the other =="
say "modularrouters install 0 100 0 0 $PULLER"
say "modularrouters direction 0 100 0 0 front"
say "modularrouters install 0 100 0 1 $SENDER"
say "modularrouters direction 0 100 0 1 back"
ctl wait 3 >/dev/null
expect_info 0 100 0 "module 0 at 0,100,0: $PULLER dir=front target=north"
expect_info 0 100 0 "module 1 at 0,100,0: $SENDER dir=back target=south"
expect_info 0 100 0 "1 item(s) every 20 ticks"
echo "  source before: $(count 0 100 -1 minecraft:stone), target before: $(count 0 100 5 minecraft:stone)"

# Sample the target every half second: each step is exactly one item (one
# operation), and 6 s must hold 3 to 6 operations (1 s each, allowing for the
# router's phase).
before=$(count 0 100 5 minecraft:stone)
steps=0
active_seen=0
for i in $(seq 1 12); do
    sleep 0.5
    after=$(count 0 100 5 minecraft:stone)
    if [ "$after" != "$before" ]; then
        [ $(( after - before )) -eq 1 ] || fail "one operation moved $(( after - before )) items, not 1"
        steps=$(( steps + 1 ))
        before=$after
        case "$(state 0 100 0)" in
            *"active=true"*) active_seen=1 ;;
        esac
    fi
done
echo "  $steps operation(s) in 6 s: source $(count 0 100 -1 minecraft:stone), target $(count 0 100 5 minecraft:stone)"
if [ "$SELFTEST" = 1 ]; then
    [ "$(count 0 100 5 minecraft:stone)" = 0 ] || fail "SELFTEST: the target chest holds stone, so the check is alive (selftest, must fail)"
else
    [ "$steps" -ge 3 ] || fail "only $steps operation(s) in 6 s, expected 3 to 6"
    [ "$steps" -le 6 ] || fail "$steps operations in 6 s: the batch is not one per 20 ticks"
    echo "  router while working: $(state 0 100 0) (active seen: $active_seen)"
    [ "$active_seen" = 1 ] || fail "a working router never showed active=true"
    for _ in $(seq 1 60); do
        [ "$(count 0 100 5 minecraft:stone)" = 6 ] && break
        sleep 0.5
    done
    echo "  source after: $(count 0 100 -1 minecraft:stone), target after: $(count 0 100 5 minecraft:stone)"
    [ "$(count 0 100 -1 minecraft:stone)" = 0 ] || fail "the source chest is not empty"
    [ "$(count 0 100 5 minecraft:stone)" = 6 ] || fail "the target chest did not receive all 6 stone"
fi

echo "== B: a puller with no sender empties the source into the buffer only (control) =="
say "modularrouters install 6 100 0 0 $PULLER"
say "modularrouters direction 6 100 0 0 front"
ctl wait 3 >/dev/null
expect_info 6 100 0 "module 0 at 6,100,0: $PULLER dir=front target=north"
ctl wait 100 >/dev/null
echo "  source: $(count 6 100 -1 minecraft:stone), target: $(count 6 100 5 minecraft:stone)"
expect_info 6 100 0 "buffer minecraft:stone x"
[ "$(count 6 100 5 minecraft:stone)" = 0 ] || fail "stone reached a chest with no sender module"
[ "$(count 6 100 -1 minecraft:stone)" -lt 6 ] || fail "the puller moved nothing into the buffer"

echo "== C: a filter that refuses the item moves nothing (control) =="
# The filter goes on before the puller is given a direction: a module with
# direction `none` has no target, so nothing can slip through between the two
# commands in this burst.
say "modularrouters install 12 100 0 0 $PULLER"
say "modularrouters filter 12 100 0 0 whitelist dirt"
say "modularrouters direction 12 100 0 0 front"
say "modularrouters install 12 100 0 1 $SENDER"
say "modularrouters direction 12 100 0 1 back"
ctl wait 3 >/dev/null
expect_info 12 100 0 "module 0 at 12,100,0: $PULLER dir=front target=north filter whitelist minecraft:dirt"
ctl wait 100 >/dev/null
echo "  source: $(count 12 100 -1 minecraft:stone), target: $(count 12 100 5 minecraft:stone)"
[ "$(count 12 100 -1 minecraft:stone)" = 4 ] || fail "the filtered puller took stone"
[ "$(count 12 100 5 minecraft:stone)" = 0 ] || fail "the filtered router delivered stone"
idle=$(state 12 100 0)
echo "  idle router: $idle"
case "$idle" in
    *"active=true"*) fail "an idle router shows active=true: $idle" ;;
esac

echo "== D: a stone block stops the sender's scan (control) =="
say "modularrouters install 18 100 0 0 $PULLER"
say "modularrouters direction 18 100 0 0 front"
say "modularrouters install 18 100 0 1 $SENDER"
say "modularrouters direction 18 100 0 1 back"
ctl wait 3 >/dev/null
ctl wait 100 >/dev/null
echo "  source: $(count 18 100 -1 minecraft:stone), target: $(count 18 100 5 minecraft:stone)"
[ "$(count 18 100 5 minecraft:stone)" = 0 ] || fail "the sender delivered through a stone block"
[ "$(count 18 100 -1 minecraft:stone)" -lt 4 ] || fail "the puller behind the wall moved nothing"

echo "== F: right-clicking a router with a module installs it =="
block_at 20 0 "$ROUTER[facing=north]"
ctl tp 20.5 100 2.5 >/dev/null
ctl give "$PULLER" 1 >/dev/null
ctl wait 6
ctl select "$PULLER" >/dev/null || fail "no puller in the hotbar"
ctl look-at-block 20 100 0 south >/dev/null
interact_retry 20 100 0 south >/dev/null || fail "the right-click on the router failed"
ctl wait 4 >/dev/null
expect_info 20 100 0 "module 0 at 20,100,0: $PULLER"

echo "== H: the modules and the buffer survive a relaunch =="
# Every relaunch below goes through save_and_quit, which saves before the
# quit: routers used to read back absent after relaunch, chunk loaded but
# block air, when the new process loaded the world mid-flush under llvmpipe
# load (runs 49722843865 M6, 49724780937 H, 49729277643 M6).
save_and_quit
launch
# A stale world is a harness failure, not the port's: name it with the game
# log tail instead of letting the module assertion read as a module defect.
case "$(state 0 100 0)" in
    modularrouters:modular_router*) ;;
    *)
        echo "  note: the relaunch lost the arena (0,99,0 $(state 0 99 0), 0,100,0 $(state 0 100 0)); game log tail:" >&2
        tail -n 40 "$HORIZON_HOME/logs/latest.log" >&2 2>/dev/null || true
        ;;
esac
expect_info 0 100 0 "module 1 at 0,100,0: $SENDER dir=back target=south"
expect_info 6 100 0 "buffer minecraft:stone x"
echo "  after the relaunch: source $(count 0 100 -1 minecraft:stone), target $(count 0 100 5 minecraft:stone)"

echo "== M: the Puller Mk2 — a selected container, twelve blocks, and only in range =="
# The jar's Mk2 is a *targeted* module (`ITargetedModule`): a sneak-right-click
# with it in hand selects an inventory, and the target is range-limited to
# puller2BaseRange 12 (24 with Range Augments) in the router's own level. Four
# rigs, all on the arena floor:
#   A (26,100,0)  Mk2 with the chest at 26,100,-10 selected -> one item per operation
#   B (32,100,0)  Mk2 with no target at all                 -> nothing (it is not a scanner)
#   C (38,100,0)  Mk2, target 13 blocks out, then 12        -> nothing, then one per operation
#   D (44,100,0)  the Mk1 at the same distance              -> nothing (it reaches one block)
for x in 26 32 38 44; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 26 -10 minecraft:chest
block_at 32 -10 minecraft:chest
block_at 38 -12 minecraft:chest
block_at 38 -13 minecraft:chest
block_at 44 -10 minecraft:chest
ctl wait 6
ctl container 26 100 -10 minecraft:stone 8 >/dev/null
ctl container 32 100 -10 minecraft:stone 8 >/dev/null
ctl container 38 100 -12 minecraft:stone 8 >/dev/null
ctl container 38 100 -13 minecraft:stone 8 >/dev/null
ctl container 44 100 -10 minecraft:stone 8 >/dev/null
ctl wait 4

# M1: the target is selected with the module in hand, as upstream's
# `TargetedModuleAdapter` does (sneak + right-click; the block is not opened).
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$PULLER2" 1 >/dev/null || fail "give $PULLER2 failed (is the ranged puller in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$PULLER2" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$PULLER2 is not in the inventory after give ($held)"
ctl tp 26.5 100 -7.5 >/dev/null
ctl look-at-block 26 100 -10 up >/dev/null
ctl select "$PULLER2" >/dev/null || fail "no puller Mk2 in the hotbar"
ctl wait 3
ctl key shift down >/dev/null
ctl wait 2 >/dev/null
interact_retry 26 100 -10 up >/dev/null || fail "the sneak right-click on the chest failed"
ctl key shift up >/dev/null
ctl wait 4
expect_chat "Modular Router: target set: block at 26,100,-10"
screen=$(ctl screen | jq -r '.screen // "unknown"')
echo "  after the sneak right-click the screen is '$screen' (the module took the click)"
[ "$screen" = "playing" ] || fail "the sneak right-click opened '$screen': the chest took the click, not the module"

# M2: install it by right-click and let it pull: one item per operation, ten
# blocks out, from the block the player selected.
ctl tp 26.5 100 2.5 >/dev/null
ctl look-at-block 26 100 0 south >/dev/null
ctl wait 3
interact_retry 26 100 0 south >/dev/null || fail "the right-click that installs the Mk2 failed"
ctl wait 4
expect_info 26 100 0 "module 0 at 26,100,0: $PULLER2 dir=none target=none at=26,100,-10 range=12"
expect_info 26 100 0 "1 of 9 module(s)"
echo "  source before: $(count 26 100 -10 minecraft:stone)"
sample_steps 26 0 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the Mk2 pulled $STEPS operation(s) in 6 s from ten blocks away"
pulled=$(count 26 100 0 minecraft:stone)
echo "  the router's buffer holds $pulled, the chest $(count 26 100 -10 minecraft:stone)"
[ "$pulled" -ge 3 ] || fail "the buffer holds $pulled after the sampling"

# The direction is not what selects a Mk2's block: pointing it left changes
# nothing about where it pulls from (`isDirectional` is false for it). Left on a
# north-facing router resolves to east, so the line says east while the chest it
# pulls from is still the one to the north.
say "modularrouters direction 26 100 0 0 left"
expect_chat "Modular Router: slot 0 points left"
expect_info 26 100 0 "module 0 at 26,100,0: $PULLER2 dir=left target=east at=26,100,-10"
ctl container 26 100 -10 minecraft:stone 8 >/dev/null
ctl wait 4
before=$(count 26 100 0 minecraft:stone)
ctl wait 100 >/dev/null
after=$(count 26 100 0 minecraft:stone)
echo "  still pulling with dir=left: the buffer $before -> $after, chest $(count 26 100 -10 minecraft:stone)"
[ "$after" -gt "$before" ] || fail "a Mk2 pointing left stopped pulling from the block it was given"

# M3: an Mk2 with no target does nothing — it never falls back to scanning its
# facing (rig B's chest is ten blocks north, exactly where a scanner would look).
say "modularrouters install 32 100 0 0 $PULLER2"
expect_chat "Modular Router: $PULLER2 in slot 0"
say "modularrouters direction 32 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
ctl wait 4
expect_info 32 100 0 "module 0 at 32,100,0: $PULLER2 dir=front target=north range=12"
before=$(count 32 100 0 minecraft:stone)
ctl wait 100 >/dev/null
after=$(count 32 100 0 minecraft:stone)
echo "  unselected Mk2 facing the chest: buffer $before -> $after in 100 ticks, chest $(count 32 100 -10 minecraft:stone)"
[ "$after" = "$before" ] || fail "an unselected Mk2 pulled $(( after - before )) item(s): it is scanning, not using a target"
[ "$(count 32 100 -10 minecraft:stone)" = 8 ] || fail "an unselected Mk2 took from the chest"
rig_b=$(state 32 100 0)
case "$rig_b" in *"active=true"*) fail "an unselected Mk2 shows active=true: $rig_b" ;; esac

# M4: the range rule itself. The same module in the same rig with a target
# thirteen blocks out (one past puller2BaseRange 12): nothing. Then the chest at
# twelve: one item per operation again. That is the reach deciding the pull.
# Hosted timing (run 49624293763): from the 26 rig the player stands twelve
# blocks west, and on the llvmpipe runner this rig's chunk can still be
# unloaded, so install/info read "no router" at 38,100,0 although the setblock
# landed. Stand on the rig and wait for its chunk, as phase AH does.
ctl tp 38.5 100 2.5 >/dev/null
for _ in $(seq 1 120); do
    ctl wait 5
    [ "$(ctl block 38 99 0 | jq -r '.loaded // false')" = true ] && break
done
case "$(state 38 100 0)" in
    *"$ROUTER"*) ;;
    *) block_at 38 0 "$ROUTER[facing=north]"; ctl wait 6 ;;
esac
say "modularrouters install 38 100 0 0 $PULLER2"
expect_chat "Modular Router: $PULLER2 in slot 0"
expect_info 38 100 0 "module 0 at 38,100,0: $PULLER2 dir=none target=none range=12"
say "modularrouters target 38 100 0 0 38,100,-13"
expect_chat "Modular Router: slot 0 targets the inventory at 38,100,-13"
expect_info 38 100 0 "module 0 at 38,100,0: modularrouters:puller_module_2 dir=none target=none at=38,100,-13 range=12"
before=$(count 38 100 0 minecraft:stone)
ctl wait 100 >/dev/null
after=$(count 38 100 0 minecraft:stone)
echo "  target 13 blocks out: buffer $before -> $after in 100 ticks (the reach is 12)"
[ "$after" = "$before" ] || fail "a target 13 blocks out pulled $(( after - before )) item(s) into the buffer"
[ "$(count 38 100 -13 minecraft:stone)" = 8 ] || fail "a target 13 blocks out took from the chest"
# Hosted timing (run 49671050837): the re-target command transiently answered
# "no module in that slot" while the module read back present a second
# earlier. Setting the same target is idempotent, so re-say until its reply
# lands; the at=-12 assertion below still decides.
for _try in 1 2 3; do
    say "modularrouters target 38 100 0 0 38,100,-12"
    wait_chat "Modular Router: slot 0 targets the inventory at 38,100,-12" "." 4 && break
    ctl wait 10 >/dev/null
done
expect_info 38 100 0 "at=38,100,-12 range=12"
sample_steps 38 0 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "a target 12 blocks out pulled $STEPS operation(s): the range rule is too tight"
echo "  target 12 blocks out: $(count 38 100 0 minecraft:stone) in the buffer, the chest $(count 38 100 -12 minecraft:stone)"

# M5: the Mk1 at the same distance, the differential the whole phase rests on:
# it reaches the block beside the router (rig D's is air), so its buffer stays
# empty however much the chest ten blocks north holds.
say "modularrouters install 44 100 0 0 $PULLER"
say "modularrouters direction 44 100 0 0 front"
ctl wait 4
expect_info 44 100 0 "module 0 at 44,100,0: $PULLER dir=front target=north"
before=$(count 44 100 0 minecraft:stone)
ctl wait 100 >/dev/null
after=$(count 44 100 0 minecraft:stone)
echo "  Mk1 at the same distance: buffer $before -> $after in 100 ticks, chest $(count 44 100 -10 minecraft:stone)"
[ "$after" = "$before" ] || fail "the Mk1 pulled $(( after - before )) item(s) from ten blocks away"
[ "$(count 44 100 -10 minecraft:stone)" = 8 ] || fail "the Mk1 took from the chest ten blocks away"
ctl command "clear @s" >/dev/null

# M6: the selected block is part of the router's saved entry: it survives a
# relaunch and the router pulls from it again.
# Hosted timing (runs 49697748875, 49722843865, 49729277643): the 38 router
# read back as no router at all after relaunch (chunk loaded, block air) —
# the new process loaded the world while the old one's chunk writes were
# still flushing. The echo after launch records what the relaunch kept.
save_and_quit
launch
echo "  after the relaunch: block 26 = $(state 26 100 0), block 38 = $(state 38 100 0)"
expect_info 26 100 0 "module 0 at 26,100,0: $PULLER2 dir=left target=east at=26,100,-10 range=12"
expect_info 38 100 0 "at=38,100,-12 range=12"
ctl container 26 100 -10 minecraft:stone 8 >/dev/null
ctl wait 4
sample_steps 26 0 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the Mk2 stopped pulling after a relaunch"
echo "  after the relaunch: buffer $(count 26 100 0 minecraft:stone), chest $(count 26 100 -10 minecraft:stone)"

echo "== N: the Range Augments — one block of reach per augment, and its limits =="
# The jar's Range Up / Range Down augments are *module* augments (four slots on a
# module, `AugmentItem.getMaxAugments`: up = hardMax − base, down = base − 1).
# A Mk2 reaches 12 blocks and at most 24, so four Range Up augments take it to
# the reach a chest fourteen blocks out needs, and one Range Down takes it back
# below a chest at twelve. Rig A and rig B are the same module, same shape, one
# augment apart:
#   A (50,100,0) Mk2, target 14 blocks out: nothing at range=12, +1/operation at 16
#   B (52,100,0) Mk2, target 12 blocks out: +1/operation at range=12, nothing at 11
#   C (54,100,0) Sender Mk1 with a filled buffer, chest 12 north: nothing at 8, delivers at 16
#   D (56,100,0) the saved-list limits: 15 augments in one slot read as 12 (24 blocks)
for x in 50 52 54; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 50 -14 minecraft:chest
block_at 52 -12 minecraft:chest
block_at 54 -12 minecraft:chest
block_at 56 0 "$ROUTER[facing=north]"
ctl wait 6
ctl container 50 100 -14 minecraft:stone 8 >/dev/null
ctl container 52 100 -12 minecraft:stone 8 >/dev/null
ctl wait 4

# N1: the Slice 6/7 augment items are in this package, and the tag that names an
# augment to another mod lists the ones this build runs (phase P gives the
# Regulator Augment and checks the same tag for it).
ctl command "gamemode creative @s" >/dev/null
for id in "$AUGMENT_CORE" "$RANGE_UP" "$RANGE_DOWN" "$STACK_AUGMENT"; do
    ctl command "clear @s" >/dev/null
    ctl give "$id" 1 >/dev/null || fail "give $id failed (is the augment in this package?)"
    ctl wait 3
    held=$(ctl inventory | jq -r --arg i "$id" '.counts[$i] // 0')
    [ "$held" -ge 1 ] || fail "$id is not in the inventory after give ($held)"
done
ctl command "clear @s" >/dev/null
for id in "$RANGE_UP" "$RANGE_DOWN" "$STACK_AUGMENT"; do
    unzip -p "$HMOD" data/modularrouters/tags/item/augments.json | grep -q "\"$id\"" \
        || fail "the package's modularrouters:augments tag does not list $id"
done
echo "  augment core, range up, range down and stack read back; the modularrouters:augments tag lists the three (phase P adds the regulator)"

# N2: a module that is not ranged takes no Range augment at all (`getMaxAugments`
# is 0 for a module that is not an `IRangedModule`): rig D of phase M holds a
# Puller Mk1, and the install is refused with that reason.
# Hosted timing (run 49666121248): the player stands at the x=56 rig after the
# block_at batch; from there the x=18 rig's chunk can be unloaded and the
# command reads "no module in that slot". Stand on it and wait for its chunk.
ctl tp 18.5 100 3 >/dev/null
for _ in $(seq 1 120); do
    ctl wait 5 >/dev/null || true
    [ "$(ctl block 18 99 0 | jq -r '.loaded // false')" = true ] && break
done
# The tp+poll above still flaked once (run 49695827809: "no module in that
# slot" a second after the chunk read loaded). This command is refusal-only
# on a non-ranged module, so re-saying it is safe; expect_info below decides.
for _try in 1 2 3; do
    say "modularrouters augment 18 100 0 0 add range_up"
    wait_chat "Modular Router: module 0 does not take a range_up augment" "." 4 && break
    ctl wait 10 >/dev/null
done
expect_info 18 100 0 "module 0 at 18,100,0: $PULLER dir=front target=north filter"
echo "  a Range Up augment is refused on a module that is not ranged"

# N3: the reach rule itself. Rig A's Mk2 has its chest fourteen blocks out, two
# past puller2BaseRange 12: at range=12 it moves nothing. Four Range Up augments
# (the jar's recipe yield) installed by sneak right-click take it to 16, and the
# same module then moves exactly one item per operation from that chest.
# Hosted timing (run 49731043648): N2's teleport to the x=18 rig unloaded this
# chunk, and the reload read a stale save without the router ("No Modular
# Router" through three expect_info attempts). Re-place it here — nothing is
# installed in it yet, so the placement under test is unaffected.
block_at 50 0 "$ROUTER[facing=north]"
say "modularrouters install 50 100 0 0 $PULLER2"
say "modularrouters target 50 100 0 0 50,100,-14"
ctl wait 4
expect_info 50 100 0 "module 0 at 50,100,0: $PULLER2 dir=none target=none at=50,100,-14 range=12"
before=$(count 50 100 0 minecraft:stone)
ctl wait 100 >/dev/null
after=$(count 50 100 0 minecraft:stone)
echo "  target 14 blocks out at range=12: buffer $before -> $after in 100 ticks, chest $(count 50 100 -14 minecraft:stone)"
[ "$after" = "$before" ] || fail "a target 14 blocks out pulled $(( after - before )) item(s) at range=12"
[ "$(count 50 100 -14 minecraft:stone)" = 8 ] || fail "a target 14 blocks out took from the chest at range=12"

ctl command "clear @s" >/dev/null
ctl give "$RANGE_UP" 4 >/dev/null || fail "give $RANGE_UP 4 failed"
ctl wait 4
ctl tp 50.5 100 2.5 >/dev/null
ctl select "$RANGE_UP" >/dev/null || fail "no range up augment in the hotbar"
ctl look-at-block 50 100 0 south >/dev/null
ctl wait 3
for _ in 1 2 3 4; do
    ctl key shift down >/dev/null
    ctl wait 2 >/dev/null
    interact_retry 50 100 0 south >/dev/null || fail "the sneak right-click that installs an augment failed"
    ctl key shift up >/dev/null
    ctl wait 3 >/dev/null
done
expect_info 50 100 0 "module 0 at 50,100,0: $PULLER2 dir=none target=none at=50,100,-14 range=16 augments range_up x4"
expect_info 50 100 0 "1 of 9 module(s)"
sample_steps 50 0 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the augmented Mk2 pulled $STEPS operation(s) from fourteen blocks out at range=16"
pulled=$(count 50 100 0 minecraft:stone)
echo "  after four Range Up augments: range=16, the buffer holds $pulled, the chest $(count 50 100 -14 minecraft:stone)"
[ "$pulled" -ge 3 ] || fail "the buffer holds $pulled after the sampling"

# N4: the same rule downwards, on the boundary itself. Rig B's Mk2 reaches the
# chest twelve blocks out at range=12 and moves one item per operation; one
# Range Down augment takes the reach to 11, and the same chest is suddenly out.
say "modularrouters install 52 100 0 0 $PULLER2"
say "modularrouters target 52 100 0 0 52,100,-12"
ctl wait 4
expect_info 52 100 0 "module 0 at 52,100,0: $PULLER2 dir=none target=none at=52,100,-12 range=12"
sample_steps 52 0 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "a target 12 blocks out pulled $STEPS operation(s) at range=12"
say "modularrouters augment 52 100 0 0 add range_down"
expect_chat "Modular Router: installed modularrouters:range_down_augment"
expect_info 52 100 0 "range=11 augments range_down"
before=$(count 52 100 0 minecraft:stone)
chest_before=$(count 52 100 -12 minecraft:stone)
ctl wait 100 >/dev/null
after=$(count 52 100 0 minecraft:stone)
echo "  after one Range Down augment: range=11, buffer $before -> $after in 100 ticks, chest $chest_before -> $(count 52 100 -12 minecraft:stone)"
[ "$after" = "$before" ] || fail "a target 12 blocks out still pulled $(( after - before )) item(s) at range=11"
[ "$(count 52 100 -12 minecraft:stone)" = "$chest_before" ] || fail "a target 12 blocks out still took from the chest at range=11"
say "modularrouters augment 52 100 0 0 remove range_down"
expect_chat "Modular Router: removed modularrouters:range_down_augment"
expect_info 52 100 0 "range=12"
back=$(ctl inventory | jq -r --arg i "$RANGE_DOWN" '.counts[$i] // 0')
echo "  the removed Range Down augment came back to the inventory: $back"
[ "$back" -ge 1 ] || fail "the removed Range Down augment did not reach the inventory ($back)"

# N5: the augment is the *module's*, not the Mk2's: a Sender Mk1 reaches eight
# blocks, so a chest twelve blocks north is out of its scan until eight Range Up
# augments take it to sixteen. The buffer is the router's one-slot container, and
# `ctl container` adds into the first *empty* slot, so it cannot top up a slot
# that already holds anything; the merge writes the slot instead.
ctl command "clear @s" >/dev/null
ctl command 'data merge block 54 100 0 {Items:[{Slot:0b,id:"minecraft:stone",count:4}]}' >/dev/null
say "modularrouters install 54 100 0 0 $SENDER"
say "modularrouters direction 54 100 0 0 front"
ctl wait 4
expect_info 54 100 0 "module 0 at 54,100,0: $SENDER dir=front target=north range=8"
ctl wait 100 >/dev/null
echo "  sender at range=8 with a chest 12 north: buffer $(count 54 100 0 minecraft:stone), chest $(count 54 100 -12 minecraft:stone)"
[ "$(count 54 100 -12 minecraft:stone)" = 0 ] || fail "a Sender Mk1 delivered 12 blocks out at range=8"
[ "$(count 54 100 0 minecraft:stone)" = 4 ] || fail "a Sender Mk1 at range=8 moved items out of the buffer"
for _ in $(seq 1 8); do say "modularrouters augment 54 100 0 0 add range_up"; done
ctl wait 4
expect_info 54 100 0 "module 0 at 54,100,0: $SENDER dir=front target=north range=16 augments range_up x8"
ctl command 'data merge block 54 100 0 {Items:[{Slot:0b,id:"minecraft:stone",count:8}]}' >/dev/null
sample_steps 54 -12 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the augmented Sender Mk1 delivered $STEPS operation(s) to a chest 12 blocks out at range=16"
echo "  with eight Range Up augments: range=16, the chest 12 blocks out holds $(count 54 100 -12 minecraft:stone)"

# N6: the saved list obeys the module's limits: `RangeAugments.getMaxAugments` is
# twelve for a Mk2, and a module has four slots. Fifteen in one slot read as
# twelve (12 + 12 = the hard maximum 24); five slots read as four, and the range
# augments in them cancel out.
# Hosted timing (run 49708594402): the router placed for this rig at the
# phase-N batch read back as no router at all by now ("No Modular Router"
# through three expect_info attempts, chunk loaded). Re-place it here; the
# merges below write the contents under test either way.
block_at 56 0 "$ROUTER[facing=north]"
ctl command 'data merge block 56 100 0 {Modules:[{item:"modularrouters:puller_module_2",dir:"none",whitelist:0b,filter:[],Augments:[{item:"modularrouters:range_up_augment",count:15}]}]}' >/dev/null
ctl wait 3
expect_info 56 100 0 "module 0 at 56,100,0: $PULLER2 dir=none target=none range=24 augments range_up x12"
ctl command 'data merge block 56 100 0 {Modules:[{item:"modularrouters:puller_module_2",dir:"none",whitelist:0b,filter:[],Augments:[{item:"modularrouters:range_up_augment",count:1},{item:"modularrouters:range_down_augment",count:1},{item:"example:a_augment",count:1},{item:"example:b_augment",count:1},{item:"example:c_augment",count:1}]}]}' >/dev/null
ctl wait 3
expect_info 56 100 0 "module 0 at 56,100,0: $PULLER2 dir=none target=none range=12 augments range_up,range_down,example:a_augment,example:b_augment"
echo "  a 15-strong slot reads as 12 (range=24, the hard maximum); a fifth augment slot is cut"

# N7: the augments are part of the module's saved entry: a relaunch keeps the
# reach, and both boundary rigs still behave as the augment says.
ctl command "clear @s" >/dev/null
save_and_quit
launch
expect_info 50 100 0 "module 0 at 50,100,0: $PULLER2 dir=none target=none at=50,100,-14 range=16 augments range_up x4"
expect_info 52 100 0 "range=12"
ctl container 50 100 -14 minecraft:stone 8 >/dev/null
ctl wait 4
sample_steps 50 0 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the augmented Mk2 stopped pulling after a relaunch"
echo "  after the relaunch: range=16, buffer $(count 50 100 0 minecraft:stone), chest $(count 50 100 -14 minecraft:stone)"

echo "== O: the Stack Augment — the count one operation moves, overriding the Stack Upgrades =="
# The jar's Stack Augment is the one augment whose number is not a range
# (`CompiledModule.getItemsPerTick`): `n > 0 ? min(1 << n, 64) : router's count`.
# It **overrides** the router's Stack-Upgrade count. Four rigs, one Mk1 each with
# its own chest one block north:
#   A (58,100,0)  one Stack Upgrade in the router + two augments  -> +4, not +8
#   B (60,100,0)  the same two augments, no upgrade               -> +4, not +1
#   C (62,100,0)  no augment, no upgrade                          -> +1 (the control)
#   D (64,100,0)  six augments in one slot (its limit)            -> items=64, one 64 op
for x in 58 60 62 64; do
    block_at "$x" 0 "$ROUTER[facing=north]"
    block_at "$x" -1 minecraft:chest
done
ctl wait 6
for x in 58 60 62 64; do ctl container "$x" 100 -1 minecraft:stone 64 >/dev/null; done
ctl wait 4

# O1: the items are in the package, and the two slots agree: the router reads the
# count its one Stack Upgrade gives it (2), the module its two augments (4).
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
say "modularrouters install 58 100 0 0 $PULLER"
say "modularrouters direction 58 100 0 0 front"
say "modularrouters upgrade 58 100 0 add stack"
ctl wait 4
expect_chat "Modular Router: installed modularrouters:stack_upgrade"
expect_info 58 100 0 "2 item(s) every 20 ticks, 0 speed / 1 stack upgrade(s) of 5"
ctl give "$STACK_AUGMENT" 2 >/dev/null || fail "give $STACK_AUGMENT 2 failed (is the stack augment in this package?)"
ctl wait 4
ctl tp 58.5 100 2.5 >/dev/null
ctl select "$STACK_AUGMENT" >/dev/null || fail "no stack augment in the hotbar"
ctl look-at-block 58 100 0 south >/dev/null
ctl wait 3
for n in 1 2; do
    # Hosted timing: the interact can miss on a slow first frame after the
    # teleport (run 49618106732), and a plain ctl call can fail outright under
    # set -e before the click is even tried (run 49645013179 died silently at
    # the key-down). Re-press shift inside the retry and guard the setup calls;
    # the click and the assertion below are unchanged.
    # A click that answers ok but never reaches the game installs nothing
    # (run 50082970449: one of the two augments landed), so each click is
    # verified by the readout's augment count and repeated if it is short.
    ok=false
    for _try in 1 2 3 4 5; do
        ctl key shift down >/dev/null || true
        ctl wait 2 >/dev/null || true
        interact_retry 58 100 0 south >/dev/null || true
        ctl key shift up >/dev/null || true
        ctl wait 5 >/dev/null || true
        say "modularrouters info 58 100 0"
        # One augment reads plain `augments stack`; the count appears at two.
        want="augments stack"
        [ "$n" -ge 2 ] && want="augments stack x$n"
        if wait_chat "$want" "module [0-9]+ at 58,100,0:" 6; then
            ok=true
            break
        fi
        ctl look-at-block 58 100 0 south >/dev/null || true
        ctl wait 3 >/dev/null || true
    done
    [ "$ok" = true ] || fail "the sneak right-click that installs stack augment $n failed"
done
expect_info 58 100 0 "module 0 at 58,100,0: $PULLER dir=front target=north items=4 augments stack x2"
echo "  the router with one Stack Upgrade reads 2 item(s)/operation and its augmented module 4"
sample_steps 58 0 minecraft:stone 4 12
[ "$STEPS" -ge 3 ] || fail "the augmented Mk1 moved $STEPS operation(s), not the four per operation the augment gives"
pulled=$(count 58 100 0 minecraft:stone)
echo "  two Stack Augments + one Stack Upgrade: the buffer holds $pulled, the chest $(count 58 100 -1 minecraft:stone)"
[ "$pulled" -ge 12 ] || fail "the buffer holds $pulled after four operations of four"
ctl command "clear @s" >/dev/null

# O2: the augment, not the upgrade. The same two augments on the same module with
# **no** Stack Upgrade in the router: the router's own count is 1, the operation
# still moves 4, so the augment is what decides it.
say "modularrouters install 60 100 0 0 $PULLER"
say "modularrouters direction 60 100 0 0 front"
for _ in 1 2; do say "modularrouters augment 60 100 0 0 add stack"; done
ctl wait 4
expect_info 60 100 0 "1 item(s) every 20 ticks, 0 speed / 0 stack upgrade(s) of 5"
expect_info 60 100 0 "module 0 at 60,100,0: $PULLER dir=front target=north items=4 augments stack x2"
echo "  with no upgrade the router reads 1 item(s)/operation and its augmented module 4"
sample_steps 60 0 minecraft:stone 4 12
[ "$STEPS" -ge 3 ] || fail "a Mk1 with two Stack Augments and no upgrade moved $STEPS operation(s) of four"

# O3: the differential. The same Mk1 with its chest, neither an augment nor an
# upgrade: one item per operation, so O1's and O2's four are the augment's.
say "modularrouters install 62 100 0 0 $PULLER"
say "modularrouters direction 62 100 0 0 front"
ctl wait 4
expect_info 62 100 0 "module 0 at 62,100,0: $PULLER dir=front target=north filter blacklist none"
sample_steps 62 0 minecraft:stone 1 12
[ "$STEPS" -ge 2 ] || fail "the plain Mk1 beside the augmented ones moved $STEPS operation(s)"
echo "  the identical Mk1 with no augment: +1 per operation, so the four is the augment's"

# O4: the slot's own limit and the cap. Six Stack Augments are what one slot holds
# (`StackAugment.getMaxAugments`), `min(1 << 6, 64)` is 64, and the router's
# one-slot buffer takes a whole stack in that one operation. A seventh is refused.
say "modularrouters install 64 100 0 0 $PULLER"
for _ in $(seq 1 6); do say "modularrouters augment 64 100 0 0 add stack"; done
ctl wait 4
expect_info 64 100 0 "module 0 at 64,100,0: $PULLER dir=none target=none items=64 augments stack x6"
say "modularrouters augment 64 100 0 0 add stack"
expect_chat "Modular Router: module 0 already holds 6 stack augment(s), its limit"
# The module points at air while the rig is prepared (`left` on a north-facing
# router is east), so nothing can be pulled before the assertion starts; the
# chest is rebuilt empty and filled with exactly one stack.
say "modularrouters direction 64 100 0 0 left"
ctl wait 4
ctl command 'data merge block 64 100 0 {Items:[]}' >/dev/null
block_at 64 -1 minecraft:air
block_at 64 -1 minecraft:chest
ctl wait 2
ctl container 64 100 -1 minecraft:stone 64 >/dev/null
ctl wait 40
empty=$(count 64 100 0 minecraft:stone)
stock=$(count 64 100 -1 minecraft:stone)
echo "  with the module pointed at air: buffer $empty, a fresh chest of $stock stone"
[ "$empty" = 0 ] || fail "the rig pulled $empty item(s) before the assertion"
[ "$stock" = 64 ] || fail "the fresh chest holds $stock, not the 64 the check needs"
say "modularrouters direction 64 100 0 0 front"
ctl wait 100 >/dev/null
held=$(count 64 100 0 minecraft:stone)
left=$(count 64 100 -1 minecraft:stone)
echo "  six Stack Augments: one operation moved 64 into the buffer ($held), the chest holds $left"
[ "$held" = 64 ] || fail "six Stack Augments left the buffer at $held, not the full stack of 64"
[ "$left" = 0 ] || fail "six Stack Augments left $left of the chest's 64, not a whole operation"

# O5: the augment is the module's saved entry, as the Range Augments are: the
# count reads back after a relaunch and the module still moves four. The buffer
# filled to a stack while the other rigs ran, so it is emptied before sampling —
# a full buffer is no operation at all, which is not what this step is about.
ctl command "clear @s" >/dev/null
save_and_quit
launch
expect_info 58 100 0 "module 0 at 58,100,0: $PULLER dir=front target=north items=4 augments stack x2"
ctl command 'data merge block 58 100 0 {Items:[]}' >/dev/null
ctl container 58 100 -1 minecraft:stone 64 >/dev/null
ctl wait 4
sample_steps 58 0 minecraft:stone 4 12
[ "$STEPS" -ge 3 ] || fail "the augmented Mk1 stopped moving four per operation after a relaunch"
echo "  after the relaunch: items=4, buffer $(count 58 100 0 minecraft:stone), chest $(count 58 100 -1 minecraft:stone)"

echo "== P: the Regulator Augment — a pull leaves the amount in the source =="
# `CompiledModule.getRegulationAmount` is the module's saved amount only while a
# Regulator Augment is installed, and `findItemToPull` refuses an operation whose
# take would drop the source's total below it. Three rigs, one Mk1 each with its
# own chest one block north:
#   A (66,100,0)  Regulator augment + regulate 3, a chest of 12 -> 9 in, 3 left
#   B (68,100,0)  the same rig, no augment: regulate is refused -> 12 in, 0 left
#   C (70,100,0)  Regulator augment + regulate 3, a chest of exactly 3 -> 0 in, 3 left
for x in 66 68 70; do
    block_at "$x" 0 "$ROUTER[facing=north]"
    block_at "$x" -1 minecraft:chest
done
ctl wait 6
for x in 66 68; do ctl container "$x" 100 -1 minecraft:stone 12 >/dev/null; done
ctl container 70 100 -1 minecraft:stone 3 >/dev/null
for x in 66 68 70; do
    say "modularrouters install $x 100 0 0 $PULLER"
    # Pointed east (air) until the regulation is set: a north-facing Puller would
    # otherwise drain rig C's three-stone chest before its augment exists.
    say "modularrouters direction $x 100 0 0 left"
done
ctl wait 4

# P1: the item is in the package and installs by sneak right-click as the other
# augments do; the module screen's field is `/modularrouters regulate`.
ctl command "clear @s" >/dev/null
ctl give "$REGULATOR_AUGMENT" 1 >/dev/null \
    || fail "give $REGULATOR_AUGMENT failed (is the regulator in this package?)"
ctl wait 4
ctl tp 66.5 100 2.5 >/dev/null
ctl select "$REGULATOR_AUGMENT" >/dev/null || fail "no regulator augment in the hotbar"
ctl look-at-block 66 100 0 south >/dev/null
ctl wait 3
ctl key shift down >/dev/null
ctl wait 2 >/dev/null
interact_retry 66 100 0 south >/dev/null \
    || fail "the sneak right-click that installs a regulator augment failed"
ctl key shift up >/dev/null
ctl wait 3 >/dev/null
expect_chat "Modular Router: installed modularrouters:regulator_augment into module 0"
expect_info 66 100 0 "module 0 at 66,100,0: $PULLER dir=left target=east regulate=0 augments regulator"
ctl command "clear @s" >/dev/null
say "modularrouters regulate 66 100 0 0 3"
expect_chat "Modular Router: module 0 leaves 3 item(s) in the source"
expect_info 66 100 0 "regulate=3 augments regulator"
# Rig C gets the augment through the command, which is the same four slots.
say "modularrouters augment 70 100 0 0 add regulator"
ctl wait 4
expect_info 70 100 0 "dir=left target=east regulate=0 augments regulator"
say "modularrouters regulate 70 100 0 0 3"
expect_chat "Modular Router: module 0 leaves 3 item(s) in the source"
expect_info 70 100 0 "regulate=3 augments regulator"

# P2: rig B has no augment and the field is refused, exactly as the module screen
# hides it and `getRegulationAmount` ignores the saved number without it.
say "modularrouters regulate 68 100 0 0 3"
expect_chat "Modular Router: module 0 has no regulator augment"
expect_info 68 100 0 "module 0 at 68,100,0: $PULLER dir=left target=east filter blacklist none"

# P3: now all three face their chests, with the augment and the amount in place
# before the first operation. 300 ticks is fifteen operations at the 20-tick
# interval — enough for the nine a twelve-stone source allows, and for rig B's
# whole chest.
for x in 66 68 70; do
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
ctl wait 4
expect_info 66 100 0 "module 0 at 66,100,0: $PULLER dir=front target=north regulate=3 augments regulator"
ctl wait 300 >/dev/null
held=$(count 66 100 0 minecraft:stone)
left_chest=$(count 66 100 -1 minecraft:stone)
echo "  rig A: the buffer holds $held and the chest $left_chest of its 12"
[ "$held" = 9 ] || fail "the regulated puller moved $held item(s) into the buffer, not the 9 a floor of 3 allows"
[ "$left_chest" = 3 ] || fail "the regulated puller left $left_chest in the chest, not the 3 it must keep"
held=$(count 68 100 0 minecraft:stone)
left_chest=$(count 68 100 -1 minecraft:stone)
echo "  rig B (no augment): the buffer holds $held and the chest $left_chest of its 12"
[ "$held" = 12 ] || fail "the unregulated puller moved $held item(s) into the buffer, not all 12"
[ "$left_chest" = 0 ] || fail "the unregulated puller left $left_chest in the chest, not 0"
held=$(count 70 100 0 minecraft:stone)
left_chest=$(count 70 100 -1 minecraft:stone)
echo "  rig C (a source of exactly 3): the buffer holds $held and the chest $left_chest"
[ "$held" = 0 ] || fail "the regulated puller took $held from a source of exactly three"
[ "$left_chest" = 3 ] || fail "the source of exactly three now holds $left_chest"

echo "== Q: the Void Module — the buffer is destroyed, down to its saved amount =="
# `CompiledVoidModule.execute` takes `min(getItemsPerTick, count −
# getRegulationAmount())` out of the router's **own buffer**, and does nothing when
# that is not positive. Four routers, each written eight stone straight into its
# buffer with `/data merge` **after** its settings are saved (a void module left
# running while it is configured would consume its own evidence), then fifteen
# operations (300 ticks at the 20-tick interval — `ctl wait 100` is five and cannot
# empty eight):
#   72  void, no augment                 8 -> 0
#   74  void + regulator augment, amount 3  8 -> 3
#   76  a Sender Mk1 with no direction  8 -> 8   (the differential: no target)
#   78  void with a whitelist for dirt  8 -> 8   (the filter refuses stone)
for x in 72 74 76 78; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6

say "modularrouters install 72 100 0 0 $VOID"
expect_chat "Modular Router: $VOID in slot 0"
expect_info 72 100 0 "module 0 at 72,100,0: $VOID dir=none target=none filter blacklist none"
say "modularrouters install 74 100 0 0 $VOID"
expect_chat "Modular Router: $VOID in slot 0"
say "modularrouters augment 74 100 0 0 add regulator"
expect_chat "Modular Router: installed modularrouters:regulator_augment (1 in module 0"
say "modularrouters regulate 74 100 0 0 3"
expect_chat "Modular Router: module 0 leaves 3 item(s) in the source"
expect_info 74 100 0 "module 0 at 74,100,0: $VOID dir=none target=none regulate=3 augments regulator"
say "modularrouters install 76 100 0 0 $SENDER"
expect_chat "Modular Router: $SENDER in slot 0"
# A directional module with no direction has no target at all (upstream
# `setupTargets` returns empty), so it never touches the buffer.
expect_info 76 100 0 "module 0 at 76,100,0: $SENDER dir=none target=none"
say "modularrouters install 78 100 0 0 $VOID"
expect_chat "Modular Router: $VOID in slot 0"
say "modularrouters filter 78 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
expect_info 78 100 0 "module 0 at 78,100,0: $VOID dir=none target=none filter whitelist minecraft:dirt"

for x in 72 74 76 78; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl wait 4
for x in 72 74 76 78; do
    echo "  $x,100,0 buffer before: $(count "$x" 100 0 minecraft:stone) stone"
done
ctl wait 300 >/dev/null
gone=$(count 72 100 0 minecraft:stone)
kept=$(count 74 100 0 minecraft:stone)
untouched=$(count 76 100 0 minecraft:stone)
filtered=$(count 78 100 0 minecraft:stone)
echo "  Q1 (void, no augment): $gone left of 8"
echo "  Q2 (void + regulator 3): $kept left of 8"
echo "  Q3 (sender, no target): $untouched left of 8"
echo "  Q4 (void, whitelist dirt): $filtered left of 8"
[ "$gone" = 0 ] || fail "the void module left $gone item(s) in the buffer, not 0"
[ "$kept" = 3 ] || fail "the regulated void module left $kept item(s), not the 3 it must keep"
[ "$untouched" = 8 ] || fail "the sender with no target left $untouched item(s) in the buffer, not all 8"
[ "$filtered" = 8 ] || fail "the void module whose whitelist omits stone destroyed $((8 - filtered)) item(s)"
# An empty buffer is no operation, not a failure.
ctl command "data merge block 72 100 0 {Items:[]}" >/dev/null
ctl wait 40 >/dev/null
[ "$(count 72 100 0 minecraft:stone)" = 0 ] || fail "the emptied router's buffer came back"

echo "== R: the Sender Mk2 — a selected container, twenty-four blocks, no scan =="
# `SenderModule2 implements IRangedModule, ITargetedModule` and its compiled half
# (`CompiledSenderModule2`) overrides only which handler the Mk1 insert writes to:
# the block the player selected, through the face they clicked. The reach is
# `sender2BaseRange` 24 (`sender2MaxRange` 48 with Range Augments). Three rigs:
#   A (80,100,0)  Mk2 with the chest 80,100,-10 selected by sneak right-click
#   B (82,100,0)  the same Mk2 with NO target, chest ten north (a scan would find it)
#   C (84,100,0)  a target 25 blocks out: nothing at range 24, +1/operation at 25
for x in 80 82 84; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 80 -10 minecraft:chest
block_at 82 -10 minecraft:chest
block_at 84 -25 minecraft:chest
ctl wait 6

# R1: the target is selected with the module in hand (sneak right-click, the same
# `TargetedModuleAdapter` path as the Puller Mk2), then the module is installed by
# right-clicking the router and carries the selected block into the save.
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$SENDER2" 1 >/dev/null || fail "give $SENDER2 failed (is the sender Mk2 in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$SENDER2" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$SENDER2 is not in the inventory after give ($held)"
ctl select "$SENDER2" >/dev/null || fail "no sender Mk2 in the hotbar"
# Hosted timing (run 50054850672): the sneak right-click can miss silently -
# `ctl interact` answers ok but the game never sees the click after a
# teleport - and the target-set reply then never arrives. Re-aim and click
# again, up to three times; the assertion stays the exact reply.
targeted=false
for _try in 1 2 3; do
    ctl tp 80.5 100 -8.5 >/dev/null
    ctl look-at-block 80 100 -10 up >/dev/null
    ctl wait 3
    ctl key shift down >/dev/null
    ctl wait 2 >/dev/null
    interact_retry 80 100 -10 up >/dev/null || true
    ctl key shift up >/dev/null
    ctl wait 4
    if wait_chat "Modular Router: target set: block at 80,100,-10" "Modular Router: target set" 2; then
        targeted=true
        break
    fi
    ctl close >/dev/null 2>&1 || true
done
[ "$targeted" = true ] || fail "the sneak right-click never set the Mk2's target"
screen=$(ctl screen | jq -r '.screen // "unknown"')
echo "  after the sneak right-click the screen is '$screen' (the module took the click)"
[ "$screen" = "playing" ] || fail "the sneak right-click opened '$screen': the chest took the click, not the module"
ctl tp 80.5 100 2.5 >/dev/null
ctl look-at-block 80 100 0 south >/dev/null
ctl wait 3
# Hosted timing (run 49720617928): the install click registered (ctl true)
# but installed nothing — the held stack had not synced server-side yet.
# Click, verify by readout, re-click while slot 0 is still empty; the
# expect_info below still asserts the exact line.
for _try in 1 2 3; do
    interact_retry 80 100 0 south >/dev/null || fail "the right-click that installs the Mk2 failed"
    ctl wait 4
    say "modularrouters info 80 100 0"
    wait_chat "module 0 at 80,100,0:" "module [0-9]+ at 80,100,0:" 6 && break
done
expect_info 80 100 0 "module 0 at 80,100,0: $SENDER2 dir=none target=none at=80,100,-10 range=24"

# R2/R3 first, while every buffer is still empty (a sender left running while it
# is configured would move its own evidence): rig B by command, rig C by command
# and a target 25 blocks out.
say "modularrouters install 82 100 0 0 $SENDER2"
expect_chat "Modular Router: $SENDER2 in slot 0"
say "modularrouters direction 82 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
expect_info 82 100 0 "module 0 at 82,100,0: $SENDER2 dir=front target=north range=24"
say "modularrouters install 84 100 0 0 $SENDER2"
expect_chat "Modular Router: $SENDER2 in slot 0"
say "modularrouters target 84 100 0 0 84,100,-25"
expect_chat "Modular Router: slot 0 targets the inventory at 84,100,-25"
expect_info 84 100 0 "module 0 at 84,100,0: $SENDER2 dir=none target=none at=84,100,-25 range=24"

for x in 80 82 84; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl wait 4
for x in 80 82 84; do
    echo "  $x,100,0 buffer before: $(count "$x" 100 0 minecraft:stone) stone"
done
# Fifteen operations at this pin's 20-tick interval (`ctl wait 100` is five).
ctl wait 300 >/dev/null
sent=$(count 80 100 -10 minecraft:stone)
kept=$(count 82 100 0 minecraft:stone)
out_of_range=$(count 84 100 0 minecraft:stone)
echo "  R1 (Mk2 with the chest selected): the chest holds $sent, the buffer $(count 80 100 0 minecraft:stone)"
echo "  R2 (the same Mk2, no target): the buffer holds $kept, its chest $(count 82 100 -10 minecraft:stone)"
echo "  R3 (target 25 blocks out, range 24): the buffer holds $out_of_range, the chest $(count 84 100 -25 minecraft:stone)"
[ "$sent" = 8 ] || fail "the selected Mk2 delivered $sent of the buffer's 8 into the chest"
[ "$(count 80 100 0 minecraft:stone)" = 0 ] || fail "the selected Mk2 left $(count 80 100 0 minecraft:stone) in the buffer"
[ "$kept" = 8 ] || fail "an unselected Mk2 sent $(( 8 - kept )) item(s): it is scanning, not using a target"
[ "$(count 82 100 -10 minecraft:stone)" = 0 ] || fail "an unselected Mk2 filled the chest along its facing"
[ "$out_of_range" = 8 ] || fail "a target 25 blocks out sent $(( 8 - out_of_range )) item(s) at range=24"
[ "$(count 84 100 -25 minecraft:stone)" = 0 ] || fail "a target 25 blocks out took items at range=24"

# R4: the reach boundary itself. One Range Up augment (sender2MaxRange 48 allows
# 24 of them) takes the Mk2 from 24 to 25 blocks, and the chest 25 out receives
# exactly one item per operation.
say "modularrouters augment 84 100 0 0 add range_up"
expect_chat "Modular Router: installed modularrouters:range_up_augment (1 in module 0"
expect_info 84 100 0 "module 0 at 84,100,0: $SENDER2 dir=none target=none at=84,100,-25 range=25 augments range_up"
sample_steps 84 -25 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "a target 25 blocks out sent $STEPS operation(s) at range=25"
delivered=$(count 84 100 -25 minecraft:stone)
left=$(count 84 100 0 minecraft:stone)
# The two reads are not atomic: an operation landing between them reads as
# delivered 7 / buffer 0 instead of 7 / 1 and failed run 49936213878. Re-read
# the pair until it conserves the buffer's 8; a real loss never balances.
for _ in $(seq 1 10); do
    [ $(( delivered + left )) -eq 8 ] && break
    ctl wait 2 >/dev/null
    delivered=$(count 84 100 -25 minecraft:stone)
    left=$(count 84 100 0 minecraft:stone)
done
echo "  after one Range Up augment (range=25): the chest holds $delivered, the buffer $left"
[ "$delivered" -ge 3 ] || fail "only $delivered item(s) reached the chest at range=25"
[ "$left" = $(( 8 - delivered )) ] || fail "the buffer holds $left after delivering $delivered of 8"
ctl command "clear @s" >/dev/null

echo "== S: the sender-side regulator amount — a send tops the target up to it =="
# `CompiledSenderModule1.execute` reads `getRegulationAmount()` too: it counts the
# target's matching items (up to the amount) and sends
# `min(itemsPerTick, amount − existing)`, nothing once the target holds the amount.
# Four rigs, each a router with eight stone written into its buffer after every
# module is configured (an empty buffer moves nothing while the rig is set up):
#   S1 (80,100,8)  Sender Mk1 + Regulator Augment, amount 10; chest 6 -> 10, buffer 4
#   S2 (82,100,8)  the same Sender with NO augment; chest 6 -> 14, buffer 0
#   S3 (84,100,8)  Sender Mk1 + augment, amount 10; chest already 10 -> nothing
#   S4 (78,100,8)  Sender Mk2 + augment, amount 10; its selected chest 6 -> 10, buffer 4
S1=80; S2=82; S3=84; S4=78
for x in $S1 $S2 $S3 $S4; do block_at "$x" 8 "$ROUTER[facing=north]"; done
for x in $S1 $S2 $S3; do block_at "$x" 6 minecraft:chest; done
block_at "$S4" -2 minecraft:chest
ctl wait 6

for x in $S1 $S2 $S3; do
    say "modularrouters install $x 100 8 0 $SENDER"
    expect_chat "Modular Router: $SENDER in slot 0" || fail "the Sender Mk1 did not install at $x,100,8"
    say "modularrouters direction $x 100 8 0 front"
    expect_chat "Modular Router: slot 0 points front" || fail "the Sender at $x,100,8"
done
for x in $S1 $S3; do
    say "modularrouters augment $x 100 8 0 add regulator"
    expect_chat "Modular Router: installed modularrouters:regulator_augment" \
        || fail "the Regulator Augment did not install at $x,100,8"
    say "modularrouters regulate $x 100 8 0 10"
    expect_chat "Modular Router: module 0 leaves 10 item(s)" \
        || fail "the amount was not saved at $x,100,8"
done
expect_info "$S1" 100 8 "module 0 at $S1,100,8: $SENDER dir=front target=north range=8 regulate=10 augments regulator"
expect_info "$S2" 100 8 "module 0 at $S2,100,8: $SENDER dir=front target=north range=8 filter blacklist none"
# S4: the targeted sender, whose target is the chest ten blocks north.
say "modularrouters install $S4 100 8 0 $SENDER2"
expect_chat "Modular Router: $SENDER2 in slot 0" || fail "the Sender Mk2 did not install at $S4,100,8"
say "modularrouters target $S4 100 8 0 $S4,100,-2"
expect_chat "Modular Router: slot 0 targets the inventory at $S4,100,-2" || fail "S4's target"
say "modularrouters augment $S4 100 8 0 add regulator"
expect_chat "Modular Router: installed modularrouters:regulator_augment" || fail "S4's augment"
say "modularrouters regulate $S4 100 8 0 10"
expect_chat "Modular Router: module 0 leaves 10 item(s)" || fail "S4's amount"
expect_info "$S4" 100 8 "module 0 at $S4,100,8: $SENDER2 dir=none target=none at=$S4,100,-2 range=24 regulate=10 augments regulator"

# The chests' contents are set after the modules exist and before any buffer does.
ctl container "$S1" 100 6 minecraft:stone 6 >/dev/null
ctl container "$S2" 100 6 minecraft:stone 6 >/dev/null
ctl container "$S3" 100 6 minecraft:stone 10 >/dev/null
ctl container "$S4" 100 -2 minecraft:stone 6 >/dev/null
# Read *before* the buffers are written: a running sender moves items the moment it
# has a buffer to move, so a `before` taken after the write is already an operation
# old (the lesson of phase R).
echo "  S1/S2/S3 chests before: $(count "$S1" 100 6 minecraft:stone) / $(count "$S2" 100 6 minecraft:stone) / $(count "$S3" 100 6 minecraft:stone); S4's chest $(count "$S4" 100 -2 minecraft:stone)"
for x in $S1 $S2 $S3 $S4; do
    ctl command "data merge block $x 100 8 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl wait 4
ctl wait 300 >/dev/null
s1_chest=$(count "$S1" 100 6 minecraft:stone)
s1_buffer=$(count "$S1" 100 8 minecraft:stone)
s2_chest=$(count "$S2" 100 6 minecraft:stone)
s2_buffer=$(count "$S2" 100 8 minecraft:stone)
s3_chest=$(count "$S3" 100 6 minecraft:stone)
s3_buffer=$(count "$S3" 100 8 minecraft:stone)
s4_chest=$(count "$S4" 100 -2 minecraft:stone)
s4_buffer=$(count "$S4" 100 8 minecraft:stone)
echo "  S1 (Mk1 + regulator 10, target at 6): the chest holds $s1_chest, the buffer $s1_buffer"
echo "  S2 (the same Mk1, no augment):         the chest holds $s2_chest, the buffer $s2_buffer"
echo "  S3 (Mk1 + regulator 10, target at 10): the chest holds $s3_chest, the buffer $s3_buffer"
echo "  S4 (Mk2 + regulator 10, target at 6):  the chest holds $s4_chest, the buffer $s4_buffer"
[ "$s1_chest" = 10 ] || fail "the regulated Mk1 sent $(( s1_chest - 6 )) item(s) into a chest of six, not the four that fill it to the amount of ten"
[ "$s1_buffer" = 4 ] || fail "the regulated Mk1's buffer holds $s1_buffer after filling the target to ten, not 4"
[ "$s2_chest" = 14 ] || fail "the un-augmented Mk1's chest holds $s2_chest, not all fourteen (6 + 8): the amount is not the augment's"
[ "$s2_buffer" = 0 ] || fail "the un-augmented Mk1 kept $s2_buffer in its buffer"
[ "$s3_chest" = 10 ] && [ "$s3_buffer" = 8 ] \
    || fail "a target already holding the amount took $(( s3_chest - 10 )) item(s) (buffer $s3_buffer): the send must stop at ten"
[ "$s4_chest" = 10 ] || fail "the regulated Mk2's selected chest holds $s4_chest, not ten"
[ "$s4_buffer" = 4 ] || fail "the regulated Mk2's buffer holds $s4_buffer, not 4"
# The reply names the place the amount is kept: a send's floor is its target. And
# setting the amount it already has answers so, instead of claiming no augment.
say "modularrouters regulate $S1 100 8 0 11"
expect_chat "Modular Router: module 0 leaves 11 item(s) in the target" \
    || fail "a sender's regulate reply should name its target"
say "modularrouters regulate $S1 100 8 0 11"
expect_chat "Modular Router: module 0 already leaves 11 item(s) in the target" \
    || fail "re-setting the same amount should say it is already set"
ctl command "clear @s" >/dev/null

echo "== T: the Dropper Module — the buffer is thrown into the block its direction names =="
# `CompiledDropperModule.execute` tests the filter and the regulation amount, takes
# `min(getItemsPerTick, count − getRegulationAmount())` out of the router's **own
# buffer**, spawns that stack as an item entity at the middle of the block in the
# module's direction 0.2 blocks back toward the router with no velocity, and takes
# the items out of the buffer only then. Four rigs, every module installed and
# configured **before** any stone is written (a running dropper would throw its own
# evidence), then fifteen operations (300 ticks at the 20-tick interval):
#   90  dropper, dir=front (north)        8 stone -> buffer 0, 8 stone on the floor north
#   92  a Void Module                     8 stone -> buffer 0, 0 on the floor (the differential)
#   94  dropper, whitelist minecraft:dirt 8 stone -> buffer 8, 0 on the floor (the filter)
#   96  dropper + Regulator Augment, 3    8 stone -> buffer 3, 5 on the floor (the floor)
for x in 90 92 94 96; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
# The rigs stand east of the arena: stand beside them so their chunks are the ones
# the server ticks (a block entity five chunks from the player is not simulated).
ctl tp 93.5 100 2.5 >/dev/null
ctl wait 10
# A dropped item is counted from the world, not from the router, so stale entities
# would read as this phase's: clear every item entity in the End first (the arena's
# own `kill` ran before these rigs existed) and prove the baseline is empty below.
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl wait 6
# The drop needs a floor under it (an item thrown over the void falls out of the
# world) and clear air where it lands, so both are asserted before the rigs run.
for x in 90 92 94 96; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the dropper rig at $x,100,0 has no floor: $(state "$x" 99 0)"
    [ "$(state "$x" 100 -1)" = "minecraft:air" ] \
        || fail "the drop block at $x,100,-1 is not air: $(state "$x" 100 -1)"
done

say "modularrouters install 90 100 0 0 $DROPPER"
expect_chat "Modular Router: $DROPPER in slot 0"
say "modularrouters direction 90 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
expect_info 90 100 0 "module 0 at 90,100,0: $DROPPER dir=front target=north filter blacklist none"
say "modularrouters install 92 100 0 0 $VOID"
expect_chat "Modular Router: $VOID in slot 0"
say "modularrouters install 94 100 0 0 $DROPPER"
expect_chat "Modular Router: $DROPPER in slot 0"
say "modularrouters direction 94 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters filter 94 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters install 96 100 0 0 $DROPPER"
expect_chat "Modular Router: $DROPPER in slot 0"
say "modularrouters direction 96 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters augment 96 100 0 0 add regulator"
expect_chat "Modular Router: installed modularrouters:regulator_augment (1 in module 0"
say "modularrouters regulate 96 100 0 0 3"
expect_chat "Modular Router: module 0 leaves 3 item(s) in the source"
expect_info 96 100 0 "module 0 at 96,100,0: $DROPPER dir=front target=north regulate=3 augments regulator"

for x in 90 92 94 96; do
    echo "  $x,100,-1 before: $(thrown "$x" minecraft:stone) stone on the ground"
done
for x in 90 92 94 96; do
    [ "$(thrown "$x" minecraft:stone)" = 0 ] \
        || fail "the rig at $x,100,0 already has $(thrown "$x" minecraft:stone) stone on the ground before it ran"
done
for x in 90 92 94 96; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl wait 4
for x in 90 92 94 96; do
    echo "  $x,100,0 buffer before: $(count "$x" 100 0 minecraft:stone) stone"
done
ctl wait 300 >/dev/null
flung=$(thrown 90 minecraft:stone)
flung_buffer=$(count 90 100 0 minecraft:stone)
void_buffer=$(count 92 100 0 minecraft:stone)
void_ground=$(thrown 92 minecraft:stone)
filtered_buffer=$(count 94 100 0 minecraft:stone)
filtered_ground=$(thrown 94 minecraft:stone)
kept_buffer=$(count 96 100 0 minecraft:stone)
kept_ground=$(thrown 96 minecraft:stone)
echo "  T1 (dropper, dir=front):        buffer $flung_buffer, $flung stone on the floor north"
echo "  T2 (void module):               buffer $void_buffer, $void_ground on the floor (the differential)"
echo "  T3 (dropper, whitelist dirt):   buffer $filtered_buffer, $filtered_ground on the floor (the filter)"
echo "  T4 (dropper + regulator 3):     buffer $kept_buffer, $kept_ground on the floor (the floor)"
[ "$flung_buffer" = 0 ] || fail "the dropper left $flung_buffer item(s) in the buffer, not 0"
[ "$flung" = 8 ] || fail "the dropper threw $flung of the buffer's 8 stone into the block north of it"
[ "$void_buffer" = 0 ] || fail "the void module left $void_buffer item(s) in its buffer"
[ "$void_ground" = 0 ] || fail "the void module put $void_ground item(s) on the ground: it destroys, it does not throw"
[ "$filtered_buffer" = 8 ] || fail "the dropper whose whitelist names dirt threw $(( 8 - filtered_buffer )) stone it should have refused"
[ "$filtered_ground" = 0 ] || fail "the dropper whose whitelist names dirt put $filtered_ground stone on the ground"
[ "$kept_buffer" = 3 ] || fail "the regulated dropper kept $kept_buffer item(s), not the 3 its amount reserves"
[ "$kept_ground" = 5 ] || fail "the regulated dropper threw $kept_ground item(s), not the 5 above its amount"
# The dropped items are the world's now: take them out before the later phases.
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== U: the Vacuum Module — it fills the buffer from the dropped items in its reach =="
# `CompiledVacuumModule.handleItemMode`: a box of `new AABB(centre).inflate(range)`
# around the router — `dir=none` centres it on the router's own block ("operates in
# all directions by default"), a direction centres it `range + 1` blocks out — and
# every ItemEntity in it that has no pickup delay, whose stack is the **buffer's own
# item** (or any item while the buffer is empty) and which the filter accepts, one
# operation moving `getItemsPerTick` of it. Six rigs, every module installed and
# configured **before** the stone is summoned (a running vacuum would eat its own
# evidence), then fifteen operations (300 ticks at the 20-tick interval):
#   102  vacuum, stone five blocks north (inside the reach)  -> buffer 8, 0 left
#   110  vacuum, whitelist minecraft:dirt                    -> buffer 0, 8 left (the filter)
#   118  the same vacuum ONE BLOCK PAST the reach (seven)    -> buffer 0, 8 left (the reach)
#   126  vacuum whose buffer already holds 8 dirt            -> buffer 8 dirt, 8 stone left
#   134  vacuum + Regulator Augment, amount 3                -> buffer 3, 5 left (the cap)
#   142  vacuum whose buffer is **full** (64), 64 stone in its reach -> buffer 64, 64 left:
#        nothing to collect, so the operation must read no entity at all
#        (NikitaMGrimm's review: a full buffer used to resolve every drop before
#        asking whether it had room)
# The stone is summoned as single items at one point, which merge into one entity
# of the count: `ground` sums the stacks, never the entities.
for x in 102 110 118 126 134 142; do block_at "$x" 3 "$ROUTER[facing=north]"; done
block_at 118 4 "$ROUTER[facing=north]"
ctl wait 6
ctl tp 118.5 100 10.5 >/dev/null
ctl wait 10
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl wait 6
for x in 102 110 118 126 134 142; do
    [ "$(state "$x" 99 3)" = "minecraft:stone" ] \
        || fail "the vacuum rig at $x,100,3 has no floor: $(state "$x" 99 3)"
    [ "$(state "$x" 100 -3)" = "minecraft:air" ] \
        || fail "the drop block at $x,100,-3 is not air: $(state "$x" 100 -3)"
    [ "$(ground "$x" -3 minecraft:stone)" = 0 ] \
        || fail "the rig at $x,100,3 already has $(ground "$x" -3 minecraft:stone) stone on the ground"
done
[ "$(state 118 99 4)" = "minecraft:stone" ] || fail "the rig at 118,100,4 has no floor"
[ "$(ground 118 -3 minecraft:stone)" = 0 ] \
    || fail "the rig at 118,100,4 already has stone on the ground"

say "modularrouters install 102 100 3 0 $VACUUM"
expect_chat "Modular Router: $VACUUM in slot 0"
expect_info 102 100 3 "module 0 at 102,100,3: $VACUUM dir=none target=none range=6 filter blacklist none"
say "modularrouters install 110 100 3 0 $VACUUM"
expect_chat "Modular Router: $VACUUM in slot 0"
say "modularrouters filter 110 100 3 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters install 118 100 4 0 $VACUUM"
expect_chat "Modular Router: $VACUUM in slot 0"
expect_info 118 100 4 "module 0 at 118,100,4: $VACUUM dir=none target=none range=6"
say "modularrouters install 126 100 3 0 $VACUUM"
expect_chat "Modular Router: $VACUUM in slot 0"
say "modularrouters install 134 100 3 0 $VACUUM"
expect_chat "Modular Router: $VACUUM in slot 0"
say "modularrouters augment 134 100 3 0 add regulator"
expect_chat "Modular Router: installed modularrouters:regulator_augment (1 in module 0"
say "modularrouters regulate 134 100 3 0 3"
expect_chat "Modular Router: module 0 caps the buffer at 3 item(s)"
expect_info 134 100 3 "module 0 at 134,100,3: $VACUUM dir=none target=none range=6 regulate=3 augments regulator"
say "modularrouters install 142 100 3 0 $VACUUM"
expect_chat "Modular Router: $VACUUM in slot 0"
expect_info 142 100 3 "module 0 at 142,100,3: $VACUUM dir=none target=none range=6"
# Rig U4's buffer holds eight dirt before the stone lands: a non-empty buffer
# collects only its own item (`ItemStack.isSameItemSameComponents`). Rig U6's
# buffer holds a full stack of stone, so it has no room and must not look.
ctl command "data merge block 126 100 3 {Items:[{Slot:0b,id:\"minecraft:dirt\",count:8}]}" >/dev/null
ctl command "data merge block 142 100 3 {Items:[{Slot:0b,id:\"minecraft:stone\",count:64}]}" >/dev/null
ctl wait 4
for x in 102 110 118 126 134; do
    for _ in 1 2 3 4 5 6 7 8; do
        ctl command "execute in minecraft:the_end run summon minecraft:item $x.5 100.3 -2.5 {Item:{id:\"minecraft:stone\",count:1}}" >/dev/null
    done
done
for _ in $(seq 1 64); do
    ctl command "execute in minecraft:the_end run summon minecraft:item 142.5 100.3 -2.5 {Item:{id:\"minecraft:stone\",count:1}}" >/dev/null
done
ctl wait 20
for x in 102 110 118 126 134 142; do
    echo "  $x,100,-3 before: $(ground "$x" -3 minecraft:stone) stone on the ground"
done
[ "$(count 126 100 3 minecraft:dirt)" = 8 ] || fail "rig U4's buffer does not hold the eight dirt it was written with"
[ "$(count 142 100 3 minecraft:stone)" = 64 ] || fail "rig U6's buffer does not hold the 64 stone it was written with"
ctl wait 300 >/dev/null
filled=$(count 102 100 3 minecraft:stone)
filled_left=$(ground 102 -3 minecraft:stone)
filtered=$(count 110 100 3 minecraft:stone)
filtered_left=$(ground 110 -3 minecraft:stone)
past=$(count 118 100 4 minecraft:stone)
past_left=$(ground 118 -3 minecraft:stone)
held=$(count 126 100 3 minecraft:stone)
held_dirt=$(count 126 100 3 minecraft:dirt)
held_left=$(ground 126 -3 minecraft:stone)
capped=$(count 134 100 3 minecraft:stone)
capped_left=$(ground 134 -3 minecraft:stone)
full=$(count 142 100 3 minecraft:stone)
full_left=$(ground 142 -3 minecraft:stone)
echo "  U1 (vacuum, stone inside the reach): buffer $filled, $filled_left left on the ground"
echo "  U2 (vacuum, whitelist dirt):         buffer $filtered, $filtered_left left (the filter)"
echo "  U3 (one block past the reach):       buffer $past, $past_left left (the reach)"
echo "  U4 (buffer holds dirt):              buffer $held stone / $held_dirt dirt, $held_left left"
echo "  U5 (vacuum + regulator 3):           buffer $capped, $capped_left left (the cap)"
echo "  U6 (vacuum with a full buffer):      buffer $full, $full_left left (nothing to collect)"
[ "$filled" = 8 ] || fail "the vacuum collected $filled of the 8 stone in its reach"
[ "$filled_left" = 0 ] || fail "the vacuum left $filled_left stone on the ground inside its reach"
[ "$filtered" = 0 ] || fail "the vacuum whose whitelist names dirt collected $filtered stone it should have refused"
[ "$filtered_left" = 8 ] || fail "the vacuum whose whitelist names dirt left $filtered_left of the 8 stone it should have ignored"
[ "$past" = 0 ] || fail "the vacuum one block past its reach collected $past stone"
[ "$past_left" = 8 ] || fail "the vacuum one block past its reach left $past_left of the 8 stone"
[ "$held" = 0 ] || fail "a vacuum whose buffer holds dirt collected $held stone of another item"
[ "$held_dirt" = 8 ] || fail "rig U4's buffer lost its eight dirt ($held_dirt)"
[ "$held_left" = 8 ] || fail "rig U4 took $(( 8 - held_left )) stone out of its 8, but its buffer holds dirt"
[ "$capped" = 3 ] || fail "the regulated vacuum's buffer holds $capped item(s), not the 3 its amount caps it at"
[ "$capped_left" = 5 ] || fail "the regulated vacuum left $capped_left on the ground, not the 5 above its amount"
[ "$full" = 64 ] || fail "the full-buffer vacuum's buffer holds $full, not the 64 it was written with"
[ "$full_left" = 64 ] || fail "the full-buffer vacuum moved $(( 64 - full_left )) of the 64 stone it has no room for"
# The collected items are the router's now; the rest is the world's, and the later
# phases count items of their own.
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== V: the Flinger Module — the buffer thrown along the module's own aim =="
# `CompiledFlingerModule extends CompiledDropperModule`: the operation, filter,
# count and regulation amount are the dropper's, and the only rule the subclass
# adds is `setupItemVelocity` — the unit aim (`cos(yaw)·cos(pitch)`,
# `sin(pitch)`, `−sin(yaw)·cos(pitch)`) scaled by the saved speed, added to the
# direction's own base (east 0° / north 90° / west 180° / south 270°; ±90° pitch
# for up/down). Six rigs in one row, every module installed and configured
# **before** any stone is written (a running flinger would throw its own
# evidence), then fifteen operations (300 ticks at the 20-tick interval):
#   145  flinger dir=front(east), speed 1 pitch 0 yaw 0  -> 8 past the adjacent block, buffer 0
#   153  the same at speed 0                             -> 8 in the adjacent block (the speed)
#   161  flinger dir=up (base pitch 90), speed 1          -> 8 above the router, none east
#   169  flinger dir=front(east), pitch 90, speed 1       -> 8 adjacent, none in the far column
#   177  flinger dir=front(east), yaw 60, speed 1         -> 8 north of the row
#   185  flinger dir=front(east), whitelist dirt          -> buffer 8, none on the floor
# A stack thrown at one point merges into one item entity of eight, so `column`
# sums the stacks, never the entities.
ctl tp 168.5 100 2.5 >/dev/null
vloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 145 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 185 99 0 | jq -r '.loaded // false')" = true ]; then
        vloaded=true
        break
    fi
done
[ "$vloaded" = true ] || fail "the flinger rigs' chunks never loaded in phase V"
for x in 145 153 161 169 177 185; do block_at "$x" 0 "$ROUTER[facing=east]"; done
ctl wait 6
ctl tp 168.5 100 2.5 >/dev/null
ctl wait 10
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl wait 6
for x in 145 153 161 169 177 185; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the flinger rig at $x,100,0 has no floor: $(state "$x" 99 0)"
    [ "$(state "$(( x + 1 ))" 100 0)" = "minecraft:air" ] \
        || fail "the drop block at $(( x + 1 )),100,0 is not air: $(state "$(( x + 1 ))" 100 0)"
done

say "modularrouters install 145 100 0 0 $FLINGER"
expect_chat "Modular Router: $FLINGER in slot 0"
say "modularrouters direction 145 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters fling 145 100 0 0 1 0 0"
expect_chat "Modular Router: module 0 flings at speed=1 pitch=0 yaw=0"
expect_info 145 100 0 "module 0 at 145,100,0: $FLINGER dir=front target=east fling=speed=1 pitch=0 yaw=0"
say "modularrouters install 153 100 0 0 $FLINGER"
expect_chat "Modular Router: $FLINGER in slot 0"
say "modularrouters direction 153 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
expect_info 153 100 0 "module 0 at 153,100,0: $FLINGER dir=front target=east fling=speed=0 pitch=0 yaw=0"
say "modularrouters install 161 100 0 0 $FLINGER"
expect_chat "Modular Router: $FLINGER in slot 0"
say "modularrouters direction 161 100 0 0 up"
expect_chat "Modular Router: slot 0 points up"
say "modularrouters fling 161 100 0 0 1 0 0"
expect_chat "Modular Router: module 0 flings at speed=1 pitch=0 yaw=0"
expect_info 161 100 0 "module 0 at 161,100,0: $FLINGER dir=up target=up fling=speed=1 pitch=0 yaw=0"
say "modularrouters install 169 100 0 0 $FLINGER"
expect_chat "Modular Router: $FLINGER in slot 0"
say "modularrouters direction 169 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters fling 169 100 0 0 1 90 0"
expect_chat "Modular Router: module 0 flings at speed=1 pitch=90 yaw=0"
expect_info 169 100 0 "module 0 at 169,100,0: $FLINGER dir=front target=east fling=speed=1 pitch=90 yaw=0"
say "modularrouters install 177 100 0 0 $FLINGER"
expect_chat "Modular Router: $FLINGER in slot 0"
say "modularrouters direction 177 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters fling 177 100 0 0 1 0 60"
expect_chat "Modular Router: module 0 flings at speed=1 pitch=0 yaw=60"
expect_info 177 100 0 "module 0 at 177,100,0: $FLINGER dir=front target=east fling=speed=1 pitch=0 yaw=60"
say "modularrouters install 185 100 0 0 $FLINGER"
expect_chat "Modular Router: $FLINGER in slot 0"
say "modularrouters direction 185 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters fling 185 100 0 0 1 0 0"
expect_chat "Modular Router: module 0 flings at speed=1 pitch=0 yaw=0"
say "modularrouters filter 185 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"

for x in 145 153 161 169 177 185; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl wait 4
for x in 145 153 161 169 177 185; do
    echo "  $x,100,0 buffer before: $(count "$x" 100 0 minecraft:stone) stone"
done
ctl wait 300 >/dev/null
flung=$(column 151 153 99.5 102 0 1 minecraft:stone)
flung_near=$(column 146 147 99.5 102 0 1 minecraft:stone)
flung_buffer=$(count 145 100 0 minecraft:stone)
slow=$(column 154 155 99.5 102 0 1 minecraft:stone)
slow_far=$(column 158 161 99.5 102 0 1 minecraft:stone)
slow_buffer=$(count 153 100 0 minecraft:stone)
above=$(column 161 162 100.9 102.5 0 1 minecraft:stone)
above_east=$(column 162 166 99.5 102 0 1 minecraft:stone)
above_buffer=$(count 161 100 0 minecraft:stone)
steep=$(column 170 171 99.5 102 0 1 minecraft:stone)
steep_far=$(column 174 178 99.5 102 0 1 minecraft:stone)
steep_buffer=$(count 169 100 0 minecraft:stone)
swung=$(column 178 184 99.5 102 -8 -1 minecraft:stone)
swung_row=$(column 178 184 99.5 102 0 1 minecraft:stone)
swung_buffer=$(count 177 100 0 minecraft:stone)
refused_ground=$(column 186 192 99.5 102 0 1 minecraft:stone)
refused_buffer=$(count 185 100 0 minecraft:stone)
echo "  V1 (flinger, speed 1 east):        buffer $flung_buffer, $flung past the adjacent block (near $flung_near)"
echo "  V2 (the same at speed 0):          buffer $slow_buffer, $slow in the adjacent block (far $slow_far)"
echo "  V3 (dir=up, base pitch 90):        buffer $above_buffer, $above above the router (east $above_east)"
echo "  V4 (pitch 90 on a horizontal aim): buffer $steep_buffer, $steep adjacent (far $steep_far)"
echo "  V5 (yaw 60 on a horizontal aim):   buffer $swung_buffer, $swung north of the row (in the row $swung_row)"
echo "  V6 (flinger, whitelist dirt):      buffer $refused_buffer, $refused_ground on the floor (the filter)"
[ "$flung" = 8 ] || fail "the flinger threw $flung of its 8 stone past the adjacent block"
[ "$flung_near" = 0 ] || fail "the flinger left $flung_near stone in the adjacent block: the speed did not carry it"
[ "$flung_buffer" = 0 ] || fail "the flinger left $flung_buffer item(s) in its buffer, not 0"
[ "$slow" = 8 ] || fail "the flinger at speed 0 put $slow of its 8 stone in the adjacent block, not the block a dropper uses"
[ "$slow_far" = 0 ] || fail "the flinger at speed 0 carried $slow_far stone past the adjacent block"
[ "$slow_buffer" = 0 ] || fail "the flinger at speed 0 left $slow_buffer item(s) in its buffer, not 0"
[ "$above" = 8 ] || fail "the dir=up flinger put $above of its 8 stone above the router"
[ "$above_east" = 0 ] || fail "the dir=up flinger threw $above_east stone east, along the router's facing"
[ "$above_buffer" = 0 ] || fail "the dir=up flinger left $above_buffer item(s) in its buffer, not 0"
[ "$steep" = 8 ] || fail "the pitch 90 flinger put $steep of its 8 stone back in the adjacent block"
[ "$steep_far" = 0 ] || fail "the pitch 90 flinger carried $steep_far stone along the ground: the pitch did not lift it"
[ "$steep_buffer" = 0 ] || fail "the pitch 90 flinger left $steep_buffer item(s) in its buffer, not 0"
[ "$swung" = 8 ] || fail "the yaw 60 flinger put $swung of its 8 stone north of the row"
[ "$swung_row" = 0 ] || fail "the yaw 60 flinger left $swung_row stone in the row: the yaw did not swing it"
[ "$swung_buffer" = 0 ] || fail "the yaw 60 flinger left $swung_buffer item(s) in its buffer, not 0"
[ "$refused_buffer" = 8 ] || fail "the flinger whose whitelist names dirt threw $(( 8 - refused_buffer )) stone it should have refused"
[ "$refused_ground" = 0 ] || fail "the flinger whose whitelist names dirt put $refused_ground stone on the floor"
# The thrown items are the world's now: take them out before the later phases.
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== W: the Placer Module — one buffered item becomes a block in its direction =="
# `CompiledPlacerModule.execute` is the shortest operation in the mod: it checks the
# regulator floor, `peekBuffer`s **one** item, tests the filter, tries
# `BlockUtil.tryPlaceAsBlock` (an item with a block form, into a state
# `canBeReplaced`) and only then `extractBuffer`s it. `getItemsPerTick` is never
# read — the same rule as `StackAugment.getMaxAugments` giving the placer none.
#
# One destination block therefore takes **one** placement: the next operation finds
# it occupied, `tryPlaceAsBlock` returns null and nothing leaves the buffer. That is
# the artefact's rule, not a harness choice — so every rig below ends at `8 − 1`
# (or at its regulator floor), never at 0, and the count in the buffer is itself the
# proof that one item (not a stack) went per operation.
#
# Nine rigs at x = 201…225, three blocks apart, each a router at (x,100,0) facing
# north, so `dir=front` places into (x,100,-1):
#   201  dir=front, 8 stone           -> one stone block at -1, buffer 7 (then refused)
#   204  the same with no direction   -> buffer 8, target air (the direction)
#   207  dir=front, 8 stick           -> buffer 8, target air (no block form)
#   210  dir=front, whitelist dirt    -> buffer 8, target air (the filter)
#   213  dir=front, Stack Augment     -> the augment is refused; still one per operation
#   216  dir=front, target pre-stone  -> buffer 8, the occupied block unchanged
#   219  dir=up                       -> one block above the router, none north, buffer 7
#   222  dir=front, Regulator 3, 3    -> buffer 3, target air (the floor refuses)
#   225  dir=front, Regulator 3, 4    -> one block, buffer 3 (the floor is left)
for x in 201 204 207 210 213 216 219 222 225; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 213.5 100 2.5 >/dev/null
ctl wait 10
for x in 201 204 207 210 213 219 222 225; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the placer rig at $x,100,0 has no floor: $(state "$x" 99 0)"
    [ "$(state "$x" 100 -1)" = "minecraft:air" ] \
        || fail "the placer target at $x,100,-1 is not air: $(state "$x" 100 -1)"
done
[ "$(state 219 101 0)" = "minecraft:air" ] \
    || fail "the block above the dir=up rig is not air: $(state 219 101 0)"
# The W6 rig's destination already holds a block, so `canBeReplaced` is false before
# the placer ever runs: nothing may be placed and nothing may be consumed.
block_at 216 -1 minecraft:stone
ctl wait 4
[ "$(state 216 100 -1)" = "minecraft:stone" ] \
    || fail "the occupied W6 target is $(state 216 100 -1), not stone"

say "modularrouters install 201 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 201 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
expect_info 201 100 0 "module 0 at 201,100,0: $PLACER dir=front target=north filter blacklist none"
say "modularrouters install 204 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
# No direction: `setupTargets` returns no target for a directional module at NONE,
# so there is nothing to place into and the module does not run at all.
expect_info 204 100 0 "module 0 at 204,100,0: $PLACER dir=none target=none filter blacklist none"
say "modularrouters install 207 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 207 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters install 210 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 210 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters filter 210 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters install 213 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 213 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
# `StackAugment.getMaxAugments` names the Placer, so the augment is refused on the
# module itself — the rule the port unit-tested only by id while the placer was a
# carried kind (the coverage table's `blocked(module-kind)` row).
say "modularrouters augment 213 100 0 0 add stack"
expect_chat "Modular Router: module 0 does not take a stack augment"
expect_info 213 100 0 "module 0 at 213,100,0: $PLACER dir=front target=north filter blacklist none"
say "modularrouters install 216 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 216 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters install 219 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 219 100 0 0 up"
expect_chat "Modular Router: slot 0 points up"
say "modularrouters install 222 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 222 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
# `RegulatorAugment.getMaxAugments` does **not** name the Placer: one fits, and its
# amount is the buffer's floor (`isRegulationOK(router, false)` is `keep < count`).
say "modularrouters augment 222 100 0 0 add regulator"
expect_chat "installed modularrouters:regulator_augment (1 in module 0, 1 of 4 augment slot(s) used)"
say "modularrouters regulate 222 100 0 0 3"
expect_chat "Modular Router: module 0 leaves 3 item(s) in the source"
expect_info 222 100 0 "module 0 at 222,100,0: $PLACER dir=front target=north regulate=3 augments regulator filter blacklist none"
say "modularrouters install 225 100 0 0 $PLACER"
expect_chat "Modular Router: $PLACER in slot 0"
say "modularrouters direction 225 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters augment 225 100 0 0 add regulator"
expect_chat "installed modularrouters:regulator_augment (1 in module 0, 1 of 4 augment slot(s) used)"
say "modularrouters regulate 225 100 0 0 3"
expect_chat "Modular Router: module 0 leaves 3 item(s) in the source"

ctl command "data merge block 201 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
ctl command "data merge block 204 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
ctl command "data merge block 207 100 0 {Items:[{Slot:0b,id:\"minecraft:stick\",count:8}]}" >/dev/null
ctl command "data merge block 210 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
ctl command "data merge block 213 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
ctl command "data merge block 216 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
ctl command "data merge block 219 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
ctl command "data merge block 222 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:3}]}" >/dev/null
ctl command "data merge block 225 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:4}]}" >/dev/null
# Two operations after the write. The *first* one places the block and takes exactly
# one item; the second finds the destination occupied and takes nothing — so an 8
# buffer reads 7, and a placer that took a stack (or a wrongly accepted Stack
# Augment's 2) would read lower.
ctl wait 40 >/dev/null
w1_block=$(state 201 100 -1)
w1_buffer=$(count 201 100 0 minecraft:stone)
w5_block=$(state 213 100 -1)
w5_buffer=$(count 213 100 0 minecraft:stone)
w6_buffer=$(count 216 100 0 minecraft:stone)
echo "  W1 (dir=front): target $w1_block, buffer $w1_buffer after two operations"
echo "  W5 (Stack Augment refused): target $w5_block, buffer $w5_buffer"
echo "  W6 (target pre-filled): buffer $w6_buffer"
[ "$w1_block" = "minecraft:stone" ] || fail "the placer put $w1_block at 201,100,-1, not the buffered stone"
[ "$w1_buffer" = 7 ] || fail "the placer took $(( 8 - w1_buffer )) item(s) for one placement, not one"
[ "$w5_block" = "minecraft:stone" ] || fail "the Stack-Augment-refused placer put $w5_block at 213,100,-1"
[ "$w5_buffer" = 7 ] || fail "the Stack-Augment-refused placer took $(( 8 - w5_buffer )) item(s) for one placement, not one"
[ "$w6_buffer" = 8 ] || fail "the placer moved $(( 8 - w6_buffer )) item(s) into an occupied block"

ctl wait 300 >/dev/null
w1_block=$(state 201 100 -1)
w1_buffer=$(count 201 100 0 minecraft:stone)
w2_block=$(state 204 100 -1)
w2_buffer=$(count 204 100 0 minecraft:stone)
w3_block=$(state 207 100 -1)
w3_buffer=$(count 207 100 0 minecraft:stick)
w4_block=$(state 210 100 -1)
w4_buffer=$(count 210 100 0 minecraft:stone)
w5_block=$(state 213 100 -1)
w5_buffer=$(count 213 100 0 minecraft:stone)
w6_block=$(state 216 100 -1)
w6_buffer=$(count 216 100 0 minecraft:stone)
w7_above=$(state 219 101 0)
w7_north=$(state 219 100 -1)
w7_buffer=$(count 219 100 0 minecraft:stone)
w8_block=$(state 222 100 -1)
w8_buffer=$(count 222 100 0 minecraft:stone)
w9_block=$(state 225 100 -1)
w9_buffer=$(count 225 100 0 minecraft:stone)
echo "  W1 (dir=front, 8 stone):     target $w1_block, buffer $w1_buffer after fifteen operations"
echo "  W2 (dir=none):               target $w2_block, buffer $w2_buffer"
echo "  W3 (8 stick):                target $w3_block, buffer $w3_buffer"
echo "  W4 (whitelist dirt):         target $w4_block, buffer $w4_buffer"
echo "  W5 (Stack Augment refused):  target $w5_block, buffer $w5_buffer"
echo "  W6 (target pre-filled):      target $w6_block, buffer $w6_buffer"
echo "  W7 (dir=up):                 above $w7_above, north $w7_north, buffer $w7_buffer"
echo "  W8 (Regulator 3, 3 stone):   target $w8_block, buffer $w8_buffer"
echo "  W9 (Regulator 3, 4 stone):   target $w9_block, buffer $w9_buffer"
[ "$w1_block" = "minecraft:stone" ] || fail "the placer's block at 201,100,-1 is $w1_block"
[ "$w1_buffer" = 7 ] || fail "the placer left $w1_buffer stone in its buffer, not 7: one block was placed"
[ "$w2_block" = "minecraft:air" ] || fail "a placer with no direction put $w2_block at 204,100,-1"
[ "$w2_buffer" = 8 ] || fail "a placer with no direction moved $(( 8 - w2_buffer )) of its 8 stone"
[ "$w3_block" = "minecraft:air" ] || fail "a placer placed $w3_block from a stick, which has no block form"
[ "$w3_buffer" = 8 ] || fail "a placer moved $(( 8 - w3_buffer )) stick(s), which have no block form"
[ "$w4_block" = "minecraft:air" ] || fail "a placer whose whitelist names dirt placed $w4_block"
[ "$w4_buffer" = 8 ] || fail "a placer whose whitelist names dirt moved $(( 8 - w4_buffer )) stone"
[ "$w5_block" = "minecraft:stone" ] || fail "the placer that refused the Stack Augment put $w5_block at 213,100,-1"
[ "$w5_buffer" = 7 ] || fail "the placer that refused the Stack Augment left $w5_buffer stone, not 7"
[ "$w6_block" = "minecraft:stone" ] || fail "the W6 placer's block at 216,100,-1 is $w6_block"
[ "$w6_buffer" = 8 ] || fail "the W6 placer has $w6_buffer in its buffer, not 8: the occupied block was replaced"
[ "$w7_above" = "minecraft:stone" ] || fail "the dir=up placer put $w7_above above the router, not stone"
[ "$w7_north" = "minecraft:air" ] || fail "the dir=up placer placed $w7_north north as well"
[ "$w7_buffer" = 7 ] || fail "the dir=up placer left $w7_buffer stone in its buffer, not 7"
[ "$w8_block" = "minecraft:air" ] || fail "the regulated placer at its floor put $w8_block at 222,100,-1"
[ "$w8_buffer" = 3 ] || fail "the placer at its floor of 3 holds $w8_buffer stone, not 3"
[ "$w9_block" = "minecraft:stone" ] || fail "the regulated placer above its floor put $w9_block at 225,100,-1"
[ "$w9_buffer" = 3 ] || fail "the placer above its floor left $w9_buffer stone, not 3"
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null

echo "== X: the Breaker Module — the tool, MatchType and filter decide the break =="
# `CompiledBreakerModule.execute` checks `isRegulationOK(router, true)` — the
# **inbound** floor, `amount > buffer count`, the opposite of the placer's — then
# calls `BlockUtil.tryBreakBlock`. That helper prepares the drops with the saved
# pickaxe and breaks only when there are no drops or some drop passes the filter
# (in ITEM mode) / the block item passes it (in BLOCK mode). `MiscEventHandler`
# then sends the drops into the router's buffer; this port uses the pin's
# `LevelRef::block_drops` for the prospective drops and `LevelRef::destroy_block`
# for the break + collected loot.
#
# Nine rigs at x = 241…265, three apart, at y=100 facing north, so `dir=front`
# breaks at (x,100,-1):
#   241  iron pickaxe, stone           -> air, buffer 1 cobblestone
#   244  iron, whitelist dirt          -> stone stays, buffer 0 (the filter)
#   247  iron, glass                   -> air, buffer 0 (no drops + blacklist)
#   250  iron, Regulator 4, 4 stone    -> stone stays, buffer 4 (the floor)
#   253  iron, MatchType BLOCK, list stone -> air, buffer 1 cobblestone
#   256  iron, MatchType BLOCK, list cobble -> stone stays, buffer 0
#   259  stick in the pickaxe slot, diamond ore -> ore stays, buffer 0
#        (`BlockUtil.tryBreakBlock` treats a non-tiered tool as Tiers.STONE, and
#        diamond ore is in #minecraft:incorrect_for_stone_tool)
#   262  iron, MatchType ITEM, list cobble -> air, buffer 1 cobble (opposite of 256)
#   265  iron, dir=none                -> stone stays, buffer 0 (no target)
#   268  iron pickaxe, diamond ore     -> air, buffer 1 diamond (the tier differential)
for x in 241 244 247 250 253 256 259 262 265 268; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 259.5 100 2.5 >/dev/null
ctl wait 10
for x in 241 244 247 250 253 256 259 262 265 268; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the breaker rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done

for x in 241 244 247 250 253 256 259 262 265 268; do
    say "modularrouters install $x 100 0 0 $BREAKER"
    expect_chat "Modular Router: $BREAKER in slot 0"
    # The saved pickaxe is the jar's IPickaxeUser slot; the command stands in for
    # the module screen. The default stone pickaxe is changed on every rig so the
    # drop is deterministic (stone -> cobblestone needs at least a stone pickaxe).
    say "modularrouters pickaxe $x 100 0 0 minecraft:iron_pickaxe"
    expect_chat "Modular Router: module 0 breaks with minecraft:iron_pickaxe"
    if [ "$x" != 265 ]; then
        say "modularrouters direction $x 100 0 0 front"
        expect_chat "Modular Router: slot 0 points front"
    fi
done
# The stick rig keeps a non-tool in the pickaxe slot. Upstream's
# `Tiers.STONE` fallback means a stick can still break stone (the loot table in
# 26.3 has no tool condition), so the differential below uses diamond ore, which
# the stone tier cannot harvest.
say "modularrouters pickaxe 259 100 0 0 minecraft:stick"
expect_chat "Modular Router: module 0 breaks with minecraft:stick"
# MatchType BLOCK tests the block item rather than the drops.
for x in 253 256; do
    say "modularrouters match $x 100 0 0 block"
    expect_chat "Modular Router: module 0 matches block"
done
for x in 244 253 256 262; do
    case $x in
        244) item=minecraft:dirt ;;
        253) item=minecraft:stone ;;
        *)   item=minecraft:cobblestone ;;
    esac
    say "modularrouters filter $x 100 0 0 whitelist $item"
    expect_chat "Modular Router: slot 0 filter updated"
done
# `isRegulationOK(router, true)`: amount 4 > a buffer of 4 is false, so nothing
# breaks on the X4 rig until its buffer falls below the amount.
say "modularrouters augment 250 100 0 0 add regulator"
expect_chat "installed modularrouters:regulator_augment (1 in module 0, 1 of 4 augment slot(s) used)"
say "modularrouters regulate 250 100 0 0 4"
expect_chat "Modular Router: module 0 leaves 4 item(s) in the source"
expect_info 241 100 0 "module 0 at 241,100,0: $BREAKER dir=front target=north pickaxe=minecraft:iron_pickaxe match=item filter blacklist none"
expect_info 253 100 0 "module 0 at 253,100,0: $BREAKER dir=front target=north pickaxe=minecraft:iron_pickaxe match=block filter whitelist minecraft:stone"

# Write X4's buffer FIRST: a breaker with an empty buffer runs on its stone
# while the next command is still being sent (the P3 lesson). With the four
# already in the slot, `amount > count` is false and the target stays put.
ctl command "data merge block 250 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:4}]}" >/dev/null
for x in 241 244 250 253 256 262 265; do block_at "$x" -1 minecraft:stone; done
block_at 247 -1 minecraft:glass
block_at 259 -1 minecraft:diamond_ore
block_at 268 -1 minecraft:diamond_ore
ctl wait 80 >/dev/null

x1_block=$(state 241 100 -1); x1_buffer=$(count 241 100 0 minecraft:cobblestone)
x2_block=$(state 244 100 -1); x2_buffer=$(count 244 100 0 minecraft:stone)
x3_block=$(state 247 100 -1); x3_buffer=$(count 247 100 0 minecraft:glass)
x4_block=$(state 250 100 -1); x4_buffer=$(count 250 100 0 minecraft:stone)
x5_block=$(state 253 100 -1); x5_buffer=$(count 253 100 0 minecraft:cobblestone)
x6_block=$(state 256 100 -1); x6_buffer=$(count 256 100 0 minecraft:stone)
x7_block=$(state 259 100 -1); x7_buffer=$(count 259 100 0 minecraft:diamond)
x8_block=$(state 262 100 -1); x8_buffer=$(count 262 100 0 minecraft:cobblestone)
x9_block=$(state 265 100 -1); x9_buffer=$(count 265 100 0 minecraft:stone)
x10_block=$(state 268 100 -1); x10_buffer=$(count 268 100 0 minecraft:diamond)
echo "  X1 (iron, stone):              block $x1_block, buffer $x1_buffer cobblestone"
echo "  X2 (whitelist dirt):           block $x2_block, buffer $x2_buffer stone"
echo "  X3 (glass, no drops):          block $x3_block, buffer $x3_buffer"
echo "  X4 (Regulator 4, buffer 4):    block $x4_block, buffer $x4_buffer stone"
echo "  X5 (BLOCK, list stone):        block $x5_block, buffer $x5_buffer cobblestone"
echo "  X6 (BLOCK, list cobble):       block $x6_block, buffer $x6_buffer stone"
echo "  X7 (stick, diamond ore):       block $x7_block, buffer $x7_buffer diamond"
echo "  X8 (ITEM, list cobble):        block $x8_block, buffer $x8_buffer cobblestone"
echo "  X9 (dir=none):                 block $x9_block, buffer $x9_buffer stone"
echo "  X10 (iron, diamond ore):       block $x10_block, buffer $x10_buffer diamond"
[ "$x1_block" = "minecraft:air" ] || fail "X1 stone is $x1_block, not air"
[ "$x1_buffer" = 1 ] || fail "X1 buffer holds $x1_buffer cobblestone, not 1"
[ "$x2_block" = "minecraft:stone" ] || fail "X2 stone became $x2_block despite the dirt whitelist"
[ "$x2_buffer" = 0 ] || fail "X2 buffer holds $x2_buffer stone, not 0"
[ "$x3_block" = "minecraft:air" ] || fail "X3 glass is $x3_block, not air (no drops + blacklist)"
[ "$x3_buffer" = 0 ] || fail "X3 buffer holds $x3_buffer glass, not 0"
[ "$x4_block" = "minecraft:stone" ] || fail "X4 broke at its inbound floor of 4: block $x4_block"
[ "$x4_buffer" = 4 ] || fail "X4 buffer holds $x4_buffer stone, not 4"
[ "$x5_block" = "minecraft:air" ] || fail "X5 BLOCK-mode stone is $x5_block, not air"
[ "$x5_buffer" = 1 ] || fail "X5 buffer holds $x5_buffer cobblestone, not 1"
[ "$x6_block" = "minecraft:stone" ] || fail "X6 BLOCK mode broke with a cobble filter: $x6_block"
[ "$x6_buffer" = 0 ] || fail "X6 buffer holds $x6_buffer stone, not 0"
[ "$x7_block" = "minecraft:diamond_ore" ] || fail "X7 stick (stone tier) broke diamond ore: $x7_block"
[ "$x7_buffer" = 0 ] || fail "X7 buffer holds $x7_buffer diamond from a stick break, not 0"
[ "$x8_block" = "minecraft:air" ] || fail "X8 ITEM-mode stone is $x8_block, not air"
[ "$x8_buffer" = 1 ] || fail "X8 buffer holds $x8_buffer cobblestone, not 1"
[ "$x9_block" = "minecraft:stone" ] || fail "X9 broke with dir=none: block $x9_block"
[ "$x9_buffer" = 0 ] || fail "X9 buffer holds $x9_buffer stone, not 0"
[ "$x10_block" = "minecraft:air" ] || fail "X10 iron pickaxe left diamond ore as $x10_block"
[ "$x10_buffer" = 1 ] || fail "X10 buffer holds $x10_buffer diamond, not 1: the tier decides the break"
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
# Phase X teleported out to x=259 to load the breaker arena. The later upgrade
# rigs stand back at x=2/10; a router only ticks in a loaded chunk, so go home
# and let those chunks come back before the remaining phases run.
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

fi
# The older families below Y and AI are skipped too when ONLY=Y: it runs the new
# family after the arena, as its comment says, and a named SELFTEST leg then
# fails at its own inversion instead of an older phase's absolute counts (run
# 49978558050 failed at AI's balance before reaching the filter round robin).
if [ "$ONLY" != Y ]; then
echo "== Y: the Extruder Mk1 — a redstone arm that places and withdraws one block =="
# The brief described a pass-through (stone at -1 ends at -2 with an empty
# buffer). The artefact at a2602434 is NOT that: `CompiledExtruderModule1` is a
# piston-like arm with a distance per face. Powered (default ALWAYS) it places
# one buffered block at `distance + 1`; unpowered it breaks the block at
# `distance` with the module's pickaxe. Five rigs at x = 281…293, three apart,
# facing north so `dir=front` works on the column at (x,100,-1):
#   281  one stone in the buffer, redstone behind the router -> place at -1,
#        buffer empty; remove the signal -> break it back to air, 1 cobble in
#        the buffer (the pass-through is into the world, not a container)
#   284  one stone, no signal from the start -> nothing moves (the power rule)
#   287  powered, whitelist dirt -> filter refuses the stone (the filter)
#   290  distance 1 / diamond ore, stick pickaxe -> stone tier refuses the
#        break; iron pickaxe takes it (the harvest-tier differential)
#   293  powered with dir=none -> no target, nothing moves (the direction)
# The arena's last teleport brought the player home, so load the far row again
# before any setblock: an unloaded chunk silently refuses the fill/setblock.
ctl command "execute in minecraft:the_end run tp @s 287.5 100 2.5" >/dev/null
yloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 281 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 293 99 0 | jq -r '.loaded // false')" = true ]; then
        yloaded=true
        break
    fi
done
[ "$yloaded" = true ] || fail "the extruder rigs' chunks never loaded in phase Y"
for x in 281 284 287 290 293; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 287.5 100 2.5 >/dev/null
ctl wait 10
for x in 281 284 287 290 293; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the extruder rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
for x in 281 284 287 290 293; do
    say "modularrouters install $x 100 0 0 $EXTRUDER1"
    expect_chat "Modular Router: $EXTRUDER1 in slot 0"
    if [ "$x" != 293 ]; then
        say "modularrouters direction $x 100 0 0 front"
        expect_chat "Modular Router: slot 0 points front"
    fi
done
say "modularrouters filter 287 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
# The pickaxe is the jar's IPickaxeUser slot, copied from the Breaker Module by
# its crafting recipe; the command stands in for that component transfer.
say "modularrouters pickaxe 290 100 0 0 minecraft:stick"
expect_chat "Modular Router: module 0 breaks with minecraft:stick"
expect_info 281 100 0 "module 0 at 281,100,0: $EXTRUDER1 dir=front target=north range=16 pickaxe=minecraft:stone_pickaxe filter blacklist none"
# One stone each: the arm can then place exactly one block before its buffer is
# empty, so the count is unambiguous. Written after configuration, before power.
for x in 281 284 287 293; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:1}]}" >/dev/null
done
# Y4's diamond ore is already the retract target; link the arm's distance to 1
# without a full extend cycle, the same /data merge route the other phases use.
block_at 290 -1 minecraft:diamond_ore
ctl command "data merge block 290 100 0 {ExtruderDist:{north:1}}" >/dev/null
ctl wait 40 >/dev/null
[ "$(state 290 100 -1)" = "minecraft:diamond_ore" ] \
    || fail "Y4 the stone-tier stick broke diamond ore: $(state 290 100 -1)"
say "modularrouters pickaxe 290 100 0 0 minecraft:iron_pickaxe"
expect_chat "Modular Router: module 0 breaks with minecraft:iron_pickaxe"
# Power the three extend rigs with a redstone block **behind** the router
# (south, not the extruded north face, which upstream's power read skips).
# 284 is deliberately left unpowered: it is the no-signal differential.
for x in 281 287 293; do block_at "$x" 1 minecraft:redstone_block; done
ctl wait 60 >/dev/null

y1_block=$(state 281 100 -1); y1_buffer=$(count 281 100 0 minecraft:stone)
y2_block=$(state 284 100 -1); y2_buffer=$(count 284 100 0 minecraft:stone)
y3_block=$(state 287 100 -1); y3_buffer=$(count 287 100 0 minecraft:stone)
y4_block=$(state 290 100 -1); y4_buffer=$(count 290 100 0 minecraft:diamond)
y5_block=$(state 293 100 -1); y5_buffer=$(count 293 100 0 minecraft:stone)
echo "  Y1 (powered, 1 stone):        block $y1_block, buffer $y1_buffer stone"
echo "  Y2 (no signal):               block $y2_block, buffer $y2_buffer stone"
echo "  Y3 (dirt whitelist):          block $y3_block, buffer $y3_buffer stone"
echo "  Y4 (iron, distance 1):        block $y4_block, buffer $y4_buffer diamond"
echo "  Y5 (dir=none, powered):       block $y5_block, buffer $y5_buffer stone"
[ "$y1_block" = "minecraft:stone" ] || fail "Y1 the powered extruder placed $y1_block, not stone"
[ "$y1_buffer" = 0 ] || fail "Y1 buffer holds $y1_buffer stone, not 0 (one block went into the world)"
[ "$y2_block" = "minecraft:air" ] || fail "Y2 an unpowered extruder placed $y2_block"
[ "$y2_buffer" = 1 ] || fail "Y2 buffer holds $y2_buffer stone, not 1"
[ "$y3_block" = "minecraft:air" ] || fail "Y3 a dirt whitelist placed $y3_block"
[ "$y3_buffer" = 1 ] || fail "Y3 buffer holds $y3_buffer stone, not 1"
[ "$y4_block" = "minecraft:air" ] || fail "Y4 an iron pickaxe left diamond ore as $y4_block"
[ "$y4_buffer" = 1 ] || fail "Y4 buffer holds $y4_buffer diamond, not 1"
[ "$y5_block" = "minecraft:air" ] || fail "Y5 a dir=none extruder placed $y5_block"
[ "$y5_buffer" = 1 ] || fail "Y5 buffer holds $y5_buffer stone, not 1"
if [ "$SELFTEST" = extruder ]; then
    # Counterfactual: invert the extend assertion. A port that never ran its arm
    # leaves the column air, so this variant must fail on the real port.
    [ "$y1_block" = "minecraft:air" ] \
        || fail "SELFTEST: the powered extruder placed a block, so the check is alive"
fi
# Withdraw Y1: remove the signal; the arm breaks the block it placed and the
# cobble drop lands in the buffer, leaving the column air again.
block_at 281 1 minecraft:air
ctl wait 60 >/dev/null
y1_after=$(state 281 100 -1)
y1_drop=$(count 281 100 0 minecraft:cobblestone)
echo "  Y1 after withdraw:            block $y1_after, buffer $y1_drop cobblestone"
[ "$y1_after" = "minecraft:air" ] || fail "Y1 withdraw left $y1_after, not air"
[ "$y1_drop" = 1 ] || fail "Y1 withdraw put $y1_drop cobble in the buffer, not 1"
for x in 281 287 293; do block_at "$x" 1 minecraft:air; done
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== Y2: the Pushing Augment - the extruder shoves what stands in the block it places =="
# `CompiledExtruderModule1.tryPushEntities` (the Mk2 inherits it): after a
# successful place, every entity whose box intersects the just-placed block's
# cell gets `setDeltaMovement(facing.normal x (0.55 + 0.15 x pushingAugments))`.
# Two identical Extruder Mk1s four blocks apart, each placing one stone into the
# cell a summoned cow occupies: the augmented one sends its cow several blocks,
# the plain one (the base 0.55 shove) keeps its cow within one block, so the
# augment is the difference. A Puller beside them refuses the augment.
for x in 296 302 308; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 302.5 100 2.5 >/dev/null
ctl wait 10
for x in 296 302 308; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the pushing rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
for x in 296 302; do
    say "modularrouters install $x 100 0 0 $EXTRUDER1"
    expect_chat "Modular Router: $EXTRUDER1 in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
say "modularrouters install 308 100 0 0 $PULLER"
expect_chat "Modular Router: $PULLER in slot 0"
# The item, the tag and the command path first; then the module screen's slots
# written straight in (the /data merge route phase N uses), because thirty
# augments by command would be thirty round trips.
ctl give "$PUSHING_AUGMENT" 1 >/dev/null \
    || fail "give $PUSHING_AUGMENT failed (is the augment in this package?)"
ctl wait 3
held=$(ctl inventory | jq -r --arg i "$PUSHING_AUGMENT" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$PUSHING_AUGMENT is not in the inventory after give ($held)"
unzip -p "$HMOD" data/modularrouters/tags/item/augments.json | grep -q "\"$PUSHING_AUGMENT\"" \
    || fail "the package's modularrouters:augments tag does not list $PUSHING_AUGMENT"
echo "  the pushing augment reads back from the inventory and the augments tag lists it"
ctl command "clear @s" >/dev/null
say "modularrouters augment 308 100 0 0 add pushing"
expect_chat "Modular Router: module 0 does not take a pushing augment"
say "modularrouters augment 302 100 0 0 add pushing"
expect_chat "Modular Router: installed $PUSHING_AUGMENT (1 in module 0"
expect_info 302 100 0 "augments pushing"
ctl command "data merge block 302 100 0 {Modules:[{item:\"$EXTRUDER1\",dir:\"front\",whitelist:0b,filter:[],Augments:[{item:\"$PUSHING_AUGMENT\",count:30}]}]}" >/dev/null
ctl wait 4
expect_info 302 100 0 "augments pushing x30"
# A two-tick operation (nine Speed Upgrades) so the place - and its push -
# happens within two ticks of the signal, while the cow is still in the cell.
for x in 296 302; do
    ctl command "data merge block $x 100 0 {Upgrades:[{item:\"modularrouters:speed_upgrade\",count:9}]}" >/dev/null
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:1}]}" >/dev/null
done
ctl wait 4
for x in 296 302; do
    ctl command "execute in minecraft:the_end run summon minecraft:cow $x.5 100 -0.5 {PersistenceRequired:1b}" >/dev/null
done
ctl wait 4
# Both signals in the same instant, so the two cows are measured over the same
# window (a teleporting `block_at` per rig would give the first one longer).
for x in 296 302; do
    reply=$(ctl command "execute in minecraft:the_end run setblock $x 100 1 minecraft:redstone_block")
    case "$reply" in
        *"Changed the block"*) ;;
        *) fail "could not power the extruder at $x,100,0: $reply" ;;
    esac
done
ctl wait 12
y2_plain_z=$(cow_z 296)
y2_aug_z=$(cow_z 302)
[ -n "$y2_plain_z" ] || fail "no cow beside the plain extruder at 296"
[ -n "$y2_aug_z" ] || fail "no cow beside the pushing extruder at 302"
y2_plain_move=$(jq -n --argjson z "$y2_plain_z" '-($z + 0.5)')
y2_aug_move=$(jq -n --argjson z "$y2_aug_z" '-($z + 0.5)')
echo "  the plain extruder's cow moved $y2_plain_move block(s) north, the pushing one $y2_aug_move"
[ "$(jq -n --argjson m "$y2_aug_move" '$m >= 3')" = true ] \
    || fail "the pushing extruder moved its cow $y2_aug_move block(s), not several"
# The base shove is 0.55 a tick and friction stops a cow within ~1.5 blocks
# (measured 1.44); the bound is two so a wandering cow cannot flake it, and the
# differential below is the assertion that the augment is what moved it.
[ "$(jq -n --argjson m "$y2_plain_move" '$m <= 2')" = true ] \
    || fail "the plain extruder moved its cow $y2_plain_move block(s), more than its base shove"
[ "$(jq -n --argjson a "$y2_aug_move" --argjson p "$y2_plain_move" '$a - $p >= 2')" = true ] \
    || fail "the pushing extruder moved its cow $y2_aug_move block(s), the plain one $y2_plain_move: not a differential"
if [ "$SELFTEST" = pushing ]; then
    # Counterfactual: invert the augmented displacement. On the real port the
    # cow is several blocks away, so this variant must fail.
    [ "$(jq -n --argjson m "$y2_aug_move" '$m < 3')" = true ] \
        || fail "SELFTEST: the pushing extruder moved its cow $y2_aug_move block(s), so the check is alive (selftest: must fail)"
fi
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:cow]" >/dev/null
for x in 296 302; do
    ctl command "execute in minecraft:the_end run setblock $x 100 1 minecraft:air" >/dev/null
done
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== Z: the Detector Module — a redstone emission while the buffer passes its filter =="
# `CompiledDetectorModule.execute`: when the router's buffer item passes the
# module's filter it emits the saved level (default 15, weak) in its
# direction; an empty buffer never passes (`Filter.test` is false for an
# empty stack). Five rigs at x = 321…333, three apart, facing north:
#   321  lamp on the output face, 8 stone buffered -> lit, can_emit=true
#   324  a wire pair north -> exactly power 15, then 14 (the exact strength)
#   327  whitelist dirt, 8 stone -> lamp dark (the filter)
#   330  empty buffer -> lamp dark, can_emit still true (the empty buffer)
#   333  strong 7 through a stone block -> the wire beyond reads exactly 7
# The arena's last teleport brought the player home, so load the far row again
# before any setblock: an unloaded chunk silently refuses the fill/setblock.
ctl command "execute in minecraft:the_end run tp @s 327.5 100 2.5" >/dev/null
zloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 321 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 333 99 0 | jq -r '.loaded // false')" = true ]; then
        zloaded=true
        break
    fi
done
[ "$zloaded" = true ] || fail "the detector rigs' chunks never loaded in phase Z"
for x in 321 324 327 330 333; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 321 -1 minecraft:redstone_lamp
block_at 324 -1 minecraft:redstone_wire
block_at 324 -2 minecraft:redstone_wire
block_at 327 -1 minecraft:redstone_lamp
block_at 330 -1 minecraft:redstone_lamp
block_at 333 -1 minecraft:stone
block_at 333 -2 minecraft:redstone_wire
ctl wait 6
ctl tp 327.5 100 2.5 >/dev/null
ctl wait 10
for x in 321 324 327 330 333; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the detector rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
for x in 321 324 327 330 333; do
    say "modularrouters install $x 100 0 0 $DETECTOR"
    expect_chat "Modular Router: $DETECTOR in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
say "modularrouters filter 327 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters detector 333 100 0 0 7 strong"
expect_chat "Modular Router: module 0 emits 7 strong"
expect_info 321 100 0 "module 0 at 321,100,0: $DETECTOR dir=front target=north detect=15 weak filter blacklist none"
expect_info 333 100 0 "module 0 at 333,100,0: $DETECTOR dir=front target=north detect=7 strong filter blacklist none"
# Eight stone in every buffer but the empty rig's, written after configuration
# (the /data merge route the other phases use); then well over five operations.
for x in 321 324 327 333; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl wait 140 >/dev/null

z1_lamp=$(state 321 100 -1); z1_router=$(state 321 100 0)
z2_w1=$(state 324 100 -1); z2_w2=$(state 324 100 -2)
z3_lamp=$(state 327 100 -1)
z4_lamp=$(state 330 100 -1); z4_router=$(state 330 100 0)
z5_wire=$(state 333 100 -2)
echo "  Z1 (lamp, 8 stone):           lamp $z1_lamp, router $z1_router"
echo "  Z2 (wire pair):               $z2_w1 / $z2_w2"
echo "  Z3 (whitelist dirt):          lamp $z3_lamp"
echo "  Z4 (empty buffer):            lamp $z4_lamp, router $z4_router"
echo "  Z5 (strong 7 via stone):      wire $z5_wire"
case "$z1_lamp" in *lit=true*) ;; *) fail "Z1 the lamp on the output face did not light: $z1_lamp" ;; esac
case "$z1_router" in *can_emit=true*) ;; *) fail "Z1 the router does not advertise can_emit: $z1_router" ;; esac
case "$z2_w1" in *power=15*) ;; *) fail "Z2 the first wire does not read the exact default strength 15: $z2_w1" ;; esac
case "$z2_w2" in *power=14*) ;; *) fail "Z2 the second wire does not read 14 (one step of decay): $z2_w2" ;; esac
case "$z3_lamp" in *lit=false*) ;; *) fail "Z3 a dirt whitelist lit the lamp: $z3_lamp" ;; esac
case "$z4_lamp" in *lit=false*) ;; *) fail "Z4 an empty buffer lit the lamp: $z4_lamp" ;; esac
case "$z4_router" in *can_emit=true*) ;; *) fail "Z4 the router with a detector installed does not advertise can_emit: $z4_router" ;; esac
case "$z5_wire" in *power=7*) ;; *) fail "Z5 the wire beyond the stone does not read the exact strong strength 7: $z5_wire" ;; esac
if [ "$SELFTEST" = detector ]; then
    # Counterfactual: invert the lit assertion. A port that never emits leaves
    # the lamp dark, so this variant must fail on the real port.
    case "$z1_lamp" in *lit=false*) ;; *) fail "SELFTEST: the detector lit the lamp, so the check is alive" ;; esac
fi
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AA: the Extruder Mk2 — a camouflaged frame from the ghost template =="
# `CompiledExtruderModule2.execute` extends the Mk1 arm: powered it puts out
# template entries as camouflaged template frames (a non-block entry is a
# spacer), unpowered it takes its own frames back. The buffer and every
# container are untouched — the template is copied, never consumed. Five
# rigs at x = 341…353, three apart, facing north:
#   341  template stone x1, powered, a chest of 8 stone behind the frame
#        cell -> frame at -1 camouflaged stone, chest still 8, buffer
#        empty, template still stone x1 after the placements
#   344  template dirt x1, powered -> frame camouflaged dirt (the template,
#        not a hardcoded block, decides)
#   347  template stone, NO signal from the start -> air (the power rule)
#   350  template stick x1 + stone x1, powered -> air at -1 (the spacer),
#        a stone-camouflaged frame at -2
#   353  dir=none, powered -> air (the direction)
# 341 then loses its signal and its frame is taken back to air.
ctl command "execute in minecraft:the_end run tp @s 347.5 100 2.5" >/dev/null
aaloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 341 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 353 99 0 | jq -r '.loaded // false')" = true ]; then
        aaloaded=true
        break
    fi
done
[ "$aaloaded" = true ] || fail "the extruder Mk2 rigs' chunks never loaded in phase AA"
for x in 341 344 347 350 353; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 341 -2 minecraft:chest
ctl wait 6
ctl tp 347.5 100 2.5 >/dev/null
ctl wait 10
for x in 341 344 347 350 353; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the extruder Mk2 rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
for x in 341 344 347 350 353; do
    say "modularrouters install $x 100 0 0 $EXTRUDER2"
    expect_chat "Modular Router: $EXTRUDER2 in slot 0"
    if [ "$x" != 353 ]; then
        say "modularrouters direction $x 100 0 0 front"
        expect_chat "Modular Router: slot 0 points front"
    fi
done
# The template is the module screen's nine ghost slots upstream; the command
# stands in for them (gap 4), one slot at a time.
say "modularrouters template 341 100 0 0 0 1 minecraft:stone"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:stone x1"
say "modularrouters template 344 100 0 0 0 1 minecraft:dirt"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:dirt x1"
say "modularrouters template 347 100 0 0 0 1 minecraft:stone"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:stone x1"
say "modularrouters template 350 100 0 0 0 1 minecraft:stick"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:stick x1"
say "modularrouters template 350 100 0 0 1 1 minecraft:stone"
expect_chat "Modular Router: module 0 template slot 1 holds minecraft:stone x1"
say "modularrouters template 353 100 0 0 0 1 minecraft:stone"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:stone x1"
expect_info 341 100 0 "module 0 at 341,100,0: $EXTRUDER2 dir=front target=north range=32 template=minecraft:stone x1 filter blacklist none"
ctl container 341 100 -2 minecraft:stone 8 >/dev/null
# Power every rig but 347 (the no-signal differential) with a redstone block
# behind the router (south, not the extruded north face).
for x in 341 344 350 353; do block_at "$x" 1 minecraft:redstone_block; done
ctl wait 100 >/dev/null

aa1_block=$(state 341 100 -1); aa1_buffer=$(count 341 100 0 minecraft:stone); aa1_chest=$(count 341 100 -2 minecraft:stone)
aa1_camo=$(frame_camo 341 -1)
aa2_block=$(state 344 100 -1); aa2_camo=$(frame_camo 344 -1)
aa3_block=$(state 347 100 -1)
aa4_near=$(state 350 100 -1); aa4_far=$(state 350 100 -2); aa4_camo=$(frame_camo 350 -2)
aa5_block=$(state 353 100 -1)
echo "  AA1 (stone template, powered): block $aa1_block, camo [$aa1_camo], buffer $aa1_buffer stone, chest $aa1_chest stone"
echo "  AA2 (dirt template, powered):  block $aa2_block, camo [$aa2_camo]"
echo "  AA3 (no signal):               block $aa3_block"
echo "  AA4 (stick spacer + stone):    -1 $aa4_near, -2 $aa4_far, camo [$aa4_camo]"
echo "  AA5 (dir=none, powered):       block $aa5_block"
case "$aa1_block" in modularrouters:template_frame*) ;; *) fail "AA1 the powered extruder Mk2 placed $aa1_block, not a template frame" ;; esac
case "$aa1_camo" in *minecraft:stone*) ;; *) fail "AA1 the frame does not camouflage stone: [$aa1_camo]" ;; esac
[ "$aa1_buffer" = 0 ] || fail "AA1 buffer holds $aa1_buffer stone, not 0 (the arm never reads the buffer)"
[ "$aa1_chest" = 8 ] || fail "AA1 chest holds $aa1_chest stone, not 8 (the arm reads no container)"
case "$aa2_block" in modularrouters:template_frame*) ;; *) fail "AA2 the dirt-template arm placed $aa2_block, not a template frame" ;; esac
case "$aa2_camo" in *minecraft:dirt*) ;; *) fail "AA2 the frame does not camouflage dirt: [$aa2_camo]" ;; esac
[ "$aa3_block" = "minecraft:air" ] || fail "AA3 an unpowered extruder Mk2 placed $aa3_block"
[ "$aa4_near" = "minecraft:air" ] || fail "AA4 the stick spacer was not stepped over: -1 holds $aa4_near"
case "$aa4_far" in modularrouters:template_frame*) ;; *) fail "AA4 -2 holds $aa4_far, not the stone frame behind the spacer" ;; esac
case "$aa4_camo" in *minecraft:stone*) ;; *) fail "AA4 the far frame does not camouflage stone: [$aa4_camo]" ;; esac
[ "$aa5_block" = "minecraft:air" ] || fail "AA5 a dir=none extruder Mk2 placed $aa5_block"
if [ "$SELFTEST" = extruder2 ]; then
    # Counterfactual: invert the placement assertion. An arm that never
    # extrudes leaves the column air, so this variant must fail on the real
    # port.
    [ "$aa1_block" = "minecraft:air" ] \
        || fail "SELFTEST: the powered extruder Mk2 placed a frame, so the check is alive"
fi
# The template is copied, never consumed: after placing, it still reads the
# same on the module that placed it.
expect_info 341 100 0 "module 0 at 341,100,0: $EXTRUDER2 dir=front target=north range=32 template=minecraft:stone x1 filter blacklist none"
# Withdraw AA1: remove the signal; the arm takes its own frame back. The
# template on the module is unchanged by placing or taking back.
block_at 341 1 minecraft:air
ctl wait 60 >/dev/null
aa1_after=$(state 341 100 -1)
echo "  AA1 after withdraw:            block $aa1_after"
[ "$aa1_after" = "minecraft:air" ] || fail "AA1 withdraw left $aa1_after, not air"
expect_info 341 100 0 "module 0 at 341,100,0: $EXTRUDER2 dir=front target=north range=32 template=minecraft:stone x1 filter blacklist none"
for x in 344 350 353; do block_at "$x" 1 minecraft:air; done
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AB: the Distributor Module — a target list, round robin by default =="
# `CompiledDistributorModule extends CompiledSenderModule2` over a list of up
# to eight selected inventories, sorted nearest-first; the default strategy
# is ROUND_ROBIN pushing (`DistributorSettings.DEFAULT`), so from cursor 0
# the picks alternate far, near, far, near: eight stone split 4/4. Five rigs
# at x = 361…373, three apart, facing north:
#   361  distributor, two sneak-selected chests (-5 near, -9 far), 8 stone
#        buffered -> 4 in each chest, buffer empty (toggle off/on is part of
#        the selection, below)
#   364  a single-target Sender Mk2 beside it, 8 buffered -> all 8 in its own
#        chest only (the differential: one target takes everything)
#   367  distributor set to nearest_first, two chests -> near 8, far 0
#   370  distributor with NO selected target -> buffer keeps its 8, chests 0
#   373  distributor set to pull with a Regulator Augment at 4, two chests
#        of 8 -> the buffer takes 8 and each source keeps its regulated 4
#        (round robin in the pull direction; unregulated it would drain both
#        sources into the buffer: upstream pulls until the buffer is full)
ctl command "execute in minecraft:the_end run tp @s 367.5 100 2.5" >/dev/null
abloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 361 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 373 99 0 | jq -r '.loaded // false')" = true ]; then
        abloaded=true
        break
    fi
done
[ "$abloaded" = true ] || fail "the distributor rigs' chunks never loaded in phase AB"
for x in 361 364 367 370 373; do block_at "$x" 0 "$ROUTER[facing=north]"; done
for x in 361 367 370 373; do
    block_at "$x" -5 minecraft:chest
    block_at "$x" -9 minecraft:chest
done
block_at 364 -5 minecraft:chest
ctl wait 6
for x in 361 364 367 370 373; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the distributor rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
# AB1's targets are selected the jar's way: sneak-right-click each chest with
# the distributor in hand (the chest does not open), install by right-clicking
# the router. The far chest is clicked twice extra — off, then on again — to
# prove the toggle both ways before the list is installed.
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$DISTRIBUTOR" 1 >/dev/null || fail "give $DISTRIBUTOR failed (is the distributor in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$DISTRIBUTOR" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$DISTRIBUTOR is not in the inventory after give ($held)"
sneak_click_chest() { # sneak_click_chest X Z — sneak-right-click the chest at X,100,Z
    ctl tp "$1.5" 100 "$(($2 + 2)).5" >/dev/null
    ctl look-at-block "$1" 100 "$2" up >/dev/null
    ctl select "$DISTRIBUTOR" >/dev/null || fail "no distributor in the hotbar"
    ctl wait 3
    ctl key shift down >/dev/null
    ctl wait 2 >/dev/null
    interact_retry "$1" 100 "$2" up >/dev/null || fail "the sneak right-click on $1,100,$2 failed"
    ctl key shift up >/dev/null
    ctl wait 4
}
sneak_click_chest 361 -5
expect_chat "Modular Router: distributor targets updated"
sneak_click_chest 361 -9
expect_chat "Modular Router: distributor targets updated"
sneak_click_chest 361 -9
expect_chat "Modular Router: distributor targets updated"
sneak_click_chest 361 -9
expect_chat "Modular Router: distributor targets updated"
screen=$(ctl screen | jq -r '.screen // "unknown"')
[ "$screen" = "playing" ] || fail "the sneak right-click opened '$screen': the chest took the click, not the module"
ctl tp 361.5 100 2.5 >/dev/null
ctl look-at-block 361 100 0 south >/dev/null
ctl wait 3
interact_retry 361 100 0 south >/dev/null || fail "the right-click that installs the distributor failed"
ctl wait 4
expect_info 361 100 0 "module 0 at 361,100,0: $DISTRIBUTOR dir=none target=none range=24 targets=361,100,-5|361,100,-9 strategy=round_robin push"
# The other rigs are installed and configured by command while every buffer
# is still empty, so none of them moves its evidence early.
say "modularrouters install 364 100 0 0 $SENDER2"
expect_chat "Modular Router: $SENDER2 in slot 0"
say "modularrouters target 364 100 0 0 364,100,-5"
expect_chat "Modular Router: slot 0 targets the inventory at 364,100,-5"
expect_info 364 100 0 "module 0 at 364,100,0: $SENDER2 dir=none target=none at=364,100,-5 range=24"
say "modularrouters install 367 100 0 0 $DISTRIBUTOR"
expect_chat "Modular Router: $DISTRIBUTOR in slot 0"
say "modularrouters target 367 100 0 0 367,100,-5"
expect_chat "Modular Router: slot 0 targets 1 inventories (added 367,100,-5)"
say "modularrouters target 367 100 0 0 367,100,-9"
expect_chat "Modular Router: slot 0 targets 2 inventories (added 367,100,-9)"
say "modularrouters distributor 367 100 0 0 nearest_first push"
expect_chat "Modular Router: slot 0 distributes nearest_first push"
expect_info 367 100 0 "module 0 at 367,100,0: $DISTRIBUTOR dir=none target=none range=24 targets=367,100,-5|367,100,-9 strategy=nearest_first push"
say "modularrouters install 370 100 0 0 $DISTRIBUTOR"
expect_chat "Modular Router: $DISTRIBUTOR in slot 0"
expect_info 370 100 0 "module 0 at 370,100,0: $DISTRIBUTOR dir=none target=none range=24 targets=none strategy=round_robin push"
say "modularrouters install 373 100 0 0 $DISTRIBUTOR"
expect_chat "Modular Router: $DISTRIBUTOR in slot 0"
say "modularrouters target 373 100 0 0 373,100,-5"
expect_chat "Modular Router: slot 0 targets 1 inventories (added 373,100,-5)"
say "modularrouters target 373 100 0 0 373,100,-9"
expect_chat "Modular Router: slot 0 targets 2 inventories (added 373,100,-9)"
say "modularrouters distributor 373 100 0 0 round_robin pull"
expect_chat "Modular Router: slot 0 distributes round_robin pull"
say "modularrouters augment 373 100 0 0 add regulator"
expect_chat "Modular Router: installed modularrouters:regulator_augment (1 in module 0"
say "modularrouters regulate 373 100 0 0 4"
expect_chat "Modular Router: module 0 leaves 4 item(s) in the source"
expect_info 373 100 0 "module 0 at 373,100,0: $DISTRIBUTOR dir=none target=none range=24 targets=373,100,-5|373,100,-9 strategy=round_robin pull"
ctl command "clear @s" >/dev/null
# Eight stone into the four pushers' buffers (the R route), eight into each
# of the pull rig's sources; then well over eight operations.
for x in 361 364 367 370; do
    ctl command "data merge block $x 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:8}]}" >/dev/null
done
ctl container 373 100 -5 minecraft:stone 8 >/dev/null
ctl container 373 100 -9 minecraft:stone 8 >/dev/null
ctl wait 4
# Echoed, not asserted at exactly 8 (phase R's pattern): a rig's own operation
# tick can fire between its merge and this read and start moving the stack —
# the exact counts after the long wait below are the assertion.
for x in 361 364 367 370; do
    echo "  $x,100,0 buffer before: $(count "$x" 100 0 minecraft:stone) stone"
    [ "$(count "$x" 100 0 minecraft:stone)" != 0 ] \
        || fail "the distributor rig at $x,100,0 took no stone into its buffer (the merge was refused)"
done
ctl wait 300 >/dev/null
ab1_near=$(count 361 100 -5 minecraft:stone); ab1_far=$(count 361 100 -9 minecraft:stone); ab1_buffer=$(count 361 100 0 minecraft:stone)
ab2_chest=$(count 364 100 -5 minecraft:stone); ab2_buffer=$(count 364 100 0 minecraft:stone)
ab3_near=$(count 367 100 -5 minecraft:stone); ab3_far=$(count 367 100 -9 minecraft:stone); ab3_buffer=$(count 367 100 0 minecraft:stone)
ab4_buffer=$(count 370 100 0 minecraft:stone); ab4_near=$(count 370 100 -5 minecraft:stone); ab4_far=$(count 370 100 -9 minecraft:stone)
ab5_buffer=$(count 373 100 0 minecraft:stone); ab5_near=$(count 373 100 -5 minecraft:stone); ab5_far=$(count 373 100 -9 minecraft:stone)
echo "  AB1 (round robin push, 8 buffered): near $ab1_near, far $ab1_far, buffer $ab1_buffer"
echo "  AB2 (Sender Mk2, one target):       its chest $ab2_chest, buffer $ab2_buffer"
echo "  AB3 (nearest first push):           near $ab3_near, far $ab3_far, buffer $ab3_buffer"
echo "  AB4 (no target selected):           buffer $ab4_buffer, near $ab4_near, far $ab4_far"
echo "  AB5 (round robin pull):             buffer $ab5_buffer, near source $ab5_near, far source $ab5_far"
[ "$ab1_near" = 4 ] || fail "AB1 the round-robin distributor left $ab1_near stone in the near chest, not 4"
[ "$ab1_far" = 4 ] || fail "AB1 the round-robin distributor left $ab1_far stone in the far chest, not 4"
[ "$ab1_buffer" = 0 ] || fail "AB1 the distributor kept $ab1_buffer stone in its buffer, not 0"
if [ "$SELFTEST" = distributor ]; then
    # Counterfactual: invert the split assertion. A distributor that never
    # splits leaves the near chest short of 4, so this variant must fail on
    # the real port.
    [ "$ab1_near" != 4 ] \
        || fail "SELFTEST: the near chest holds 4 stone, so the check is alive"
fi
[ "$ab2_chest" = 8 ] || fail "AB2 the single-target Sender Mk2 left $ab2_chest stone in its chest, not 8"
[ "$ab2_buffer" = 0 ] || fail "AB2 the Sender Mk2 kept $ab2_buffer stone in its buffer, not 0"
[ "$ab3_near" = 8 ] || fail "AB3 nearest-first left $ab3_near stone in the near chest, not 8"
[ "$ab3_far" = 0 ] || fail "AB3 nearest-first put $ab3_far stone in the far chest, not 0"
[ "$ab3_buffer" = 0 ] || fail "AB3 the distributor kept $ab3_buffer stone in its buffer, not 0"
[ "$ab4_buffer" = 8 ] || fail "AB4 a distributor with no target moved $(( 8 - ab4_buffer )) stone out of its buffer"
[ "$ab4_near" = 0 ] || fail "AB4 an unselected distributor filled the near chest with $ab4_near stone"
[ "$ab4_far" = 0 ] || fail "AB4 an unselected distributor filled the far chest with $ab4_far stone"
[ "$ab5_buffer" = 8 ] || fail "AB5 the pulling distributor took $ab5_buffer stone into its buffer, not 8"
[ "$ab5_near" = 4 ] || fail "AB5 the round-robin pull left $ab5_near stone in the near source, not 4"
[ "$ab5_far" = 4 ] || fail "AB5 the round-robin pull left $ab5_far stone in the far source, not 4"
expect_info 361 100 0 "module 0 at 361,100,0: $DISTRIBUTOR dir=none target=none range=24 targets=361,100,-5|361,100,-9 strategy=round_robin push"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AC: the Player Module — the saved owner's live inventory =="
# `CompiledPlayerModule` resolves its owner (the `OWNER` component, bound by
# sneak-using the item upstream; here bound to the installer) to a live player
# by UUID every operation and moves items between the buffer and that player's
# inventory section (`PlayerSettings.DEFAULT` = TO_ROUTER/main: pull). Three
# rigs at x = 381…387, three apart, facing north:
#   381  TO_ROUTER, owner = the acting player, holding 8 stone -> buffer 8,
#        inventory 0 (the harness has one player, so owner == acting player;
#        the non-owner differential is 384)
#   384  owner rewritten in the save to a UUID with no live player -> buffer 0,
#        inventory keeps its 8 (offline/non-owner moves nothing, as upstream)
#   387  FROM_ROUTER with an empty buffer -> buffer 0, inventory untouched
#        (the reversed-direction differential)
ctl command "execute in minecraft:the_end run tp @s 387.5 100 2.5" >/dev/null
acloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 381 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 387 99 0 | jq -r '.loaded // false')" = true ]; then
        acloaded=true
        break
    fi
done
[ "$acloaded" = true ] || fail "the player rigs' chunks never loaded in phase AC"
for x in 381 384 387; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
for x in 381 384 387; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the player rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$PLAYER" 1 >/dev/null || fail "give $PLAYER failed (is the player module in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$PLAYER" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$PLAYER is not in the inventory after give ($held)"
ctl command "clear @s" >/dev/null
for x in 381 384 387; do
    say "modularrouters install $x 100 0 0 $PLAYER"
    expect_chat "Modular Router: $PLAYER in slot 0"
done
ctl wait 4
expect_info 381 100 0 "module 0 at 381,100,0: $PLAYER dir=none target=none player=to_router/main owner="
expect_info 387 100 0 "module 0 at 387,100,0: $PLAYER dir=none target=none player=to_router/main owner="
# 384's owner becomes a UUID no live player carries: the module must run
# nowhere (upstream's null live player), however much stone the acting
# player (a different person) holds.
ctl command 'data merge block 384 100 0 {Modules:[{item:"modularrouters:player_module",dir:"none",whitelist:0b,filter:[],Player:{owner:"11111111-1111-1111-1111-111111111111",direction:"to_router",section:"main"}}]}' >/dev/null
ctl wait 4
expect_info 384 100 0 "module 0 at 384,100,0: $PLAYER dir=none target=none player=to_router/main owner=11111111-1111-1111-1111-111111111111"
say "modularrouters player 387 100 0 0 from_router main"
expect_chat "Modular Router: slot 0 player from_router main"
expect_info 387 100 0 "player=from_router/main owner="
# AC1: the owner holds 8 stone; TO_ROUTER pulls one per operation into the
# buffer. 260 ticks is thirteen operations, past the eight needed.
ctl command "give @s minecraft:stone 8" >/dev/null
ctl wait 4
ac_before=$(ctl inventory | jq -r --arg i "minecraft:stone" '.counts[$i] // 0')
echo "  AC1 owner inventory stone before: $ac_before"
# Echoed as a range, not exactly 8 (phase AB's pattern): the rig's own
# 20-tick operation can fire inside the give wait and pull the first stone
# before this read. The exact end state below (buffer 8, inventory 0) is
# the assertion.
[ "$ac_before" -ge 7 ] && [ "$ac_before" -le 8 ] \
    || fail "AC1 the owner does not hold ~8 stone before the pull ($ac_before)"
ctl wait 260 >/dev/null
ac1_buffer=$(count 381 100 0 minecraft:stone)
ac1_inv=$(ctl inventory | jq -r --arg i "minecraft:stone" '.counts[$i] // 0')
ac2_buffer=$(count 384 100 0 minecraft:stone)
ac3_buffer=$(count 387 100 0 minecraft:stone)
echo "  AC1 (owner TO_ROUTER): buffer $ac1_buffer, inventory $ac1_inv; AC2 (non-owner) buffer $ac2_buffer; AC3 (reversed, empty buffer) buffer $ac3_buffer"
if [ "$SELFTEST" = player ]; then
    [ "$ac1_buffer" != 8 ] \
        || fail "SELFTEST: the owner's buffer holds 8 stone, so the check is alive"
fi
[ "$ac1_buffer" = 8 ] || fail "AC1 the player module pulled $ac1_buffer stone into the buffer, not 8"
[ "$ac1_inv" = 0 ] || fail "AC1 the owner's inventory kept $ac1_inv stone, not 0"
[ "$ac2_buffer" = 0 ] || fail "AC2 the non-owner player module pulled $ac2_buffer stone, not 0"
[ "$ac3_buffer" = 0 ] || fail "AC3 the reversed player module took $ac3_buffer stone, not 0"
# AC2/AC3 differential window: the (non-owner for 384) acting player holds 8
# stone again; neither rig may move any of it. AC1's module is removed first:
# it would otherwise rightly pull the owner's new stone (its buffer is not
# full) and steal the differential's evidence.
say "modularrouters remove 381 100 0 0"
expect_chat "Modular Router: removed $PLAYER"
ctl command "clear @s" >/dev/null
ctl command "give @s minecraft:stone 8" >/dev/null
ctl wait 4
ac_before=$(ctl inventory | jq -r --arg i "minecraft:stone" '.counts[$i] // 0')
[ "$ac_before" = 8 ] || fail "AC2 the acting player does not hold 8 stone ($ac_before)"
ctl wait 260 >/dev/null
ac2_buffer=$(count 384 100 0 minecraft:stone)
ac3_buffer=$(count 387 100 0 minecraft:stone)
ac_inv=$(ctl inventory | jq -r --arg i "minecraft:stone" '.counts[$i] // 0')
echo "  AC2/AC3 (differential): non-owner buffer $ac2_buffer, reversed buffer $ac3_buffer, inventory $ac_inv"
[ "$ac2_buffer" = 0 ] || fail "AC2 the non-owner player module moved $ac2_buffer stone, not 0"
[ "$ac3_buffer" = 0 ] || fail "AC3 the reversed player module moved $ac3_buffer stone, not 0"
[ "$ac_inv" = 8 ] || fail "AC2/AC3 the acting player's inventory moved to $ac_inv, not 8"
ctl command "clear @s" >/dev/null
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null


# energy_of X Z: the "stored/capacity" pair of the router at X,100,Z, parsed
# from its newest /modularrouters info summary (polled: the reply lands a tick
# or two after the say).
energy_of() {
    # Count-then-read: a summary already in the window (an earlier expect_info
    # for the same router) is not this say's reply, however plausible its
    # numbers look — the reply is the first summary beyond the count the
    # window held before the say.
    local want="Modular Router at $1,100,$2:" pair="" seen now
    seen=$(ctl messages 16 | jq -r '.chat[]' | grep -cF -- "$want" || true)
    say "modularrouters info $1 100 $2"
    for _ in $(seq 1 20); do
        now=$(ctl messages 16 | jq -r '.chat[]' | grep -cF -- "$want" || true)
        if [ "$now" -gt "$seen" ]; then
            pair=$(ctl messages 16 | jq -r '.chat[]' | grep -F -- "$want" | head -1 \
                | sed -E 's/.*energy ([0-9]+\/[0-9]+) FE.*/\1/')
            case "$pair" in
                */*) echo "$pair"; return 0 ;;
            esac
        fi
        ctl wait 5 >/dev/null
    done
    echo "none"
}

echo "== AD: the Energy family — the buffer, the Energy Upgrade and the Energy Output Module =="
# A router with Energy Upgrades carries an FE buffer (50,000 FE capacity and
# 1,000 FE per router tick of transfer per upgrade, upstream's defaults) as
# its block's energy capability; an Energy Output Module pushes from it at
# that rate into the adjacent block its direction names. Two pairs at
# x = 401/402 and 405/406, each facing east, two Energy Upgrades per router:
#   401/402  seeded pusher (6,000 FE) with the module -> receiver gains all
#            6,000 (three operations at 2,000 FE), pusher reads 0
#   405/406  the same seeded pusher with NO module installed (the differential)
#            -> pusher keeps 6,000, receiver stays 0
ctl command "execute in minecraft:the_end run tp @s 407.5 100 2.5" >/dev/null
adloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 401 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 406 99 0 | jq -r '.loaded // false')" = true ]; then
        adloaded=true
        break
    fi
done
[ "$adloaded" = true ] || fail "the energy rigs' chunks never loaded in phase AD"
for x in 401 405; do block_at "$x" 0 "$ROUTER[facing=east]"; done
for x in 402 406; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
for x in 401 402 405 406; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the energy rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
for x in 401 402 405 406; do
    say "modularrouters upgrade $x 100 0 add energy"
    expect_chat "Modular Router: installed $ENERGY_UPGRADE (1 of 5 upgrade slots used)"
    say "modularrouters upgrade $x 100 0 add energy"
    expect_chat "Modular Router: installed $ENERGY_UPGRADE (1 of 5 upgrade slots used)"
done
# The output module starts with no direction, so its first operations push
# nothing: the seeded charge is read back exactly before the aim is given.
say "modularrouters install 401 100 0 0 $ENERGY_OUTPUT"
expect_chat "Modular Router: $ENERGY_OUTPUT in slot 0"
expect_info 401 100 0 "module 0 at 401,100,0: $ENERGY_OUTPUT dir=none target=none"
ctl command 'data merge block 401 100 0 {energy:6000}' >/dev/null
ctl command 'data merge block 405 100 0 {energy:6000}' >/dev/null
ctl wait 6
a_before=$(energy_of 401 0); b_before=$(energy_of 402 0)
c_before=$(energy_of 405 0); d_before=$(energy_of 406 0)
echo "  AD before the aim: pusher $a_before, receiver $b_before, module-less pusher $c_before, its receiver $d_before"
[ "$a_before" = "6000/100000" ] || fail "AD the seeded pusher does not read 6000/100000 FE before the aim ($a_before)"
[ "$b_before" = "0/100000" ] || fail "AD the receiver does not read 0/100000 FE before the aim ($b_before)"
[ "$c_before" = "6000/100000" ] || fail "AD the module-less pusher does not read 6000/100000 FE ($c_before)"
[ "$d_before" = "0/100000" ] || fail "AD the module-less receiver does not read 0/100000 FE ($d_before)"
say "modularrouters direction 401 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
expect_info 401 100 0 "module 0 at 401,100,0: $ENERGY_OUTPUT dir=front target=east"
# 160 ticks is eight operations; the transfer needs three (2,000 FE each).
ctl wait 160 >/dev/null
a_after=$(energy_of 401 0); b_after=$(energy_of 402 0)
c_after=$(energy_of 405 0); d_after=$(energy_of 406 0)
echo "  AD after eight operations: pusher $a_after, receiver $b_after, module-less pusher $c_after, its receiver $d_after"
if [ "$SELFTEST" = energy ]; then
    [ "$b_after" != "6000/100000" ] \
        || fail "SELFTEST: the receiver holds 6000/100000 FE, so the check is alive"
fi
[ "$b_after" = "6000/100000" ] || fail "AD the receiver gained $b_after, not 6000/100000 FE"
[ "$a_after" = "0/100000" ] || fail "AD the pusher kept $a_after, not 0/100000 FE"
[ "$c_after" = "6000/100000" ] || fail "AD the module-less pusher read $c_after, not 6000/100000 FE"
[ "$d_after" = "0/100000" ] || fail "AD the module-less receiver gained $d_after, not 0/100000 FE"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null


# fluid_of X Z: the "<fluid> <amount>/<capacity>" pair of the router at
# X,100,Z, parsed from its newest /modularrouters info summary (count-then-
# read, as energy_of does).
fluid_of() {
    local want="Modular Router at $1,100,$2:" pair="" seen now try
    # Poll, and re-say if a reply is lost entirely (under load a say can land
    # while its reply scrolls out of the 16-line window before a poll sees
    # it): the first focused run lost the pull rig's after-read exactly so.
    for try in 1 2 3; do
        seen=$(ctl messages 16 | jq -r '.chat[]' | grep -cF -- "$want" || true)
        say "modularrouters info $1 100 $2"
        for _ in $(seq 1 20); do
            now=$(ctl messages 16 | jq -r '.chat[]' | grep -cF -- "$want" || true)
            if [ "$now" -gt "$seen" ]; then
                pair=$(ctl messages 16 | jq -r '.chat[]' | grep -F -- "$want" | head -1 \
                    | sed -E 's/.*fluid ([^ ]+ [0-9]+\/[0-9]+) mB.*/\1/')
                case "$pair" in
                    *" "*"/"*) echo "$pair"; return 0 ;;
                esac
            fi
            ctl wait 5 >/dev/null
        done
    done
    echo "unparsed:${pair:-none}"
}

echo "== AE: the Fluid family — the tank, the Fluid Upgrade and the Fluid Module Mk1 =="
# Three west-facing rigs, each with a cauldron tank west of it:
#   422/421  seeded cauldron (a bucket of water) with the module -> the
#            router's tank reads the bucket after enough operations
#   425/424  no module installed (the differential): the router's seeded
#            charge (500 mB) and its cauldron both stay put
#   428/427  seeded tank (1000 mB) with the module set from_router -> the
#            empty cauldron gains the bucket
ctl command "execute in minecraft:the_end run tp @s 429.5 100 2.5" >/dev/null
aeloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 421 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 428 99 0 | jq -r '.loaded // false')" = true ]; then
        aeloaded=true
        break
    fi
done
[ "$aeloaded" = true ] || fail "the fluid rigs' chunks never loaded in phase AE"
for x in 422 425 428; do block_at "$x" 0 "$ROUTER[facing=west]"; done
for x in 421 424; do block_at "$x" 0 "minecraft:water_cauldron[level=3]"; done
block_at 427 0 minecraft:cauldron
ctl wait 6
for x in 422 425 428; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the fluid rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
say "modularrouters upgrade 422 100 0 add fluid"
expect_chat "Modular Router: installed $FLUID_UPGRADE (1 of 5 upgrade slots used)"
say "modularrouters install 422 100 0 0 $FLUID_MODULE"
expect_chat "Modular Router: $FLUID_MODULE in slot 0"
expect_info 422 100 0 "module 0 at 422,100,0: $FLUID_MODULE dir=none target=none fluid=to_router"
say "modularrouters install 428 100 0 0 $FLUID_MODULE"
expect_chat "Modular Router: $FLUID_MODULE in slot 0"
say "modularrouters fluid 428 100 0 0 from_router"
expect_chat "Modular Router: slot 0 fluid from_router"
expect_info 428 100 0 "module 0 at 428,100,0: $FLUID_MODULE dir=none target=none fluid=from_router"
ctl command 'data merge block 425 100 0 {fluid:"minecraft:water",fluid_amount:500}' >/dev/null
ctl command 'data merge block 428 100 0 {fluid:"minecraft:water",fluid_amount:1000}' >/dev/null
ctl wait 6
a_before=$(fluid_of 422 0); b_before=$(state 421 100 0)
c_before=$(fluid_of 425 0); d_before=$(state 424 100 0)
e_before=$(fluid_of 428 0); f_before=$(state 427 100 0)
echo "  AE before the aim: puller $a_before / cauldron $b_before, module-less $c_before / $d_before, pusher $e_before / $f_before"
[ "$a_before" = "none 0/1000" ] || fail "AE the puller's tank does not read none 0/1000 before the aim ($a_before)"
[ "$b_before" = "minecraft:water_cauldron[level=3]" ] || fail "AE the seeded cauldron does not read level 3 ($b_before)"
[ "$c_before" = "minecraft:water 500/1000" ] || fail "AE the module-less rig's seeded charge does not round-trip ($c_before)"
[ "$d_before" = "minecraft:water_cauldron[level=3]" ] || fail "AE the module-less cauldron moved ($d_before)"
[ "$e_before" = "minecraft:water 1000/1000" ] || fail "AE the pusher's seeded tank does not read 1000/1000 ($e_before)"
[ "$f_before" = "minecraft:cauldron" ] || fail "AE the empty cauldron does not read empty ($f_before)"
say "modularrouters direction 422 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters direction 428 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
# 200 ticks is ten operations; the pull needs one (a bucket at the base rate
# with one Fluid Upgrade: min(1000, 60 mB/t x 20 ticks)) and the push one.
ctl wait 200 >/dev/null
a_after=$(fluid_of 422 0); b_after=$(state 421 100 0)
c_after=$(fluid_of 425 0); d_after=$(state 424 100 0)
e_after=$(fluid_of 428 0); f_after=$(state 427 100 0)
echo "  AE after ten operations: puller $a_after / cauldron $b_after, module-less $c_after / $d_after, pusher $e_after / $f_after"
if [ "$SELFTEST" = fluid ]; then
    [ "$a_after" != "minecraft:water 1000/1000" ] \
        || fail "SELFTEST: the puller's tank holds minecraft:water 1000/1000, so the check is alive"
fi
[ "$a_after" = "minecraft:water 1000/1000" ] || fail "AE the puller's tank gained $a_after, not minecraft:water 1000/1000"
[ "$b_after" != "minecraft:water_cauldron[level=3]" ] || fail "AE the seeded cauldron kept its bucket ($b_after)"
[ "$c_after" = "minecraft:water 500/1000" ] || fail "AE the module-less rig's charge moved to $c_after"
[ "$d_after" = "minecraft:water_cauldron[level=3]" ] || fail "AE the module-less cauldron drained to $d_after"
[ "$e_after" = "none 0/1000" ] || fail "AE the pusher kept $e_after, not none 0/1000"
[ "$f_after" = "minecraft:water_cauldron[level=3]" ] || fail "AE the empty cauldron gained $f_after, not a bucket of water"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null


echo "== AF: the Energy Distributor — FE split over the selected receivers =="
# `CompiledEnergyDistributorModule` offers every selected target the same
# share each operation — `stored / targets` pushing, `(capacity - stored) /
# targets` pulling, computed once — capped by both buffers' transfer rate.
# Four rigs at x = 440…449, three apart (senders facing north), every router
# with three Energy Upgrades (150,000 FE capacity, 3,000 FE per operation):
#   440  distributor with two sneak-selected receivers (-4, -8), 6,000 FE
#        seeded -> each selected receiver gains 3,000, the sender reads 0,
#        and the unselected router at z=3 (in reach, never selected) stays 0
#   443  distributor installed with NO target selected, 6,000 seeded ->
#        its charge and its neighbour both stay put (the differential)
#   446  the same seeded sender with NO module installed -> keeps 6,000,
#        its neighbour stays 0 (the module-less differential)
#   449  distributor set to pull over two selected sources seeded 6,000
#        each -> the sender gains both sources' full 12,000, sources read 0
ctl command "execute in minecraft:the_end run tp @s 450.5 100 2.5" >/dev/null
afloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 440 99 -8 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 449 99 0 | jq -r '.loaded // false')" = true ]; then
        afloaded=true
        break
    fi
done
[ "$afloaded" = true ] || fail "the energy distributor rigs' chunks never loaded in phase AF"
for x in 440 443 446 449; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 440 -4 "$ROUTER[facing=north]"
block_at 440 -8 "$ROUTER[facing=north]"
block_at 440 3 "$ROUTER[facing=north]"
block_at 443 -5 "$ROUTER[facing=north]"
block_at 446 -5 "$ROUTER[facing=north]"
block_at 449 -5 "$ROUTER[facing=north]"
block_at 449 -7 "$ROUTER[facing=north]"
ctl wait 6
for x in 440 443 446 449; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the energy distributor rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
# Three Energy Upgrades on every rig router (the same slot, counted thrice):
# capacity 150,000 FE and a 3,000 FE transfer rate, so one push operation
# moves a full 3,000 FE share.
for spec in "440 0" "440 -4" "440 -8" "440 3" "443 0" "443 -5" "446 0" "446 -5" "449 0" "449 -5" "449 -7"; do
    set -- $spec
    for _ in 1 2 3; do
        say "modularrouters upgrade $1 100 $2 add energy"
        expect_chat "Modular Router: installed $ENERGY_UPGRADE (1 of 5 upgrade slots used)"
    done
done
# AF1's receivers are selected the jar's way: sneak-right-click each receiver
# router with the energy distributor in hand (its energy capability is the
# valid-target test), then install by right-clicking the sender.
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$ENERGY_DISTRIBUTOR" 1 >/dev/null || fail "give $ENERGY_DISTRIBUTOR failed (is the energy distributor in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$ENERGY_DISTRIBUTOR" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$ENERGY_DISTRIBUTOR is not in the inventory after give ($held)"
sneak_click_receiver() { # sneak_click_receiver X Z — sneak-right-click the receiver at X,100,Z
    ctl tp "$1.5" 100 "$(($2 + 2)).5" >/dev/null
    ctl look-at-block "$1" 100 "$2" up >/dev/null
    ctl select "$ENERGY_DISTRIBUTOR" >/dev/null || fail "no energy distributor in the hotbar"
    ctl wait 3
    ctl key shift down >/dev/null
    ctl wait 2 >/dev/null
    interact_retry "$1" 100 "$2" up >/dev/null || fail "the sneak right-click on $1,100,$2 failed"
    ctl key shift up >/dev/null
    ctl wait 4
}
sneak_click_receiver 440 -4
expect_chat "Modular Router: distributor targets updated"
sneak_click_receiver 440 -8
expect_chat "Modular Router: distributor targets updated"
screen=$(ctl screen | jq -r '.screen // "unknown"')
[ "$screen" = "playing" ] || fail "the sneak right-click opened '$screen': the receiver took the click, not the module"
ctl tp 440.5 100 2.5 >/dev/null
ctl look-at-block 440 100 0 south >/dev/null
ctl wait 3
interact_retry 440 100 0 south >/dev/null || fail "the right-click that installs the energy distributor failed"
ctl wait 4
expect_info 440 100 0 "module 0 at 440,100,0: $ENERGY_DISTRIBUTOR dir=none target=none range=8 targets=440,100,-4|440,100,-8 push"
# The other rigs are installed and configured by command while every buffer
# is still empty, so none of them moves its evidence early.
say "modularrouters install 443 100 0 0 $ENERGY_DISTRIBUTOR"
expect_chat "Modular Router: $ENERGY_DISTRIBUTOR in slot 0"
expect_info 443 100 0 "module 0 at 443,100,0: $ENERGY_DISTRIBUTOR dir=none target=none range=8 targets=none push"
say "modularrouters install 449 100 0 0 $ENERGY_DISTRIBUTOR"
expect_chat "Modular Router: $ENERGY_DISTRIBUTOR in slot 0"
say "modularrouters target 449 100 0 0 449,100,-5"
expect_chat "Modular Router: slot 0 targets 1 inventories (added 449,100,-5)"
say "modularrouters target 449 100 0 0 449,100,-7"
expect_chat "Modular Router: slot 0 targets 2 inventories (added 449,100,-7)"
say "modularrouters distributor 449 100 0 0 round_robin pull"
expect_chat "Modular Router: slot 0 distributes round_robin pull"
expect_info 449 100 0 "module 0 at 449,100,0: $ENERGY_DISTRIBUTOR dir=none target=none range=8 targets=449,100,-5|449,100,-7 pull"
ctl command "clear @s" >/dev/null
# 6,000 FE into each push rig's buffer and each pull source. The movers'
# before-reads are echoed, not asserted (their first operation can fire
# inside the wait, phase AB's pattern); the differentials never move, so
# theirs are asserted exact.
for x in 440 443 446; do
    ctl command "data merge block $x 100 0 {energy:6000}" >/dev/null
done
ctl command 'data merge block 449 100 -5 {energy:6000}' >/dev/null
ctl command 'data merge block 449 100 -7 {energy:6000}' >/dev/null
ctl wait 4
echo "  AF before the window: sender $(energy_of 440 0), selected $(energy_of 440 -4), no-target $(energy_of 443 0), module-less $(energy_of 446 0)"
[ "$(energy_of 443 0)" = "6000/150000" ] || fail "AF the no-target distributor does not read its seeded 6000/150000 FE before the window"
[ "$(energy_of 446 0)" = "6000/150000" ] || fail "AF the module-less sender does not read its seeded 6000/150000 FE before the window"
# 200 ticks is ten operations; the push needs one and the pull two.
ctl wait 200 >/dev/null
s_after=$(energy_of 440 0); r1_after=$(energy_of 440 -4); r2_after=$(energy_of 440 -8); r3_after=$(energy_of 440 3)
d_after=$(energy_of 443 0); d_recv=$(energy_of 443 -5)
m_after=$(energy_of 446 0); m_recv=$(energy_of 446 -5)
p_after=$(energy_of 449 0); p1_after=$(energy_of 449 -5); p2_after=$(energy_of 449 -7)
echo "  AF after ten operations: sender $s_after, selected $r1_after and $r2_after, unselected $r3_after, no-target $d_after / neighbour $d_recv, module-less $m_after / neighbour $m_recv, pull sender $p_after from $p1_after and $p2_after"
if [ "$SELFTEST" = energy_distributor ]; then
    [ "$r1_after" != "3000/150000" ] \
        || fail "SELFTEST: the near receiver holds 3000/150000 FE, so the check is alive"
fi
[ "$r1_after" = "3000/150000" ] || fail "AF the near selected receiver gained $r1_after, not 3000/150000 FE"
[ "$r2_after" = "3000/150000" ] || fail "AF the far selected receiver gained $r2_after, not 3000/150000 FE"
[ "$s_after" = "0/150000" ] || fail "AF the distributor kept $s_after, not 0/150000 FE"
[ "$r3_after" = "0/150000" ] || fail "AF the unselected in-range router gained $r3_after, not 0/150000 FE"
[ "$d_after" = "6000/150000" ] || fail "AF the target-less distributor moved charge to $d_after"
[ "$d_recv" = "0/150000" ] || fail "AF the target-less distributor's neighbour gained $d_recv"
[ "$m_after" = "6000/150000" ] || fail "AF the module-less sender moved charge to $m_after"
[ "$m_recv" = "0/150000" ] || fail "AF the module-less sender's neighbour gained $m_recv"
[ "$p_after" = "12000/150000" ] || fail "AF the pulling distributor gained $p_after, not 12000/150000 FE"
[ "$p1_after" = "0/150000" ] || fail "AF the near pull source kept $p1_after, not 0/150000 FE"
[ "$p2_after" = "0/150000" ] || fail "AF the far pull source kept $p2_after, not 0/150000 FE"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null


echo "== AG: the Fluid Module Mk2 — one selected block, twelve blocks, the Mk1 offer =="
# `FluidModule2 extends FluidModule1` (same CompiledFluidModule) with
# IRangedModule 12/24 + ITargetedModule whose getMaxTargets is the default ONE:
# it works on its single selected block through the clicked face at the Mk1's
# transfer_offer — there is no multi-target split to assert. Five rigs at
# x = 462…474, three apart (routers facing north):
#   462  Mk2 set from_router, cauldron A sneak-selected at -10 (source B at -12
#        never selected) -> window 1 drains the seeded 1000 mB into A only
#        (level=3, tank none 0/1000, B still empty); re-seeded and re-targeted
#        to B -> window 2 drains into B the same way
#   465  Mk2 installed with NO target, seeded 1000 -> tank and cauldron stay put
#   468  no module installed, seeded 1000 -> stays put (the module-less differential)
#   471  target 13 blocks out at range=12 -> nothing moves; one Range Up
#        augment (range=13) -> drains
#   474  two Mk2 modules (one target each) pulling from two selected source
#        routers seeded 500 mB each -> tank water 1000/1000, both sources 0
ctl command "execute in minecraft:the_end run tp @s 470.5 100 2.5" >/dev/null
agloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 462 99 -12 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 474 99 -7 | jq -r '.loaded // false')" = true ]; then
        agloaded=true
        break
    fi
done
[ "$agloaded" = true ] || fail "the fluid Mk2 rigs' chunks never loaded in phase AG"
for x in 462 465 468 471 474; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 462 -10 minecraft:cauldron
block_at 462 -12 minecraft:cauldron
block_at 465 -10 minecraft:cauldron
block_at 468 -10 minecraft:cauldron
block_at 471 -13 minecraft:cauldron
block_at 474 -5 "$ROUTER[facing=north]"
block_at 474 -7 "$ROUTER[facing=north]"
ctl wait 6
for x in 462 465 468 471 474; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the fluid Mk2 rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
# The push rig's cauldron A is selected the jar's way: sneak-right-click it with
# the Mk2 in hand (its one target), then install by right-clicking the sender.
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$FLUID2_MODULE" 1 >/dev/null || fail "give $FLUID2_MODULE failed (is the fluid Mk2 in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$FLUID2_MODULE" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$FLUID2_MODULE is not in the inventory after give ($held)"
ctl tp 462.5 100 -8.5 >/dev/null
ctl look-at-block 462 100 -10 up >/dev/null
ctl select "$FLUID2_MODULE" >/dev/null || fail "no fluid Mk2 in the hotbar"
ctl wait 3
ctl key shift down >/dev/null
ctl wait 2 >/dev/null
interact_retry 462 100 -10 up >/dev/null || fail "the sneak right-click on the cauldron failed"
ctl key shift up >/dev/null
ctl wait 4
expect_chat "Modular Router: target set: block at 462,100,-10"
screen=$(ctl screen | jq -r '.screen // "unknown"')
[ "$screen" = "playing" ] || fail "the sneak right-click opened '$screen': the cauldron took the click, not the module"
ctl tp 462.5 100 2.5 >/dev/null
ctl look-at-block 462 100 0 south >/dev/null
ctl wait 3
interact_retry 462 100 0 south >/dev/null || fail "the right-click that installs the fluid Mk2 failed"
ctl wait 4
say "modularrouters fluid 462 100 0 0 from_router"
expect_chat "Modular Router: slot 0 fluid from_router"
expect_info 462 100 0 "module 0 at 462,100,0: $FLUID2_MODULE dir=none target=none at=462,100,-10 range=12 fluid=from_router"
# The other rigs are installed and configured by command while every tank is
# still empty, so none of them moves its evidence early.
say "modularrouters install 465 100 0 0 $FLUID2_MODULE"
expect_chat "Modular Router: $FLUID2_MODULE in slot 0"
say "modularrouters fluid 465 100 0 0 from_router"
expect_chat "Modular Router: slot 0 fluid from_router"
expect_info 465 100 0 "module 0 at 465,100,0: $FLUID2_MODULE dir=none target=none range=12 fluid=from_router"
say "modularrouters install 471 100 0 0 $FLUID2_MODULE"
expect_chat "Modular Router: $FLUID2_MODULE in slot 0"
say "modularrouters fluid 471 100 0 0 from_router"
expect_chat "Modular Router: slot 0 fluid from_router"
say "modularrouters target 471 100 0 0 471,100,-13"
expect_chat "Modular Router: slot 0 targets the inventory at 471,100,-13"
expect_info 471 100 0 "module 0 at 471,100,0: $FLUID2_MODULE dir=none target=none at=471,100,-13 range=12 fluid=from_router"
say "modularrouters install 474 100 0 0 $FLUID2_MODULE"
expect_chat "Modular Router: $FLUID2_MODULE in slot 0"
say "modularrouters install 474 100 0 1 $FLUID2_MODULE"
expect_chat "Modular Router: $FLUID2_MODULE in slot 1"
say "modularrouters target 474 100 0 0 474,100,-5"
expect_chat "Modular Router: slot 0 targets the inventory at 474,100,-5"
say "modularrouters target 474 100 0 1 474,100,-7"
expect_chat "Modular Router: slot 1 targets the inventory at 474,100,-7"
expect_info 474 100 0 "module 1 at 474,100,0: $FLUID2_MODULE dir=none target=none at=474,100,-7 range=12 fluid=to_router"
ctl command "clear @s" >/dev/null
# A seeded bucket in every push rig's tank and 500 mB in each pull source. The
# movers' tanks can drain inside the seed wait, so their before-reads are echoed
# only; the differentials are asserted exact after the window.
for x in 462 465 468 471; do
    ctl command "data merge block $x 100 0 {fluid:\"minecraft:water\",fluid_amount:1000}" >/dev/null
done
ctl command 'data merge block 474 100 -5 {fluid:"minecraft:water",fluid_amount:500}' >/dev/null
ctl command 'data merge block 474 100 -7 {fluid:"minecraft:water",fluid_amount:500}' >/dev/null
ctl wait 4
# 200 ticks is ten operations; one operation at the base rate offers a bucket.
ctl wait 200 >/dev/null
p_after=$(fluid_of 462 0); a_after=$(state 462 100 -10); b_mid=$(state 462 100 -12)
u_after=$(fluid_of 465 0); uc_after=$(state 465 100 -10)
m_after=$(fluid_of 468 0); mc_after=$(state 468 100 -10)
r_after=$(fluid_of 471 0); rc_after=$(state 471 100 -13)
pull_after=$(fluid_of 474 0); s1_after=$(fluid_of 474 -5); s2_after=$(fluid_of 474 -7)
echo "  AG after ten operations: push tank $p_after, selected cauldron $a_after, unselected cauldron $b_mid, unselected-target $u_after / $uc_after, module-less $m_after / $mc_after, range-13 $r_after / $rc_after, pull tank $pull_after from $s1_after and $s2_after"
if [ "$SELFTEST" = fluid_module_2 ]; then
    [ "$a_after" != "minecraft:water_cauldron[level=3]" ] \
        || fail "SELFTEST: the selected cauldron holds a bucket of water, so the check is alive"
fi
[ "$p_after" = "none 0/1000" ] || fail "AG the push rig's tank kept $p_after, not none 0/1000"
[ "$a_after" = "minecraft:water_cauldron[level=3]" ] || fail "AG the selected cauldron gained $a_after, not water_cauldron[level=3]"
[ "$b_mid" = "minecraft:cauldron" ] || fail "AG the unselected cauldron gained $b_mid in the first window"
[ "$u_after" = "minecraft:water 1000/1000" ] || fail "AG the target-less Mk2 moved its tank to $u_after"
[ "$uc_after" = "minecraft:cauldron" ] || fail "AG the target-less Mk2 filled its cauldron ($uc_after)"
[ "$m_after" = "minecraft:water 1000/1000" ] || fail "AG the module-less rig moved its tank to $m_after"
[ "$mc_after" = "minecraft:cauldron" ] || fail "AG the module-less rig filled its cauldron ($mc_after)"
[ "$r_after" = "minecraft:water 1000/1000" ] || fail "AG the 13-block target moved at range=12 (tank $r_after)"
[ "$rc_after" = "minecraft:cauldron" ] || fail "AG the 13-block cauldron gained $rc_after at range=12"
[ "$pull_after" = "minecraft:water 1000/1000" ] || fail "AG the pull rig's tank gained $pull_after, not minecraft:water 1000/1000"
[ "$s1_after" = "none 0/1000" ] || fail "AG the near pull source kept $s1_after, not none 0/1000"
[ "$s2_after" = "none 0/1000" ] || fail "AG the far pull source kept $s2_after, not none 0/1000"
# Window 2: the range rig gains one Range Up augment (range=13) and drains; the
# push rig is re-seeded and its ONE target replaced by the second cauldron.
say "modularrouters augment 471 100 0 0 add range_up"
expect_chat "Modular Router: installed modularrouters:range_up_augment (1 in module 0"
expect_info 471 100 0 "at=471,100,-13 range=13"
ctl command 'data merge block 462 100 0 {fluid:"minecraft:water",fluid_amount:1000}' >/dev/null
say "modularrouters target 462 100 0 0 462,100,-12"
expect_chat "Modular Router: slot 0 targets the inventory at 462,100,-12"
expect_info 462 100 0 "module 0 at 462,100,0: $FLUID2_MODULE dir=none target=none at=462,100,-12 range=12 fluid=from_router"
ctl wait 200 >/dev/null
p2_after=$(fluid_of 462 0); a2_after=$(state 462 100 -10); b_after=$(state 462 100 -12)
r2_after=$(fluid_of 471 0); rc2_after=$(state 471 100 -13)
u2_after=$(fluid_of 465 0); uc2_after=$(state 465 100 -10)
m2_after=$(fluid_of 468 0); mc2_after=$(state 468 100 -10)
echo "  AG window 2: push tank $p2_after, first cauldron $a2_after, second cauldron $b_after, range-13 rig $r2_after / $rc2_after, differentials $u2_after / $uc2_after and $m2_after / $mc2_after"
[ "$p2_after" = "none 0/1000" ] || fail "AG window 2 the push rig's tank kept $p2_after, not none 0/1000"
[ "$a2_after" = "minecraft:water_cauldron[level=3]" ] || fail "AG window 2 the first cauldron changed ($a2_after)"
[ "$b_after" = "minecraft:water_cauldron[level=3]" ] || fail "AG window 2 the re-targeted cauldron gained $b_after, not water_cauldron[level=3]"
[ "$r2_after" = "none 0/1000" ] || fail "AG window 2 the range-13 rig's tank kept $r2_after at range=13"
[ "$rc2_after" = "minecraft:water_cauldron[level=3]" ] || fail "AG window 2 the range-13 cauldron gained $rc2_after, not water_cauldron[level=3]"
[ "$u2_after" = "minecraft:water 1000/1000" ] || fail "AG window 2 the target-less Mk2 moved its tank to $u2_after"
[ "$uc2_after" = "minecraft:cauldron" ] || fail "AG window 2 the target-less cauldron changed ($uc2_after)"
[ "$m2_after" = "minecraft:water 1000/1000" ] || fail "AG window 2 the module-less rig moved its tank to $m2_after"
[ "$mc2_after" = "minecraft:cauldron" ] || fail "AG window 2 the module-less cauldron changed ($mc2_after)"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AH: the Activator Module — one fake-player use per operation, five blocks of reach =="
# `CompiledActivatorModule` (default settings ITEM_OR_BLOCK/LEVEL): the
# buffer stack is put in a fake player's hand just outside the router's
# face, ray-traced along the direction to the first solid block within
# range (5), and used on it (`useItemOn`, then `useItem` in the air); the
# hand stack afterwards becomes the buffer again. Six rigs at x = 482…497,
# three apart (routers facing north, activator dir=front):
#   482  eight torches in the buffer, stone at -2 -> one torch is placed on
#        the stone's south face (a wall torch at -1) and the buffer keeps 7;
#        later operations aim at the torch and place nothing. Then a second
#        window: water at -1, an oak log at -2, an axe -> the ray passes the
#        water (its outline shape is empty, upstream's shape.isEmpty skip)
#        and strips the log; a ray that treats water as a hit uses the axe
#        on the water and leaves the log alone.
#   485  activator, buffer of sticks, stone at -2 -> a stick use passes:
#        buffer and -1 unchanged (the non-usable differential)
#   488  no module, water bucket, stone at -2 -> unchanged (module-less)
#   491  activator whitelisting only dirt, water bucket -> the filter
#        refuses: unchanged
#   494  activator, eight snowballs, nothing north within reach -> the
#        air use throws them: the buffer empties one per operation
#   497  activator, water bucket, stone six blocks out (past range 5) ->
#        no hit in reach, the air use of a bucket does nothing: unchanged
ctl command "execute in minecraft:the_end run tp @s 489.5 100 2.5" >/dev/null
ahloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 482 99 -2 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 497 99 -6 | jq -r '.loaded // false')" = true ]; then
        ahloaded=true
        break
    fi
done
[ "$ahloaded" = true ] || fail "the activator rigs' chunks never loaded in phase AH"
for x in 482 485 488 491 494 497; do block_at "$x" 0 "$ROUTER[facing=north]"; done
block_at 482 -2 minecraft:stone
block_at 485 -2 minecraft:stone
block_at 488 -2 minecraft:stone
block_at 491 -2 minecraft:stone
block_at 497 -6 minecraft:stone
# The water windows' sources are permanent (window 2 writes one by setblock):
# flowing water travels seven blocks along the y=100 row and would sit in the
# neighbouring rigs' measured -1 positions (run 49765437411 read water[level=3]
# at 485 and water[level=6] at 488 while the buffer ping-ponged). One screen
# east of the source stops the row; the detour around it is longer than
# water's seven.
block_at 483 -1 minecraft:stone
ctl wait 6
for x in 482 485 488 491 494 497; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the activator rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
# Install and configure while every buffer is still empty, so no rig moves
# its evidence early; the buffers are seeded afterwards.
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$ACTIVATOR_MODULE" 1 >/dev/null || fail "give $ACTIVATOR_MODULE failed (is the activator in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$ACTIVATOR_MODULE" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$ACTIVATOR_MODULE is not in the inventory after give ($held)"
for x in 482 485 491 494 497; do
    say "modularrouters install $x 100 0 0 $ACTIVATOR_MODULE"
    expect_chat "Modular Router: $ACTIVATOR_MODULE in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
say "modularrouters filter 491 100 0 0 whitelist minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
expect_info 482 100 0 "module 0 at 482,100,0: $ACTIVATOR_MODULE dir=front target=north range=5 action=item_or_block"
ctl command "clear @s" >/dev/null
ctl command 'data merge block 482 100 0 {Items:[{Slot:0b,id:"minecraft:torch",count:8}]}' >/dev/null
ctl command 'data merge block 485 100 0 {Items:[{Slot:0b,id:"minecraft:stick",count:8}]}' >/dev/null
ctl command 'data merge block 488 100 0 {Items:[{Slot:0b,id:"minecraft:water_bucket",count:1}]}' >/dev/null
ctl command 'data merge block 491 100 0 {Items:[{Slot:0b,id:"minecraft:water_bucket",count:1}]}' >/dev/null
ctl command 'data merge block 494 100 0 {Items:[{Slot:0b,id:"minecraft:snowball",count:8}]}' >/dev/null
ctl command 'data merge block 497 100 0 {Items:[{Slot:0b,id:"minecraft:water_bucket",count:1}]}' >/dev/null
ctl wait 4
# 200 ticks is ten operations; one operation is one use of the buffer stack.
ctl wait 200 >/dev/null
ah_torch_block=$(state 482 100 -1)
ah_torch=$(count 482 100 0 minecraft:torch)
ah_stick_block=$(state 485 100 -1)
ah_stick=$(count 485 100 0 minecraft:stick)
ah_modless_block=$(state 488 100 -1)
ah_modless=$(count 488 100 0 minecraft:water_bucket)
ah_filtered_block=$(state 491 100 -1)
ah_filtered=$(count 491 100 0 minecraft:water_bucket)
ah_snow=$(count 494 100 0 minecraft:snowball)
ah_far_block=$(state 497 100 -1)
ah_far=$(count 497 100 0 minecraft:water_bucket)
echo "  AH after ten operations: torch rig block $ah_torch_block buffer torch $ah_torch, stick rig block $ah_stick_block buffer stick $ah_stick, module-less block $ah_modless_block buffer $ah_modless, filtered block $ah_filtered_block buffer $ah_filtered, snowball buffer $ah_snow, range-6 block $ah_far_block buffer $ah_far"
if [ "$SELFTEST" = activator ]; then
    [ "$ah_torch" != 7 ] \
        || fail "SELFTEST: the activator placed one torch, so the check is alive"
fi
[ "$ah_torch_block" = "minecraft:wall_torch[facing=south]" ] || fail "AH the torch rig's -1 block is $ah_torch_block, not a south wall torch"
[ "$ah_torch" = 7 ] || fail "AH the torch rig's buffer holds $ah_torch torch(es), not the 7 it must keep"
[ "$ah_stick_block" = "minecraft:air" ] || fail "AH the stick rig's -1 block is $ah_stick_block, not air"
[ "$ah_stick" = 8 ] || fail "AH the stick rig's buffer holds $ah_stick stick(s), not 8"
[ "$ah_modless_block" = "minecraft:air" ] || fail "AH the module-less rig's -1 block is $ah_modless_block, not air"
[ "$ah_modless" = 1 ] || fail "AH the module-less rig's buffer holds $ah_modless water bucket(s), not 1"
[ "$ah_filtered_block" = "minecraft:air" ] || fail "AH the filtered rig's -1 block is $ah_filtered_block, not air"
[ "$ah_filtered" = 1 ] || fail "AH the filtered rig's buffer holds $ah_filtered water bucket(s), not 1"
[ "$ah_snow" = 0 ] || fail "AH the snowball rig's buffer holds $ah_snow snowball(s), not 0"
[ "$ah_far_block" = "minecraft:air" ] || fail "AH the range-6 rig's -1 block is $ah_far_block, not air"
[ "$ah_far" = 1 ] || fail "AH the range-6 rig's buffer holds $ah_far water bucket(s), not 1"

# AH window 2: the empty-shape skip itself. A water source at -1 sits between
# the router and an oak log at -2; the axe must pass the water (its outline
# shape is empty, upstream's `shape.isEmpty()` skip) and strip the log. A ray
# that treats water as a hit uses the axe on the water and the log stays a log.
block_at 482 -1 minecraft:air
block_at 482 -2 minecraft:oak_log
ctl command 'data merge block 482 100 0 {Items:[{Slot:0b,id:"minecraft:wooden_axe",count:1}]}' >/dev/null
ctl command "execute in minecraft:the_end run setblock 482 100 -1 minecraft:water" >/dev/null
ctl wait 100 >/dev/null
ah_axe_block=$(state 482 100 -2)
ah_axe=$(count 482 100 0 minecraft:wooden_axe)
echo "  AH window 2 (axe through water at -1): the -2 block is $ah_axe_block, the buffer $ah_axe axe(s)"
if [ "$SELFTEST" = activator ]; then
    [ "$ah_axe_block" != "minecraft:stripped_oak_log[axis=y]" ] \
        || fail "SELFTEST: the axe stripped the log through the water, so the check is alive"
fi
[ "$ah_axe_block" = "minecraft:stripped_oak_log[axis=y]" ] || fail "AH the axe behind the water left $ah_axe_block, not a stripped log: the ray did not pass the water"
[ "$ah_axe" = 1 ] || fail "AH window 2's buffer holds $ah_axe axe(s), not 1"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AI: the Creative Module — the filter's saved stacks, round robin, into the buffer =="
# `CompiledCreativeModule.execute`: walks the filter's raw stacks from a saved
# cursor, offers `itemsPerTick` of each, inserts into the router's own buffer
# and stops at the first entry the buffer takes anything of. Four rigs at
# x = 226…235, three apart (routers facing north):
#   226  creative (filter stone x3, dirt x5) + sender -> the chest north fills
#        with BOTH items, alternating: without the cursor stone would win every
#        operation (it is offered first and always fits an empty buffer)
#   229  creative with an empty filter + sender -> nothing anywhere
#   232  no module, a sender only -> nothing anywhere (control)
#   235  creative (filter stone), buffer seeded with 63 stone, no sender ->
#        exactly 64 and not more: the buffer's stack limit stops it
ctl command "execute in minecraft:the_end run tp @s 230.5 100 2.5" >/dev/null
ailoaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 226 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 235 99 0 | jq -r '.loaded // false')" = true ]; then
        ailoaded=true
        break
    fi
done
[ "$ailoaded" = true ] || fail "the creative rigs' chunks never loaded in phase AI"
for x in 226 229 232 235; do block_at "$x" 0 "$ROUTER[facing=north]"; done
for x in 226 229 232; do block_at "$x" -2 minecraft:chest; done
ctl wait 6
for x in 226 229 232 235; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the creative rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$CREATIVE_MODULE" 1 >/dev/null || fail "give $CREATIVE_MODULE failed (is the creative module in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$CREATIVE_MODULE" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$CREATIVE_MODULE is not in the inventory after give ($held)"
for x in 226 229 235; do
    say "modularrouters install $x 100 0 0 $CREATIVE_MODULE"
    expect_chat "Modular Router: $CREATIVE_MODULE in slot 0"
done
for x in 226 229; do
    say "modularrouters install $x 100 0 1 $SENDER"
    expect_chat "Modular Router: $SENDER in slot 1"
    say "modularrouters direction $x 100 0 1 front"
    expect_chat "Modular Router: slot 1 points front"
done
say "modularrouters install 232 100 0 0 $SENDER"
expect_chat "Modular Router: $SENDER in slot 0"
say "modularrouters direction 232 100 0 0 front"
expect_chat "Modular Router: slot 0 points front"
say "modularrouters filter 226 100 0 0 whitelist minecraft:stone x3"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 226 100 0 0 add minecraft:dirt x5"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 235 100 0 0 whitelist minecraft:stone"
expect_chat "Modular Router: slot 0 filter updated"
expect_info 226 100 0 "module 0 at 226,100,0: $CREATIVE_MODULE dir=none target=none filter whitelist minecraft:stone x3,minecraft:dirt x5"
expect_info 229 100 0 "module 0 at 229,100,0: $CREATIVE_MODULE dir=none target=none filter blacklist none"
ctl command 'data merge block 235 100 0 {Items:[{Slot:0b,id:"minecraft:stone",count:63}]}' >/dev/null
ctl wait 4
# The chest's counts before the timed window: the installs and the filter
# commands above already ran a few operations, and some minted stone before the
# dirt entry existed, so an absolute balance read that setup drift as a failure
# (runs 49947517297 and 50479010784, both 8 stone vs 6 dirt). The window's own
# delta is the round robin this phase asserts. One container read per count:
# the reply carries the whole chest, so the pair cannot straddle an operation.
ai_before=$(ctl container 226 100 -2)
ai_stone0=$(printf '%s' "$ai_before" | jq -r '[((.slots // [])[]) | select(.item == "minecraft:stone") | .count] | add // 0')
ai_dirt0=$(printf '%s' "$ai_before" | jq -r '[((.slots // [])[]) | select(.item == "minecraft:dirt") | .count] | add // 0')
# 200 ticks is ten operations; one operation mints one item per module.
ctl wait 200 >/dev/null
ai_chest=$(ctl container 226 100 -2)
ai_stone=$(( $(printf '%s' "$ai_chest" | jq -r '[((.slots // [])[]) | select(.item == "minecraft:stone") | .count] | add // 0') - ai_stone0 ))
ai_dirt=$(( $(printf '%s' "$ai_chest" | jq -r '[((.slots // [])[]) | select(.item == "minecraft:dirt") | .count] | add // 0') - ai_dirt0 ))
ai_empty=$(count 229 100 -2 minecraft:stone)
ai_modless=$(count 232 100 -2 minecraft:stone)
ai_cap=$(count 235 100 0 minecraft:stone)
echo "  AI in the ten-operation window: creative+sender chest +$ai_stone stone +$ai_dirt dirt, empty-filter chest $ai_empty, module-less chest $ai_modless, capped buffer $ai_cap"
if [ "$SELFTEST" = creative ]; then
    [ "$ai_dirt" = 0 ] || fail "SELFTEST: the creative module minted dirt, so the check is alive"
fi
[ "$ai_stone" -ge 2 ] || fail "AI the round-robin chest holds $ai_stone stone, expected at least 2"
[ "$ai_dirt" -ge 2 ] || fail "AI the round-robin chest holds $ai_dirt dirt, expected at least 2 (the saved cursor must alternate)"
ai_diff=$(( ai_stone - ai_dirt ))
[ "$ai_diff" -ge -1 ] && [ "$ai_diff" -le 1 ] \
    || fail "AI the round-robin chest is unbalanced: $ai_stone stone vs $ai_dirt dirt"
[ "$ai_empty" = 0 ] || fail "AI the empty-filter rig put $ai_empty stone in its chest"
[ "$ai_modless" = 0 ] || fail "AI the module-less rig put $ai_modless stone in its chest"
[ "$ai_cap" = 64 ] || fail "AI the capped buffer holds $ai_cap stone, not 64"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

fi
echo "== AJ: the Filter Round Robin Augment - one filter entry per operation, advancing =="
# `CompiledModule` builds its `Filter` with `roundRobin` = the augment count > 0
# (`CompiledModule.java:79-82`); with it `Filter.test` matches only
# `matchers.get(rrCounter)` (`Filter.java:90-103`) and `cycleRoundRobin` advances
# the saved counter after a successful operation (`Filter.java:113-118`, called at
# `ModularRouterBlockEntity.java:452-457`). Four rigs at x = 505...514, three
# apart, each a router with a void module: a void consumes one buffer item per
# operation and only while the filter accepts the buffer stack, so a fixed wait
# later each buffer is a stable end state, not a snapshot racing the next
# operation (the puller windows did race: four runs, four different readings).
#   505  filter whitelist [stone, dirt] + the augment -> one stone voided, then
#        the cursor is at dirt and dirt refuses stone: minecraft:stone x7
#   508  the identical filter, no augment -> the whole list matches every time,
#        the buffer empties
#   511  one-entry filter [stone] + the augment -> nothing to advance to, empties
#   514  a Creative Module refuses the augment (its limit is 0)
ctl command "execute in minecraft:the_end run tp @s 509.5 100 2.5" >/dev/null
ajloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 505 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 514 99 0 | jq -r '.loaded // false')" = true ]; then
        ajloaded=true
        break
    fi
done
[ "$ajloaded" = true ] || fail "the filter round robin rigs' chunks never loaded in phase AJ"
for x in 505 508 511 514; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
for x in 505 508 511 514; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the filter round robin rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$VOID" 3 >/dev/null || fail "give $VOID failed"
ctl give "$FILTER_ROUND_ROBIN_AUGMENT" 3 >/dev/null \
    || fail "give $FILTER_ROUND_ROBIN_AUGMENT failed (is the augment in this package?)"
ctl give "$CREATIVE_MODULE" 1 >/dev/null || fail "give $CREATIVE_MODULE failed"
ctl wait 4
for x in 505 508 511; do
    say "modularrouters install $x 100 0 0 $VOID"
    expect_chat "Modular Router: $VOID in slot 0"
done
say "modularrouters install 514 100 0 0 $CREATIVE_MODULE"
expect_chat "Modular Router: $CREATIVE_MODULE in slot 0"
say "modularrouters filter 505 100 0 0 whitelist minecraft:stone"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 505 100 0 0 add minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 508 100 0 0 whitelist minecraft:stone"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 508 100 0 0 add minecraft:dirt"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 511 100 0 0 whitelist minecraft:stone"
expect_chat "Modular Router: slot 0 filter updated"
# The item is give-able (above) and named by the tag another mod reads.
unzip -p "$HMOD" data/modularrouters/tags/item/augments.json | grep -q "\"$FILTER_ROUND_ROBIN_AUGMENT\"" \
    || fail "the package's modularrouters:augments tag does not list $FILTER_ROUND_ROBIN_AUGMENT"
# One per module, and none on a Creative Module.
say "modularrouters augment 505 100 0 0 add filter_round_robin"
expect_chat "Modular Router: installed modularrouters:filter_round_robin_augment"
say "modularrouters augment 505 100 0 0 add filter_round_robin"
expect_chat "Modular Router: module 0 already holds 1 filter_round_robin augment(s), its limit"
say "modularrouters augment 511 100 0 0 add filter_round_robin"
expect_chat "Modular Router: installed modularrouters:filter_round_robin_augment"
say "modularrouters augment 514 100 0 0 add filter_round_robin"
expect_chat "Modular Router: module 0 does not take a filter_round_robin augment"
expect_info 505 100 0 "module 0 at 505,100,0: $VOID dir=none target=none augments filter_round_robin"
expect_info 508 100 0 "filter whitelist minecraft:stone,minecraft:dirt"
# The parsed buffer readout, as one container reply (id and count per slot).
aj_held() { ctl container "$1" 100 0 | jq -r '[((.slots // [])[]) | select(.item != null) | "\(.item) x\(.count)"] | join(",")'; }
aj_seed() { ctl command "data merge block $1 100 0 {Items:[{Slot:0b,id:\"$2\",count:$3}]}" >/dev/null; }
aj_seed 505 minecraft:stone 8
aj_seed 508 minecraft:stone 8
aj_seed 511 minecraft:stone 8
ctl wait 220 >/dev/null
aj1_rr=$(aj_held 505)
aj1_plain=$(aj_held 508)
aj1_one=$(aj_held 511)
aj_seed 505 minecraft:dirt 8
ctl wait 60 >/dev/null
aj2_rr=$(aj_held 505)
echo "  AJ buffers: augmented $aj1_rr then $aj2_rr, plain $aj1_plain, one-entry $aj1_one"
if [ "$SELFTEST" = filter_round_robin ]; then
    [ "$aj1_rr" != "minecraft:stone x7" ] || fail "SELFTEST: the round-robin void left $aj1_rr (selftest: must fail)"
fi
[ "$aj1_rr" = "minecraft:stone x7" ] \
    || fail "AJ the augmented void left '$aj1_rr', expected minecraft:stone x7: one entry is tested per operation, then the next entry refuses stone"
[ "$aj1_plain" = "" ] \
    || fail "AJ the un-augmented void left '$aj1_plain', expected the buffer empty: the whole list is tested every operation"
[ "$aj1_one" = "" ] \
    || fail "AJ the one-entry augmented void left '$aj1_one', expected the buffer empty: one entry has nothing to advance to"
[ "$aj2_rr" = "minecraft:dirt x7" ] \
    || fail "AJ after reseeding dirt the augmented void left '$aj2_rr', expected minecraft:dirt x7: the saved cursor was at dirt"
# One frame of the rig for the visual record, in this same leg; a hosted leg
# that cannot render says so instead of claiming a visual check.
ctl tp 505.5 100 3.5 >/dev/null
ctl look-at-block 505 100 0 south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/aj-filter-round-robin.png" >/dev/null 2>&1; then
    echo "  AJ screenshot: $SHOT_DIR/aj-filter-round-robin.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null

echo "== AK: the smart filters - a filter entry that is its own matcher =="
# `Filter.createMatcher` (`Filter.java:62-69`): a filter slot holding a
# `SmartFilterItem` compiles to that item's `IItemMatcher`. The Regex Filter is
# `RegexMatcher` (`RegexMatcher.java:34-43`): every saved pattern is matched
# against the item's registry **path** (the part after the colon),
# case-insensitively, `find` anywhere. The Mod Filter is `ModMatcher`
# (`ModMatcher.java:20-23`): the item's registry **namespace**. Five rigs in a
# column at x = 517, z = -12...0, three apart, each a router with a void
# module: a void consumes one buffer item per operation and only while its
# filter accepts the buffer stack, so after a fixed wait each buffer is a
# stable end state, not a snapshot racing the next operation.
#   517,-12  filter [regex (stone|dirt)] -> seeded dirt: matches, empty
#   517,-9   filter [stone] plain -> seeded dirt: refuses, dirt x8 (differential)
#   517,-6   filter [regex minecraft:dirt] -> seeded dirt: the namespace is not
#            matched, dirt x8 (upstream matches the path)
#   517,-3   filter [mod minecraft] -> seeded stone: matches, empty
#   517,0    filter [mod modularrouters] -> seeded stone: refuses, stone x8
ak_seed() { ctl command "data merge block $1 100 $2 {Items:[{Slot:0b,id:\"$3\",count:$4}]}" >/dev/null; }
ak_held() { ctl container "$1" 100 "$2" | jq -r '[((.slots // [])[]) | select(.item != null) | "\(.item) x\(.count)"] | join(",")'; }
ctl command "execute in minecraft:the_end run tp @s 517.5 100 -6.5" >/dev/null
for z in -12 -9 -6 -3 0; do block_at 517 "$z" "$ROUTER[facing=north]"; done
ctl wait 6
for z in -12 -9 -6 -3 0; do
    [ "$(state 517 99 "$z")" = "minecraft:stone" ] \
        || fail "the smart filter rig at 517,100,$z has no floor: $(state 517 99 "$z")"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$VOID" 5 >/dev/null || fail "give $VOID failed"
ctl give "$REGEX_FILTER" 1 >/dev/null \
    || fail "give $REGEX_FILTER failed (is the regex filter in this package?)"
ctl give "$MOD_FILTER" 1 >/dev/null \
    || fail "give $MOD_FILTER failed (is the mod filter in this package?)"
ctl wait 4
for id in "$REGEX_FILTER" "$MOD_FILTER"; do
    held=$(ctl inventory | jq -r --arg i "$id" '.counts[$i] // 0')
    [ "$held" -ge 1 ] || fail "$id is not in the inventory after give ($held)"
done
for z in -12 -9 -6 -3 0; do
    say "modularrouters install 517 100 $z 0 $VOID"
    expect_chat "Modular Router: $VOID in slot 0"
done
say "modularrouters filter 517 100 -12 0 whitelist $REGEX_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 517 100 -12 0 0 add (stone|dirt)"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 517 100 -9 0 whitelist minecraft:stone"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters filter 517 100 -6 0 whitelist $REGEX_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 517 100 -6 0 0 add minecraft:dirt"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 517 100 -3 0 whitelist $MOD_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 517 100 -3 0 0 add minecraft"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 517 100 0 0 whitelist $MOD_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 517 100 0 0 0 add modularrouters"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
# The saved payload is what /modularrouters info reads back: the smart filter
# item with its entries in brackets.
expect_info 517 100 -12 "filter whitelist $REGEX_FILTER[(stone|dirt)]"
expect_info 517 100 -3 "filter whitelist $MOD_FILTER[minecraft]"
ak_seed 517 -12 minecraft:dirt 8
ak_seed 517 -9 minecraft:dirt 8
ak_seed 517 -6 minecraft:dirt 8
ak_seed 517 -3 minecraft:stone 8
ak_seed 517 0 minecraft:stone 8
ctl wait 220 >/dev/null
ak1_regex=$(ak_held 517 -12)
ak1_plain=$(ak_held 517 -9)
ak1_ns=$(ak_held 517 -6)
ak1_mod=$(ak_held 517 -3)
ak1_other=$(ak_held 517 0)
echo "  AK buffers: regex $ak1_regex, plain $ak1_plain, namespaced $ak1_ns, mod $ak1_mod, other-mod $ak1_other"
if [ "$SELFTEST" = smart_filter ]; then
    [ "$ak1_regex" != "" ] || fail "SELFTEST: the regex void emptied $ak1_regex (selftest: must fail)"
fi
[ "$ak1_regex" = "" ] \
    || fail "AK the regex void left '$ak1_regex', expected the buffer empty: the regex (stone|dirt) matches dirt"
[ "$ak1_plain" = "minecraft:dirt x8" ] \
    || fail "AK the plain whitelist left '$ak1_plain', expected minecraft:dirt x8: a plain stone entry refuses dirt"
[ "$ak1_ns" = "minecraft:dirt x8" ] \
    || fail "AK the namespaced regex left '$ak1_ns', expected minecraft:dirt x8: upstream matches the path after the colon"
[ "$ak1_mod" = "" ] \
    || fail "AK the mod filter void left '$ak1_mod', expected the buffer empty: minecraft is the stone's namespace"
[ "$ak1_other" = "minecraft:stone x8" ] \
    || fail "AK the other-mod filter left '$ak1_other', expected minecraft:stone x8: modularrouters is not the stone's namespace"
# One frame of the rig for the visual record, in this same leg; a hosted leg
# that cannot render says so instead of claiming a visual check.
ctl tp 517.5 100 -5.5 >/dev/null
ctl look-at-block 517 100 -6 south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/ak-smart-filter.png" >/dev/null 2>&1; then
    echo "  AK screenshot: $SHOT_DIR/ak-smart-filter.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null

echo "== AL: the bulk item and tag filters - a saved stack list and the game's tags =="
# `BulkItemMatcher` tests the filter's saved stacks (`SetofItemStack`, which with
# the default module flags compares the item id), and `TagMatcher` tests
# `tagList.stream().anyMatch(stack::is)` - the game's merged tags. Five rigs in
# a column at x = 519, three apart, each a router with a void module (which
# consumes one buffer item per operation while its filter accepts it):
#   519,-12  filter [bulk stone] -> seeded stone: matches, empty
#   519,-9   filter [bulk stone] -> seeded dirt: refuses, dirt x8 (differential)
#   519,-6   filter [tag minecraft:logs] -> seeded oak log: matches, empty
#   519,-3   filter [tag minecraft:logs] -> seeded stone: refuses, stone x8
#   519,0    filter [tag modularrouters:not_a_tag] -> seeded oak log: refuses
al_seed() { ctl command "data merge block $1 100 $2 {Items:[{Slot:0b,id:\"$3\",count:$4}]}" >/dev/null; }
al_held() { ctl container "$1" 100 "$2" | jq -r '[((.slots // [])[]) | select(.item != null) | "\(.item) x\(.count)"] | join(",")'; }
ctl command "execute in minecraft:the_end run tp @s 519.5 100 -6.5" >/dev/null
for z in -12 -9 -6 -3 0; do block_at 519 "$z" "$ROUTER[facing=north]"; done
ctl wait 6
for z in -12 -9 -6 -3 0; do
    [ "$(state 519 99 "$z")" = "minecraft:stone" ] \
        || fail "the second smart filter rig at 519,100,$z has no floor: $(state 519 99 "$z")"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$VOID" 5 >/dev/null || fail "give $VOID failed"
ctl give "$BULK_FILTER" 1 >/dev/null \
    || fail "give $BULK_FILTER failed (is the bulk item filter in this package?)"
ctl give "$TAG_FILTER" 1 >/dev/null \
    || fail "give $TAG_FILTER failed (is the tag filter in this package?)"
ctl wait 4
for id in "$BULK_FILTER" "$TAG_FILTER"; do
    held=$(ctl inventory | jq -r --arg i "$id" '.counts[$i] // 0')
    [ "$held" -ge 1 ] || fail "$id is not in the inventory after give ($held)"
done
for z in -12 -9 -6 -3 0; do
    say "modularrouters install 519 100 $z 0 $VOID"
    expect_chat "Modular Router: $VOID in slot 0"
done
say "modularrouters filter 519 100 -12 0 whitelist $BULK_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 519 100 -12 0 0 add minecraft:stone"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 519 100 -9 0 whitelist $BULK_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 519 100 -9 0 0 add minecraft:stone"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 519 100 -6 0 whitelist $TAG_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 519 100 -6 0 0 add minecraft:logs"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 519 100 -3 0 whitelist $TAG_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 519 100 -3 0 0 add minecraft:logs"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters filter 519 100 0 0 whitelist $TAG_FILTER"
expect_chat "Modular Router: slot 0 filter updated"
say "modularrouters smart 519 100 0 0 0 add modularrouters:not_a_tag"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
# The saved payload is what /modularrouters info reads back: the filter item
# with its entries in brackets.
expect_info 519 100 -12 "filter whitelist $BULK_FILTER[minecraft:stone]"
expect_info 519 100 -6 "filter whitelist $TAG_FILTER[minecraft:logs]"
al_seed 519 -12 minecraft:stone 8
al_seed 519 -9 minecraft:dirt 8
al_seed 519 -6 minecraft:oak_log 8
al_seed 519 -3 minecraft:stone 8
al_seed 519 0 minecraft:oak_log 8
ctl wait 220 >/dev/null
al1_bulk=$(al_held 519 -12)
al1_bulk_no=$(al_held 519 -9)
al1_tag=$(al_held 519 -6)
al1_tag_no=$(al_held 519 -3)
al1_tag_unknown=$(al_held 519 0)
echo "  AL buffers: bulk $al1_bulk, bulk-no $al1_bulk_no, tag $al1_tag, tag-no $al1_tag_no, tag-unknown $al1_tag_unknown"
if [ "$SELFTEST" = smart_filter_2 ]; then
    [ "$al1_tag" != "" ] || fail "SELFTEST: the tag void emptied $al1_tag (selftest: must fail)"
fi
[ "$al1_bulk" = "" ] \
    || fail "AL the bulk filter void left '$al1_bulk', expected the buffer empty: minecraft:stone is in its saved list"
[ "$al1_bulk_no" = "minecraft:dirt x8" ] \
    || fail "AL the bulk filter void over dirt left '$al1_bulk_no', expected minecraft:dirt x8: only the saved id matches"
[ "$al1_tag" = "" ] \
    || fail "AL the tag filter void left '$al1_tag', expected the buffer empty: oak_log is in minecraft:logs"
[ "$al1_tag_no" = "minecraft:stone x8" ] \
    || fail "AL the tag filter void over stone left '$al1_tag_no', expected minecraft:stone x8: stone is not in minecraft:logs"
[ "$al1_tag_unknown" = "minecraft:oak_log x8" ] \
    || fail "AL the unknown-tag void left '$al1_tag_unknown', expected minecraft:oak_log x8: an unknown tag has no members"
# One frame of the rig for the visual record, in this same leg; a hosted leg
# that cannot render says so instead of claiming a visual check.
ctl tp 519.5 100 3.5 >/dev/null
ctl look-at-block 519 100 0 south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/al-smart-filter-2.png" >/dev/null 2>&1; then
    echo "  AL screenshot: $SHOT_DIR/al-smart-filter-2.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null

echo "== AM: the inspection filter - comparisons over the stack's own values =="
# `InspectionMatcher.matchItem` evaluates every saved comparison against the
# stack being tested: durability/fluid/energy are percentages, enchant the
# highest enchantment level and food the nutrition. Nine rigs in a column at
# x = 521, three apart, each a router with a void module (which consumes one
# buffer item per operation while its filter accepts the stack), so each
# buffer is a stable end state after the wait:
#   521,-12  [durability lt 50]  worn iron pickaxe (20%)   -> empty
#   521,-9   [durability lt 50]  pristine pickaxe (100%)   -> x1 (differential)
#   521,-6   [durability ge 50]  worn pickaxe               -> x1 (the reversed comparison)
#   521,-3   [food ge 4]         apple (nutrition 4)        -> empty
#   521,0    [food ge 5]         apple                      -> x8 (differential)
#   521,3    [enchant ge 2]      enchanted book (sharpness 2) -> empty
#   521,6    [fluid ge 50]       water bucket (100%)        -> empty
#   521,9    [food ge 4, food lt 4] match-any + apple       -> empty
#   521,12   [food ge 4, food lt 4] match-all + apple       -> x8 (the join mode)
am_seed() { ctl command "data merge block 521 100 $1 {Items:[{Slot:0b,id:\"$2\",count:$3$4}]}" >/dev/null; }
am_held() { ctl container 521 100 "$1" | jq -r '[((.slots // [])[]) | select(.item != null) | "\(.item) x\(.count)"] | join(",")'; }
ctl command "execute in minecraft:the_end run tp @s 521.5 100 -6.5" >/dev/null
for z in -12 -9 -6 -3 0 3 6 9 12; do block_at 521 "$z" "$ROUTER[facing=north]"; done
ctl wait 6
for z in -12 -9 -6 -3 0 3 6 9 12; do
    [ "$(state 521 99 "$z")" = "minecraft:stone" ] \
        || fail "the inspection rig at 521,100,$z has no floor: $(state 521 99 "$z")"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give "$VOID" 9 >/dev/null || fail "give $VOID failed"
ctl give "$INSPECTION_FILTER" 1 >/dev/null \
    || fail "give $INSPECTION_FILTER failed (is the inspection filter in this package?)"
ctl wait 4
held=$(ctl inventory | jq -r --arg i "$INSPECTION_FILTER" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$INSPECTION_FILTER is not in the inventory after give ($held)"
for z in -12 -9 -6 -3 0 3 6 9 12; do
    say "modularrouters install 521 100 $z 0 $VOID"
    expect_chat "Modular Router: $VOID in slot 0"
done
# The filter entry first, then its comparisons through `/modularrouters
# smart` - the stand-in for the filter's own GUI, as for every smart filter.
for z in -12 -9 -6 -3 0 3 6 9 12; do
    say "modularrouters filter 521 100 $z 0 whitelist $INSPECTION_FILTER"
    expect_chat "Modular Router: slot 0 filter updated"
done
say "modularrouters smart 521 100 -12 0 0 add durability lt 50"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters smart 521 100 -9 0 0 add durability lt 50"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters smart 521 100 -6 0 0 add durability ge 50"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters smart 521 100 -3 0 0 add food ge 4"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters smart 521 100 0 0 0 add food ge 5"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters smart 521 100 3 0 0 add enchant ge 2"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
say "modularrouters smart 521 100 6 0 0 add fluid ge 50"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
for z in 9 12; do
    say "modularrouters smart 521 100 $z 0 0 add food ge 4"
    expect_chat "Modular Router: slot 0 filter entry 0 updated"
    # The reply names the filter ENTRY (0), not the comparison just added: the
    # comparisons live inside one entry's payload.
    say "modularrouters smart 521 100 $z 0 0 add food lt 4"
    expect_chat "Modular Router: slot 0 filter entry 0 updated"
done
say "modularrouters smart 521 100 12 0 0 match all"
expect_chat "Modular Router: slot 0 filter entry 0 updated"
# The saved payload is what /modularrouters info reads back: the filter item
# with its comparisons in brackets, and the join mode when it is match-all.
expect_info 521 100 -12 "filter whitelist $INSPECTION_FILTER[durability lt 50]"
expect_info 521 100 9 "filter whitelist $INSPECTION_FILTER[food ge 4,food lt 4]"
expect_info 521 100 12 "filter whitelist $INSPECTION_FILTER[food ge 4,food lt 4] match-all"
am_seed -12 minecraft:iron_pickaxe 1 ',components:{"minecraft:damage":200}'
am_seed -9 minecraft:iron_pickaxe 1 ''
am_seed -6 minecraft:iron_pickaxe 1 ',components:{"minecraft:damage":200}'
am_seed -3 minecraft:apple 8 ''
am_seed 0 minecraft:apple 8 ''
am_seed 3 minecraft:enchanted_book 1 ',components:{"minecraft:stored_enchantments":{levels:{"minecraft:sharpness":2}}}'
am_seed 6 minecraft:water_bucket 1 ''
am_seed 9 minecraft:apple 8 ''
am_seed 12 minecraft:apple 8 ''
ctl wait 260 >/dev/null
am1_dur=$(am_held -12)
am2_pristine=$(am_held -9)
am3_reversed=$(am_held -6)
am4_food=$(am_held -3)
am5_food_no=$(am_held 0)
am6_enchant=$(am_held 3)
am7_fluid=$(am_held 6)
am8_any=$(am_held 9)
am9_all=$(am_held 12)
echo "  AM buffers: dur $am1_dur, pristine $am2_pristine, reversed $am3_reversed, food $am4_food, food-no $am5_food_no, enchant $am6_enchant, fluid $am7_fluid, any $am8_any, all $am9_all"
if [ "$SELFTEST" = smart_filter_3 ]; then
    [ "$am1_dur" != "" ] || fail "SELFTEST: the durability void emptied $am1_dur (selftest: must fail)"
fi
[ "$am1_dur" = "" ] \
    || fail "AM the worn-pickaxe void left '$am1_dur', expected the buffer empty: 20% durability is below 50"
[ "$am2_pristine" = "minecraft:iron_pickaxe x1" ] \
    || fail "AM the pristine-pickaxe void left '$am2_pristine', expected minecraft:iron_pickaxe x1: 100% is not below 50"
[ "$am3_reversed" = "minecraft:iron_pickaxe x1" ] \
    || fail "AM the reversed-comparison void left '$am3_reversed', expected minecraft:iron_pickaxe x1: 20 is not at least 50"
[ "$am4_food" = "" ] \
    || fail "AM the apple void left '$am4_food', expected the buffer empty: an apple's nutrition is 4"
[ "$am5_food_no" = "minecraft:apple x8" ] \
    || fail "AM the apple void under food ge 5 left '$am5_food_no', expected minecraft:apple x8"
[ "$am6_enchant" = "" ] \
    || fail "AM the enchanted-book void left '$am6_enchant', expected the buffer empty: sharpness 2 is at least 2"
[ "$am7_fluid" = "" ] \
    || fail "AM the water-bucket void left '$am7_fluid', expected the buffer empty: a water bucket is 100% full"
[ "$am8_any" = "" ] \
    || fail "AM the match-any void left '$am8_any', expected the buffer empty: food ge 4 matches"
[ "$am9_all" = "minecraft:apple x8" ] \
    || fail "AM the match-all void left '$am9_all', expected minecraft:apple x8: food lt 4 does not match"
# One frame of the rig for the visual record, in this same leg.
ctl tp 521.5 100 6.5 >/dev/null
ctl look-at-block 521 100 3 south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/am-inspection-filter.png" >/dev/null 2>&1; then
    echo "  AM screenshot: $SHOT_DIR/am-inspection-filter.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null

echo "== AN: the Redstone Augment - a module runs by its saved redstone mode =="
# `RedstoneBehaviour.shouldRun` (logic/settings/RedstoneBehaviour.java) gates
# every module in the router's operation once its saved mode is set: ALWAYS
# (the default) ignores redstone, LOW runs while unpowered, HIGH while powered,
# PULSE only on a rising edge, NEVER never. The augment is what makes the mode
# settable (the module screen's redstone button is invisible without it,
# ModuleScreen.java:186). Six rigs in a column at x = 523, three apart; each
# router holds a puller in slot 0 pointing north at a chest of stone, and a
# redstone block placed south of the router is what powers it:
#   -12  HIGH   chest 6: nothing unpowered, 6 in the buffer once powered
#    -9  no augment (ALWAYS): 6 unpowered, 12 after a re-seed and power
#    -6  LOW    chest 6: 6 unpowered, stays 6 powered (re-seeded), 12 unpowered
#    -3  NEVER: nothing in either state
#     0  PULSE  chest 8: nothing, exactly 1 on the rising edge, still 1, 2 on the next
#     3  the command gate (refused with no augment) and the augment's limit
an_seed() { ctl command "data merge block 523 100 $(( $1 - 1 )) {Items:[{Slot:0b,id:\"$2\",count:$3b}]}" >/dev/null; }
an_held() { ctl container 523 100 "$1" | jq -r '[((.slots // [])[]) | select(.item != null) | "\(.item) x\(.count)"] | join(",")'; }
an_power() { block_at 523 "$(( $1 + 1 ))" minecraft:redstone_block; }
an_unpower() { block_at 523 "$(( $1 + 1 ))" minecraft:air; }
ctl command "execute in minecraft:the_end run tp @s 523.5 100 -6.5" >/dev/null
for z in -12 -9 -6 -3 0 3; do
    block_at 523 "$z" "$ROUTER[facing=north]"
    block_at 523 "$(( z - 1 ))" minecraft:chest
done
ctl wait 6
for z in -12 -9 -6 -3 0 3; do
    [ "$(state 523 99 "$z")" = "minecraft:stone" ] \
        || fail "the redstone rig at 523,100,$z has no floor: $(state 523 99 $z)"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl wait 3
for z in -12 -9 -6 -3 0 3; do
    say "modularrouters install 523 100 $z 0 $PULLER"
    expect_chat "Modular Router: $PULLER in slot 0"
    say "modularrouters direction 523 100 $z 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
# The augment is installed by command into the module's four slots.
for z in -12 -6 -3 0; do
    say "modularrouters augment 523 100 $z 0 add redstone"
    expect_chat "Modular Router: installed modularrouters:redstone_augment"
done
say "modularrouters redstone 523 100 -12 0 high"
expect_chat "Modular Router: module 0 redstone mode high"
say "modularrouters redstone 523 100 -6 0 low"
expect_chat "Modular Router: module 0 redstone mode low"
say "modularrouters redstone 523 100 -3 0 never"
expect_chat "Modular Router: module 0 redstone mode never"
say "modularrouters redstone 523 100 0 0 pulse"
expect_chat "Modular Router: module 0 redstone mode pulse"
expect_info 523 100 -12 "redstone=high"
expect_info 523 100 0 "redstone=pulse"
# The setting is the augment's: without it the command is refused, and the
# augment itself is limited to one per module.
say "modularrouters redstone 523 100 3 0 high"
expect_chat "Modular Router: module 0 has no redstone augment"
say "modularrouters augment 523 100 3 0 add redstone"
expect_chat "Modular Router: installed modularrouters:redstone_augment"
say "modularrouters augment 523 100 3 0 add redstone"
expect_chat "Modular Router: module 0 already holds 1 redstone augment(s), its limit"
say "modularrouters redstone 523 100 3 0 high"
expect_chat "Modular Router: module 0 redstone mode high"

# Seed every source chest and drain the first window (no redstone anywhere).
an_seed -12 minecraft:stone 6
an_seed -9 minecraft:stone 6
an_seed -6 minecraft:stone 6
an_seed -3 minecraft:stone 6
an_seed 0 minecraft:stone 8
ctl wait 140 >/dev/null
an1_off=$(an_held -12); an2_off=$(an_held -9); an3_off=$(an_held -6); an4_off=$(an_held -3); an5_off=$(an_held 0)
# Read before the powered window drains it: the HIGH source must still hold six.
an1_src=$(count 523 100 -13 minecraft:stone)
echo "  AN unpowered: high $an1_off, plain $an2_off, low $an3_off, never $an4_off, pulse $an5_off"
# Power the rigs; the differential and the LOW rig get their chests re-seeded
# so a pull in this window would show in the buffer.
an_power -12; an_power -9; an_power -6; an_power -3; an_power 0
an_seed -9 minecraft:stone 6
an_seed -6 minecraft:stone 6
ctl wait 140 >/dev/null
an1_on=$(an_held -12); an2_on=$(an_held -9); an3_on=$(an_held -6); an4_on=$(an_held -3); an5_on=$(an_held 0)
echo "  AN powered: high $an1_on, plain $an2_on, low $an3_on, never $an4_on, pulse $an5_on"
if [ "$SELFTEST" = redstone ]; then
    [ "$an1_on" != "minecraft:stone x6" ] || fail "SELFTEST: the powered puller pulled $an1_on (selftest: must fail)"
fi
[ "$an1_off" = "" ] || fail "AN the HIGH puller pulled '$an1_off' unpowered, expected nothing"
[ "$an1_src" = 6 ] || fail "AN the HIGH source held $an1_src stone after the unpowered window, expected 6"
[ "$an1_on" = "minecraft:stone x6" ] || fail "AN the HIGH puller left '$an1_on' powered, expected minecraft:stone x6"
[ "$an2_off" = "minecraft:stone x6" ] || fail "AN the plain puller left '$an2_off' unpowered, expected minecraft:stone x6 (the differential)"
[ "$an2_on" = "minecraft:stone x12" ] || fail "AN the plain puller left '$an2_on' powered, expected minecraft:stone x12"
[ "$an3_off" = "minecraft:stone x6" ] || fail "AN the LOW puller left '$an3_off' unpowered, expected minecraft:stone x6"
[ "$an3_on" = "minecraft:stone x6" ] || fail "AN the LOW puller left '$an3_on' powered, expected minecraft:stone x6 (a redstone block stops it)"
{ [ "$an4_off" = "" ] && [ "$an4_on" = "" ]; } || fail "AN the NEVER puller moved: '$an4_off' / '$an4_on', expected nothing"
[ "$an5_off" = "" ] || fail "AN the PULSE puller pulled '$an5_off' with no signal, expected nothing"
[ "$an5_on" = "minecraft:stone x1" ] || fail "AN the PULSE puller left '$an5_on' after one rising edge, expected minecraft:stone x1"
# A held signal is not a pulse: another window changes nothing, and a second
# rising edge pulls exactly one more.
ctl wait 140 >/dev/null
an5_held=$(an_held 0)
echo "  AN pulse held: $an5_held"
[ "$an5_held" = "minecraft:stone x1" ] || fail "AN the PULSE puller left '$an5_held' while the signal stayed on, expected minecraft:stone x1"
an_unpower 0
ctl wait 60 >/dev/null
an_power 0
ctl wait 140 >/dev/null
an5_again=$(an_held 0)
echo "  AN pulse again: $an5_again"
[ "$an5_again" = "minecraft:stone x2" ] || fail "AN the PULSE puller left '$an5_again' after the second rising edge, expected minecraft:stone x2"
# The LOW rig resumes when the signal goes: another six arrive.
an_unpower -6
ctl wait 140 >/dev/null
an3_again=$(an_held -6)
echo "  AN low unpowered again: $an3_again"
[ "$an3_again" = "minecraft:stone x12" ] || fail "AN the LOW puller left '$an3_again' after the signal left, expected minecraft:stone x12"
# One frame of the rig for the visual record, in this same leg; a hosted leg
# that cannot render says so instead of claiming a visual check.
ctl tp 523.5 100 5.5 >/dev/null
ctl look-at-block 523 100 3 south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/an-redstone-augment.png" >/dev/null 2>&1; then
    echo "  AN screenshot: $SHOT_DIR/an-redstone-augment.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AO: the Mimic Augment - a template frame answers as its camouflage =="
# `MimicAugment.getMaxAugments` is 1 on the Extruder Mk2 and 0 on every other
# module (MimicAugment.java); a frame an arm carrying it places saves
# `Mimic:1b` (CompiledExtruderModule2.execute -> setExtendedMimic) and
# `CamouflageableBlock` then answers the camouflage's light, explosion
# resistance and destroy progress, while `TemplateFrameBlockEntity`'s update
# tag sends the camouflage to the client so its light engine can ask too.
# Four rigs in a row, each a router holding an Extruder Mk2 whose one-entry
# template is the block named, powered from behind so the arm stays out:
#   518  no mimic + glowstone   far from the mimic rig: light 0 (the differential)
#   528  mimic    + obsidian   the frame takes obsidian's hardness
#   531  no mimic + obsidian   the differential: the frame keeps its own
#   537  mimic    + glowstone  the frame emits glowstone's light 15
# The break is the hardness proof: `ctl break` mines with the held diamond
# pickaxe and replies `ticks`, so the mimicked frame must take the obsidian's
# count and the plain one a fraction of it.
frame_mimic() { # frame_mimic X Z: the Mimic flag of the frame at X,100,Z
    ctl command "execute in minecraft:the_end run data get block $1 100 $2 Mimic" \
        | jq -r '.chat[0] // ""'
}
ao_break() { # ao_break X Y Z: the ticks the held diamond pickaxe takes there
    # Stand two east and two south of the target (every coordinate stays
    # positive for the ctl parser, and the east face is visible), the same
    # teleport shape block_at uses everywhere.
    ctl tp "$(( $1 + 2 )).5" 100 "$(( $3 + 2 )).5" >/dev/null
    ctl wait 8 >/dev/null
    ctl break "$1" "$2" "$3" | jq -r '.ticks // 0'
}
ctl command "execute in minecraft:the_end run fill 517 99 -4 540 99 6 minecraft:stone" >/dev/null
for x in 518 528 531 537; do
    block_at "$x" 0 "$ROUTER[facing=north]"
    block_at "$x" -1 minecraft:air
done
ctl tp 532.5 100 3.5 >/dev/null
ctl wait 10 >/dev/null
for x in 518 528 531 537; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the mimic rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl wait 3
for x in 518 528 531 537; do
    say "modularrouters install $x 100 0 0 $EXTRUDER2"
    expect_chat "Modular Router: $EXTRUDER2 in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
say "modularrouters template 518 100 0 0 0 1 minecraft:glowstone"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:glowstone x1"
say "modularrouters template 528 100 0 0 0 1 minecraft:obsidian"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:obsidian x1"
say "modularrouters template 531 100 0 0 0 1 minecraft:obsidian"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:obsidian x1"
say "modularrouters template 537 100 0 0 0 1 minecraft:glowstone"
expect_chat "Modular Router: module 0 template slot 0 holds minecraft:glowstone x1"
# The augment is the Extruder Mk2's alone (MimicAugment.getMaxAugments).
for x in 528 537; do
    say "modularrouters augment $x 100 0 0 add mimic"
    expect_chat "Modular Router: installed modularrouters:mimic_augment (1 in module 0, 1 of 4 augment slot(s) used)"
done
say "modularrouters augment 528 100 0 0 add mimic"
expect_chat "Modular Router: module 0 already holds 1 mimic augment(s), its limit"
block_at 528 3 "$ROUTER[facing=north]"
say "modularrouters install 528 100 3 0 $PULLER"
expect_chat "Modular Router: $PULLER in slot 0"
say "modularrouters augment 528 100 3 0 add mimic"
expect_chat "Modular Router: module 0 does not take a mimic augment"
for x in 518 528 531 537; do block_at "$x" 1 minecraft:redstone_block; done
ctl wait 100 >/dev/null
ao1_block=$(state 518 100 -1); ao1_mimic=$(frame_mimic 518 -1)
ao2_block=$(state 528 100 -1); ao2_mimic=$(frame_mimic 528 -1); ao2_camo=$(frame_camo 528 -1)
ao3_block=$(state 531 100 -1); ao3_mimic=$(frame_mimic 531 -1)
ao4_block=$(state 537 100 -1); ao4_mimic=$(frame_mimic 537 -1); ao4_camo=$(frame_camo 537 -1)
ao1_light=$(ctl light 518 100 -1 518 100 -1 | jq -r '.block // "."')
ao4_light=$(ctl light 537 100 -1 537 100 -1 | jq -r '.block // "."')
echo "  AO frames: plain/glowstone [$ao1_block] Mimic [$ao1_mimic]; mimic/obsidian [$ao2_block] Mimic [$ao2_mimic] camo [$ao2_camo]; plain/obsidian [$ao3_block] Mimic [$ao3_mimic]; mimic/glowstone [$ao4_block] Mimic [$ao4_mimic] camo [$ao4_camo]"
echo "  AO light at the plain glowstone frame: $ao1_light (0); at the mimicked one: $ao4_light (f is 15)"
for b in "$ao1_block" "$ao2_block" "$ao3_block" "$ao4_block"; do
    case "$b" in modularrouters:template_frame*) ;; *) fail "AO an arm placed $b, not a template frame" ;; esac
done
case "$ao2_mimic" in *1b*) ;; *) fail "AO the augmented frame does not read Mimic:1b [$ao2_mimic]" ;; esac
case "$ao3_mimic" in *0b*) ;; *) fail "AO the plain frame does not read Mimic:0b [$ao3_mimic]" ;; esac
case "$ao4_mimic" in *1b*) ;; *) fail "AO the glowstone frame does not read Mimic:1b [$ao4_mimic]" ;; esac
case "$ao1_mimic" in *0b*) ;; *) fail "AO the plain glowstone frame does not read Mimic:0b [$ao1_mimic]" ;; esac
case "$ao2_camo" in *minecraft:obsidian*) ;; *) fail "AO2 the frame does not camouflage obsidian: [$ao2_camo]" ;; esac
case "$ao4_camo" in *minecraft:glowstone*) ;; *) fail "AO4 the frame does not camouflage glowstone: [$ao4_camo]" ;; esac
[ "$ao1_light" = "0" ] || fail "AO the plain glowstone frame emits light '$ao1_light', expected 0 (the differential)"
[ "$ao4_light" = "f" ] || fail "AO the mimicked glowstone frame emits light '$ao4_light', expected f (15)"
# The hardness comparison: the frame with the augment breaks in the ore's
# ticks; without it, several times faster.
block_at 536 3 minecraft:obsidian
ctl command "gamemode survival @s" >/dev/null
ctl wait 3
ctl give minecraft:diamond_pickaxe 1 >/dev/null
ctl wait 4
ctl select minecraft:diamond_pickaxe >/dev/null || fail "no diamond pickaxe in the hotbar"
ao_ore=$(ao_break 536 100 3)
ao_mimic=$(ao_break 528 100 -1)
ao_plain=$(ao_break 531 100 -1)
echo "  AO break ticks: obsidian $ao_ore, mimicked frame $ao_mimic, plain frame $ao_plain"
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
if [ "$SELFTEST" = mimic ]; then
    # Counterfactual: invert the mimic comparison. On the real port the
    # mimicked frame takes the obsidian's count, so this variant must fail.
    [ "$ao_mimic" -lt "$(( ao_ore / 2 ))" ] \
        || fail "SELFTEST: the mimicked frame took the ore's $ao_ore ticks ($ao_mimic), so the comparison is alive (selftest: must fail)"
fi
[ "$ao_ore" -gt 100 ] || fail "AO the obsidian control took only $ao_ore ticks, expected the diamond pickaxe's ~188"
ao_low=$(( ao_ore * 3 / 4 )); ao_high=$(( ao_ore * 5 / 4 ))
[ "$ao_mimic" -ge "$ao_low" ] && [ "$ao_mimic" -le "$ao_high" ] \
    || fail "AO the mimicked frame took $ao_mimic ticks, not the obsidian's $ao_ore (+/- 25%)"
[ "$ao_plain" -lt "$(( ao_ore / 4 ))" ] \
    || fail "AO the plain frame took $ao_plain ticks, expected a fraction of the obsidian's $ao_ore (the differential)"
# One frame of the rig for the visual record, in this same leg; a hosted leg
# that cannot render says so instead of claiming a visual check.
ctl tp 535.5 100 2.5 >/dev/null
ctl look-at-block 537 100 -1 south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/ao-mimic-augment.png" >/dev/null 2>&1; then
    echo "  AO screenshot: $SHOT_DIR/ao-mimic-augment.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AP: the Pickup Delay Augment - a thrown stack waits before it can be collected =="
# `PickupDelayAugment.getMaxAugments` is 20 on the Dropper Module - upstream
# tests `instanceof DropperModule`, and the Flinger extends it - and 0 on every
# other module; `TICKS_PER_AUGMENT` is 10 and `CompiledDropperModule` stamps
# `count * 10` on the item entity it throws (`item.setPickUpDelay`), so a
# dropped stack cannot be collected for that many ticks.
#
# The collector is the player, not a hopper: this pin's hopper takes item
# entities with no pickup-delay test at all (`suck_item_entities` filters the
# box and the quarantine only), so a hopper cannot see the difference -
# measured, recorded in notes.md. `ItemEntity.playerTouch` does refuse a stack
# whose delay is not zero, which is exactly the behaviour the augment changes.
#
# Two droppers point north, the player stays clear while they throw, and the
# delay is read from the item entity itself: `Age` counts up every tick and
# `PickupDelay` down, so their sum is the stamped delay exactly, whenever it is
# read. Rig A at 515 carries twenty augments (its slot limit, from a 25-strong
# save the read cuts) and rig B at 516 none; the 200-tick value is robust to
# ctl's round-trip jitter where a 20-tick window is not (the exact 10 per
# augment is the unit test's). Walking the player in then collects both: the
# plain one at once, the augmented one only after its delay expired.
ap_nbt() { # ap_nbt X: "PickupDelay Age" of the item entity in the block at X,100,-1
    local reply
    reply=$(ctl command "execute in minecraft:the_end run data get entity @e[type=minecraft:item,x=$1,y=99,z=-2,dx=0,dy=3,dz=2,limit=1]" \
        | jq -r '.chat[0] // ""')
    echo "  AP nbt $1: $reply" >&2
    printf '%s %s\n' \
        "$(sed -n 's/.*PickupDelay: *\([0-9][0-9]*\)s.*/\1/p' <<<"$reply")" \
        "$(sed -n 's/.*Age: *\([0-9][0-9]*\)s.*/\1/p' <<<"$reply")"
}
for x in 515 516 501; do block_at "$x" 0 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 516.5 100 2.5 >/dev/null
ctl wait 10
for x in 515 516 501; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the pickup rig at $x,100,0 has no floor: $(state "$x" 99 0)"
    [ "$(state "$x" 100 -1)" = "minecraft:air" ] \
        || fail "the drop block at $x,100,-1 is not air: $(state "$x" 100 -1)"
done
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl wait 6
for x in 515 516; do
    say "modularrouters install $x 100 0 0 $DROPPER"
    expect_chat "Modular Router: $DROPPER in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
say "modularrouters install 501 100 0 0 $PULLER"
expect_chat "Modular Router: $PULLER in slot 0"
ctl command "clear @s" >/dev/null
ctl give "$PICKUP_DELAY_AUGMENT" 1 >/dev/null \
    || fail "give $PICKUP_DELAY_AUGMENT failed (is the augment in this package?)"
ctl wait 3
held=$(ctl inventory | jq -r --arg i "$PICKUP_DELAY_AUGMENT" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$PICKUP_DELAY_AUGMENT is not in the inventory after give ($held)"
unzip -p "$HMOD" data/modularrouters/tags/item/augments.json | grep -q "\"$PICKUP_DELAY_AUGMENT\"" \
    || fail "the package's modularrouters:augments tag does not list $PICKUP_DELAY_AUGMENT"
echo "  the pickup delay augment reads back from the inventory and the augments tag lists it"
ctl command "clear @s" >/dev/null
# The limit is the Dropper's and the Flinger's alone (20); a puller takes none.
say "modularrouters augment 501 100 0 0 add pickup_delay"
expect_chat "Modular Router: module 0 does not take a pickup_delay augment"
for _ in 1 2; do say "modularrouters augment 515 100 0 0 add pickup_delay"; done
expect_chat "Modular Router: installed modularrouters:pickup_delay_augment (2 in module 0"
expect_info 515 100 0 "augments pickup_delay x2"
# A saved 25 is cut to the slot's limit, 20 (the same read every augment gets).
ctl command 'data merge block 515 100 0 {Modules:[{item:"modularrouters:dropper_module",dir:"front",whitelist:0b,filter:[],Augments:[{item:"modularrouters:pickup_delay_augment",count:25}]}]}' >/dev/null
ctl wait 3
expect_info 515 100 0 "augments pickup_delay x20"
# The timing rig: the player is out of reach while both droppers throw one
# stone; walking in then collects the plain drop at once and the augmented one
# only once its delay is spent. The item's saved NBT is printed as the
# exact-value record (`Age` counts up while `PickupDelay` counts down, so their
# sum is the stamped delay): it is a note, not the assertion - the collection
# itself is what the augment changes, and a ctl round trip is slower than the
# 20-tick window a two-augment delay would give.
ctl tp 516.5 100 9.5 >/dev/null
ctl wait 6
ctl command "data merge block 515 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:1}]}" >/dev/null
ctl command "data merge block 516 100 0 {Items:[{Slot:0b,id:\"minecraft:stone\",count:1}]}" >/dev/null
ctl wait 40
ap1=$(ap_nbt 515) || true
ap2=$(ap_nbt 516) || true
ap_pd1=${ap1%% *}
ap_age1=${ap1##* }
ap_pd2=${ap2%% *}
ap_age2=${ap2##* }
echo "  AP 40 ticks on: augmented PickupDelay '$ap_pd1' + Age '$ap_age1'; plain PickupDelay '$ap_pd2', Age '$ap_age2'"
[ -n "$ap_pd2" ] || fail "AP the plain drop is not on the ground (PickupDelay '$ap_pd2')"
[ "$ap_pd2" = 0 ] \
    || fail "AP the plain drop carries a pickup delay of $ap_pd2: the differential has no augment in it"
# Walk the player in: ten ticks later the plain drop is collected and the
# augmented one is not; 220 ticks later it is.
ctl tp 516.0 100 -1.5 >/dev/null
ctl wait 10 >/dev/null
ap_left1=$(thrown 515 minecraft:stone)
ap_left2=$(thrown 516 minecraft:stone)
echo "  AP 10 ticks after the player stood in: augmented $ap_left1 left, plain $ap_left2 left"
if [ "$SELFTEST" = pickup_delay ]; then
    # Counterfactual: invert the delay assertion. On the real port the
    # augmented drop is still on the ground, so this variant must fail.
    [ "$ap_left1" = 0 ] \
        || fail "SELFTEST: the augmented drop was not collected in 10 ticks, so the delay check is alive (selftest: must fail)"
fi
[ "$ap_left2" = 0 ] \
    || fail "AP the plain drop was not collected in 10 ticks ($ap_left2 left): the pickup path is not alive"
[ "$ap_left1" -gt 0 ] \
    || fail "AP the augmented drop was collected in 10 ticks: its delay is not on it"
# One frame of the rig for the visual record, in this same leg.
ctl tp 516.5 100 3.5 >/dev/null
ctl look-at-block 516 100 -1 north >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/ap-pickup-delay.png" >/dev/null 2>&1; then
    echo "  AP screenshot: $SHOT_DIR/ap-pickup-delay.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
# Back beside the drop: the delay is spent by now, so the collection is the
# player's and the frame above must not have moved it out of reach.
ctl tp 516.0 100 -1.5 >/dev/null
ctl wait 220 >/dev/null
ap_left1_late=$(thrown 515 minecraft:stone)
echo "  AP after 220 more ticks: augmented $ap_left1_late left"
[ "$ap_left1_late" = 0 ] \
    || fail "AP the augmented drop is still on the ground after its delay: $ap_left1_late"
ctl command "execute in minecraft:the_end run tp @s 0.5 100 3.5" >/dev/null
ctl wait 40 >/dev/null

echo "== AQ: the Fast Pickup Augment - a delayed drop is taken at once =="
# `CompiledVacuumModule.handleItemMode` skips a candidate while
# `!fastPickup && item.hasPickUpDelay()`, and `FastPickupAugment.getMaxAugments`
# is one on the Vacuum Module and none elsewhere. Two identical vacuums eight
# blocks apart, each with a stone carrying a 200-tick pickup delay in its
# reach: the plain one collects nothing while the delay lasts, the augmented
# one takes it at the first operation - and the plain one takes its stone once
# the delay has run out, so the delay, not a broken vacuum, is the difference.
aq_rigs="525 533"
for x in $aq_rigs; do block_at "$x" 3 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 529.5 100 10.5 >/dev/null
ctl wait 10
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl wait 6
for x in $aq_rigs; do
    [ "$(state "$x" 99 3)" = "minecraft:stone" ] \
        || fail "the fast pickup rig at $x,100,3 has no floor: $(state "$x" 99 3)"
    [ "$(state "$x" 100 -3)" = "minecraft:air" ] \
        || fail "the drop block at $x,100,-3 is not air: $(state "$x" 100 -3)"
    [ "$(ground "$x" -3 minecraft:stone)" = 0 ] \
        || fail "the rig at $x,100,3 already has $(ground "$x" -3 minecraft:stone) stone on the ground"
done
for x in $aq_rigs; do
    say "modularrouters install $x 100 3 0 $VACUUM"
    expect_chat "Modular Router: $VACUUM in slot 0"
done
# A puller beside them: the augment is the Vacuum's alone, so it is refused here.
block_at 517 3 "$ROUTER[facing=north]"
ctl wait 4
say "modularrouters install 517 100 3 0 $PULLER"
expect_chat "Modular Router: $PULLER in slot 0"
ctl give "$FAST_PICKUP_AUGMENT" 1 >/dev/null \
    || fail "give $FAST_PICKUP_AUGMENT failed (is the augment in this package?)"
ctl wait 3
held=$(ctl inventory | jq -r --arg i "$FAST_PICKUP_AUGMENT" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$FAST_PICKUP_AUGMENT is not in the inventory after give ($held)"
unzip -p "$HMOD" data/modularrouters/tags/item/augments.json | grep -q "\"$FAST_PICKUP_AUGMENT\"" \
    || fail "the package's modularrouters:augments tag does not list $FAST_PICKUP_AUGMENT"
echo "  the fast pickup augment reads back from the inventory and the augments tag lists it"
ctl command "clear @s" >/dev/null
# The limit is the Vacuum's alone (1); every other module takes none.
say "modularrouters augment 517 100 3 0 add fast_pickup"
expect_chat "Modular Router: module 0 does not take a fast_pickup augment"
say "modularrouters augment 533 100 3 0 add fast_pickup"
expect_chat "Modular Router: installed modularrouters:fast_pickup_augment (1 in module 0"
expect_info 533 100 3 "augments fast_pickup"
say "modularrouters augment 533 100 3 0 add fast_pickup"
expect_chat "Modular Router: module 0 already holds 1 fast_pickup augment(s), its limit"
# A stone that still carries a pickup delay, in each vacuum's reach.
for x in $aq_rigs; do
    ctl command "execute in minecraft:the_end run summon minecraft:item $x.5 100.3 -2.5 {Item:{id:\"minecraft:stone\",count:1},PickupDelay:200s,Age:0s}" >/dev/null
done
ctl wait 40
aq_plain=$(count 525 100 3 minecraft:stone)
aq_fast=$(count 533 100 3 minecraft:stone)
aq_plain_left=$(ground 525 -3 minecraft:stone)
aq_fast_left=$(ground 533 -3 minecraft:stone)
echo "  AQ 40 ticks on: plain vacuum buffer $aq_plain ($aq_plain_left left), fast pickup vacuum buffer $aq_fast ($aq_fast_left left)"
if [ "$SELFTEST" = fast_pickup ]; then
    # Counterfactual: invert the at-once assertion. On the real port the
    # augmented vacuum took the delayed drop, so this variant must fail.
    [ "$aq_fast" = 0 ] \
        || fail "SELFTEST: the augmented vacuum took the delayed drop at once, so the fast pickup check is alive (selftest: must fail)"
fi
[ "$aq_plain" = 0 ] \
    || fail "the plain vacuum collected $aq_plain delayed stone: the delay is not respected"
[ "$aq_plain_left" = 1 ] \
    || fail "the plain vacuum's delayed stone left $aq_plain_left on the ground, not 1"
[ "$aq_fast" = 1 ] \
    || fail "the vacuum with a Fast Pickup Augment collected $aq_fast of the delayed stone, not 1"
[ "$aq_fast_left" = 0 ] \
    || fail "the fast pickup vacuum left $aq_fast_left stone on the ground"
# One frame of the differential for the visual record, in this same leg: the
# plain vacuum's stone is still on the ground while the augmented one is in its
# buffer. The player stays well out of item-pickup reach, so the delay-expiry
# assertion below cannot be decided by the player instead of the vacuum.
ctl tp 529.5 100 -0.5 >/dev/null
ctl look-at-block 529 100 -2 north >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/aq-fast-pickup.png" >/dev/null 2>&1; then
    echo "  AQ screenshot: $SHOT_DIR/aq-fast-pickup.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
# The delay, not a broken vacuum, is what stopped the plain one: once it runs
# out the same vacuum takes the same stone.
ctl wait 220 >/dev/null
aq_plain_late=$(count 525 100 3 minecraft:stone)
echo "  AQ after the delay expired: plain vacuum buffer $aq_plain_late"
[ "$aq_plain_late" = 1 ] \
    || fail "the plain vacuum never took its stone after the pickup delay: $aq_plain_late"
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:item]" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AR: the XP Vacuum Augment - XP orbs become bottles =="
# `CompiledVacuumModule.handleXpMode`: with the augment the vacuum absorbs
# ExperienceOrbs instead of items. Each orb's value joins the module's saved XP
# buffer, and every whole 7 points (BOTTLE_O_ENCHANTING's xpRatio) become a
# Bottle o' Enchanting - a bottle only once the buffer is **over** 7, which is
# upstream's strict comparison. Two identical vacuums eight blocks apart, the
# second augmented: an 8-point orb is turned into one bottle there, while the
# plain vacuum's buffer stays empty and its orb stays in the world (the
# differential); a following 7-point orb proves the leftover point was kept.
# The player stands more than the orb-attraction radius (8) away.
ar_rigs="529 537"
for x in $ar_rigs; do block_at "$x" 3 "$ROUTER[facing=north]"; done
ctl wait 6
ctl tp 533.5 100 10.5 >/dev/null
ctl wait 10
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:experience_orb]" >/dev/null
ctl wait 6
for x in $ar_rigs; do
    [ "$(state "$x" 99 3)" = "minecraft:stone" ] \
        || fail "the xp vacuum rig at $x,100,3 has no floor: $(state "$x" 99 3)"
    [ "$(state "$x" 100 -3)" = "minecraft:air" ] \
        || fail "the orb spot at $x,100,-3 is not air: $(state "$x" 100 -3)"
    [ "$(orbs "$x" -3)" = 0 ] \
        || fail "the rig at $x,100,3 already has $(orbs "$x" -3) orb(s)"
done
for x in $ar_rigs; do
    say "modularrouters install $x 100 3 0 $VACUUM"
    expect_chat "Modular Router: $VACUUM in slot 0"
done
ctl give "$XP_VACUUM_AUGMENT" 1 >/dev/null \
    || fail "give $XP_VACUUM_AUGMENT failed (is the augment in this package?)"
ctl wait 3
held=$(ctl inventory | jq -r --arg i "$XP_VACUUM_AUGMENT" '.counts[$i] // 0')
[ "$held" -ge 1 ] || fail "$XP_VACUUM_AUGMENT is not in the inventory after give ($held)"
unzip -p "$HMOD" data/modularrouters/tags/item/augments.json | grep -q "\"$XP_VACUUM_AUGMENT\"" \
    || fail "the package's modularrouters:augments tag does not list $XP_VACUUM_AUGMENT"
echo "  the xp vacuum augment reads back from the inventory and the augments tag lists it"
ctl command "clear @s" >/dev/null
# The limit is the Vacuum's alone (1); every other module takes none.
say "modularrouters augment 517 100 3 0 add xp_vacuum"
expect_chat "Modular Router: module 0 does not take a xp_vacuum augment"
say "modularrouters augment 537 100 3 0 add xp_vacuum"
expect_chat "Modular Router: installed modularrouters:xp_vacuum_augment (1 in module 0"
expect_info 537 100 3 "augments xp_vacuum"
say "modularrouters augment 537 100 3 0 add xp_vacuum"
expect_chat "Modular Router: module 0 already holds 1 xp_vacuum augment(s), its limit"
# One 8-point orb beside each vacuum.
for x in $ar_rigs; do
    ctl command "execute in minecraft:the_end run summon minecraft:experience_orb $x.5 100.3 -2.5 {Value:8s}" >/dev/null
done
ctl wait 40
ar_aug=$(count 537 100 3 minecraft:experience_bottle)
ar_plain=$(count 529 100 3 minecraft:experience_bottle)
ar_aug_orbs=$(orbs 537 -3)
ar_plain_orbs=$(orbs 529 -3)
echo "  AR 40 ticks on: plain vacuum buffer $ar_plain ($ar_plain_orbs orb(s) left), xp vacuum buffer $ar_aug ($ar_aug_orbs left)"
if [ "$SELFTEST" = xp_vacuum ]; then
    # Counterfactual: invert the bottle assertion. On the real port the XP
    # vacuum turned the orb into a bottle, so this variant must fail.
    [ "$ar_aug" = 0 ] \
        || fail "SELFTEST: the XP vacuum turned the orb into a bottle, so the xp vacuum check is alive (selftest: must fail)"
fi
[ "$ar_plain" = 0 ] \
    || fail "the plain vacuum made $ar_plain bottle(s): an XP orb is not an item"
[ "$ar_plain_orbs" = 1 ] \
    || fail "the plain vacuum's orb left $ar_plain_orbs in the world, not 1"
[ "$ar_aug" = 1 ] \
    || fail "the XP vacuum made $ar_aug bottle(s), not 1"
[ "$ar_aug_orbs" = 0 ] \
    || fail "the XP vacuum left $ar_aug_orbs orb(s) in the world, not 0"
# The 8-point orb leaves one point in the saved XP buffer: a 7-point orb now
# makes a bottle at once (1 + 7 > 7). A lost remainder would leave the buffer
# at one bottle, because 7 alone is not over the ratio.
ctl command "execute in minecraft:the_end run summon minecraft:experience_orb 537.5 100.3 -2.5 {Value:7s}" >/dev/null
ctl wait 40
ar_aug_late=$(count 537 100 3 minecraft:experience_bottle)
echo "  AR after a 7-point orb: xp vacuum buffer $ar_aug_late"
[ "$ar_aug_late" = 2 ] \
    || fail "the buffered point was lost: the second orb left $ar_aug_late bottle(s) in all, not 2"
# One frame of the arena for the visual record, in this same leg.
ctl tp 533.5 100 -0.5 >/dev/null
ctl look-at-block 533 100 -2 north >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/ar-xp-vacuum.png" >/dev/null 2>&1; then
    echo "  AR screenshot: $SHOT_DIR/ar-xp-vacuum.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "execute in minecraft:the_end run kill @e[type=minecraft:experience_orb]" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AS: a broken router keeps its saved contents on its item =="
# The router's whole state - its modules, its upgrade slots, its redstone mode,
# its FE and fluid stores and its buffer - is one saved compound. The pin has no
# mod-block-entity copy in a loot table, so `Hooks::block_drops` writes that
# compound onto the dropped router item as vanilla `minecraft:block_entity_data`
# (the route ARCHITECTURE §3 records, proven by rftoolsutility), and placement
# loads it back into the new router; `on_block_placed_by` then clamps it to that
# router's capacity. Upstream's loot table copies the module/upgrade/redstone
# components instead and drops the buffer separately; this port carries the one
# compound the pin's placement applies, buffer included.
as_x=533
as_plain=536
for x in $as_x $as_plain; do block_at "$x" -6 "$ROUTER[facing=north]"; done
ctl wait 6
say "modularrouters install $as_x 100 -6 0 $PULLER"
say "modularrouters direction $as_x 100 -6 0 front"
say "modularrouters install $as_x 100 -6 1 $SENDER"
say "modularrouters direction $as_x 100 -6 1 back"
say "modularrouters upgrade $as_x 100 -6 add stack"
# The buffer item carries a component (a damaged sword), so the restore is
# proved to keep the stack's components and not only its id.
ctl command "data merge block $as_x 100 -6 {Items:[{Slot:0b,id:\"minecraft:diamond_sword\",count:1,components:{\"minecraft:damage\":100}}]}" >/dev/null
ctl wait 6
expect_info $as_x 100 -6 "2 of 9 module(s)"
expect_info $as_x 100 -6 "buffer minecraft:diamond_sword x1"
expect_info $as_x 100 -6 "0 speed / 1 stack upgrade(s) of 5"
expect_info $as_x 100 -6 "module 0 at $as_x,100,-6: $PULLER dir=front"
expect_info $as_x 100 -6 "module 1 at $as_x,100,-6: $SENDER dir=back"
as_before=$(ctl messages 16 | jq -r '.chat[]' | grep -F "Modular Router at $as_x,100,-6:" | head -1)
echo "  before the break: $as_before"

# Break it with a real tool in survival (creative breaks drop nothing), collect
# the one dropped router item, and place it again on the same floor.
ctl command "gamemode survival @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give minecraft:iron_pickaxe 1 >/dev/null
ctl wait 4
ctl tp "$as_x.5" 100 -3.5 >/dev/null
ctl select minecraft:iron_pickaxe >/dev/null || fail "no pickaxe in the hotbar"
ctl look-at-block "$as_x" 100 -6 >/dev/null 2>&1 || true
as_reply=$(ctl break "$as_x" 100 -6) || fail "cannot break the router: $as_reply"
echo "  broken router: $as_reply"
[ "$(state $as_x 100 -6)" = "minecraft:air" ] || fail "the broken router is still there: $(state $as_x 100 -6)"
ctl command "gamemode creative @s" >/dev/null
ctl wait 20 >/dev/null
ctl collect 8 >/dev/null || fail "cannot collect the dropped router"
as_held=$(ctl inventory | jq -r --arg i "$ROUTER" '.counts[$i] // 0')
echo "  collected router item(s): $as_held"
[ "$as_held" -ge 1 ] || fail "the router item did not reach the inventory ($as_held)"
ctl tp "$as_x.5" 100 -3.5 >/dev/null
ctl look-at-block "$as_x" 99 -6 up >/dev/null 2>&1 || true
ctl place "$as_x" 100 -6 --item "$ROUTER" >/dev/null || fail "placing the carried router failed"
ctl wait 6
[ "$(state $as_x 100 -6)" != "minecraft:air" ] || fail "the carried router was not placed"

say "modularrouters info $as_x 100 -6"
ctl wait 5
as_after=$(ctl messages 16 | jq -r '.chat[]' | grep -F "Modular Router at $as_x,100,-6:" | head -1)
echo "  after placing it again: $as_after"
if [ "$SELFTEST" = save_carry ]; then
    # Counterfactual: invert the restored-contents assertion. On the real port
    # the placed router read its two saved modules back, so this must fail.
    case "$as_after" in
        *"2 of 9 module(s)"*) fail "SELFTEST: the placed router kept its 2 module(s), so the save-carry check is alive (selftest: must fail)" ;;
    esac
fi
case "$as_after" in
    *"2 of 9 module(s)"*) ;;
    *) fail "the placed router did not read its 2 saved modules back: $as_after" ;;
esac
case "$as_after" in
    *"buffer minecraft:diamond_sword x1"*) ;;
    *) fail "the placed router's buffer is not the carried sword: $as_after" ;;
esac
case "$as_after" in
    *"0 speed / 1 stack upgrade(s) of 5"*) ;;
    *) fail "the placed router lost its stack upgrade: $as_after" ;;
esac
expect_info $as_x 100 -6 "module 0 at $as_x,100,-6: $PULLER dir=front"
expect_info $as_x 100 -6 "module 1 at $as_x,100,-6: $SENDER dir=back"
# The buffer's component travelled with it (a count-1 damaged sword would read
# the same id without its damage).
as_items=$(ctl command "execute in minecraft:the_end run data get block $as_x 100 -6 Items" | jq -r '.chat[0] // ""')
echo "  the restored buffer: $as_items"
case "$as_items" in
    *'"minecraft:damage"'*100*) ;;
    *) fail "the restored buffer lost its damage component: $as_items" ;;
esac
# The differential: an identical plain router beside it reads nothing.
expect_info $as_plain 100 -6 "0 of 9 module(s)"
expect_info $as_plain 100 -6 "buffer empty"
expect_info $as_plain 100 -6 "0 speed / 0 stack upgrade(s) of 5"
ctl command "clear @s" >/dev/null
# One frame of the restored router for the visual record, in this same leg.
ctl tp "$as_x.5" 100 -2.5 >/dev/null
ctl look-at-block "$as_x" 100 -6 north >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/as-save-carry.png" >/dev/null 2>&1; then
    echo "  AS screenshot: $SHOT_DIR/as-save-carry.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AT: the router's own redstone mode gates its whole operation =="
# `ModularRouterBlockEntity.executeModules` applies
# `redstoneBehaviour.shouldRun(powered, pulsed)` to the ROUTER's saved mode
# before any module runs - the router screen's redstone button - separate from
# a module's Redstone Augment: both pullers here have no augment at all. Two
# routers at z = 8, each with a puller in slot 0 pointing north at a chest of
# six stone and a redstone block south of it as the power:
#   530  router HIGH:   nothing unpowered, one item per operation powered
#   533  router ALWAYS: pulls in both states (the differential)
at_high=530
at_plain=533
at_z=8
at_seed() {
    ctl command "data merge block $1 100 $(( at_z - 1 )) {Items:[{Slot:0b,id:\"minecraft:stone\",count:6b}]}" >/dev/null
}
for x in $at_high $at_plain; do
    block_at "$x" "$at_z" "$ROUTER[facing=north]"
    block_at "$x" "$(( at_z - 1 ))" minecraft:chest
done
ctl wait 6
ctl command "execute in minecraft:the_end run tp @s 530.5 100 12.5" >/dev/null
ctl wait 4
for x in $at_high $at_plain; do
    say "modularrouters install $x 100 $at_z 0 $PULLER"
    expect_chat "Modular Router: $PULLER in slot 0"
    say "modularrouters direction $x 100 $at_z 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
# The router-level form of the command (no slot) sets the router's own mode and
# reads back on the summary line. The module form still needs its augment, so
# the same command with a slot is refused on these plain modules: the two
# forms coexist.
say "modularrouters redstone $at_high 100 $at_z high"
expect_chat "Modular Router: redstone mode high"
expect_info $at_high 100 $at_z "redstone=high"
expect_info $at_plain 100 $at_z "redstone=always"
say "modularrouters redstone $at_plain 100 $at_z 0 high"
expect_chat "Modular Router: module 0 has no redstone augment"
# Seed both source chests and drain the unpowered window: HIGH must not run,
# ALWAYS must (the differential).
at_seed $at_high
at_seed $at_plain
ctl wait 140 >/dev/null
at1_off=$(count $at_high 100 $at_z minecraft:stone)
at2_off=$(count $at_plain 100 $at_z minecraft:stone)
at1_src=$(count $at_high 100 $(( at_z - 1 )) minecraft:stone)
echo "  AT unpowered: high $at1_off (source $at1_src), plain $at2_off"
# Power both and re-seed the ALWAYS rig's source for its second window.
block_at $at_high "$(( at_z + 1 ))" minecraft:redstone_block
block_at $at_plain "$(( at_z + 1 ))" minecraft:redstone_block
at_seed $at_plain
# Every change of the HIGH router's buffer is exactly one item: one operation
# of a one-item puller, never a burst.
sample_steps $at_high $at_z minecraft:stone 1 16
[ "$STEPS" -ge 3 ] \
    || fail "AT the HIGH router ran $STEPS sampled operation(s) while powered, expected at least 3"
ctl wait 140 >/dev/null
at1_on=$(count $at_high 100 $at_z minecraft:stone)
at2_on=$(count $at_plain 100 $at_z minecraft:stone)
echo "  AT powered: high $at1_on, plain $at2_on"
if [ "$SELFTEST" = router_redstone ]; then
    [ "$at1_on" = 0 ] \
        || fail "SELFTEST: the HIGH router pulled $at1_on item(s) while powered, so the router-redstone check is alive (selftest: must fail)"
fi
[ "$at1_off" = 0 ] || fail "AT the HIGH router pulled '$at1_off' unpowered, expected nothing"
[ "$at1_src" = 6 ] || fail "AT the HIGH source held $at1_src stone after the unpowered window, expected 6"
[ "$at2_off" -ge 1 ] || fail "AT the ALWAYS router pulled '$at2_off' unpowered, expected the differential pull"
[ "$at1_on" -ge 3 ] || fail "AT the HIGH router pulled $at1_on powered, expected at least 3"
[ "$at2_on" -gt "$at2_off" ] || fail "AT the ALWAYS router pulled $at2_on powered, expected more than $at2_off"
# One frame of the rig for the visual record, in this same leg.
ctl tp "$at_high.5" 100 10.5 >/dev/null
ctl look-at-block $at_high 100 $at_z south >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/at-router-redstone.png" >/dev/null 2>&1; then
    echo "  AT screenshot: $SHOT_DIR/at-router-redstone.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AU: the router's FE buffer honours its redstone mode =="
# `RouterEnergyBuffer.receiveEnergy`/`extractEnergy` return 0 unless
# `getRedstoneBehaviour().shouldRun(getRedstonePower() > 0, false)` - the
# capability handler is outside the operation tick, so a HIGH router refuses
# both transfer directions while no signal reaches it, whatever its tick does.
# Two pairs at z = 12 (receiver) / 13 (an Energy Output sender facing north at
# it), each router with one Energy Upgrade:
#   505  receiver HIGH:   keeps 0 FE unpowered, takes the 6000 once powered
#   508  receiver ALWAYS: takes the 6000 at once (the differential)
au_high=505
au_plain=508
au_z=12
au_seed() {
    ctl command "data merge block $1 100 $(( au_z + 1 )) {energy:6000}" >/dev/null
}
for x in $au_high $au_plain; do
    block_at "$x" "$au_z" "$ROUTER[facing=north]"
    block_at "$x" "$(( au_z + 1 ))" "$ROUTER[facing=north]"
done
ctl wait 6
ctl command "execute in minecraft:the_end run tp @s 505.5 100 16.5" >/dev/null
ctl wait 4
for x in $au_high $au_plain; do
    say "modularrouters upgrade $x 100 $au_z add energy"
    expect_chat "Modular Router: installed $ENERGY_UPGRADE (1 of 5 upgrade slots used)"
    say "modularrouters upgrade $x 100 $(( au_z + 1 )) add energy"
    expect_chat "Modular Router: installed $ENERGY_UPGRADE (1 of 5 upgrade slots used)"
    say "modularrouters install $x 100 $(( au_z + 1 )) 0 $ENERGY_OUTPUT"
    expect_chat "Modular Router: $ENERGY_OUTPUT in slot 0"
    say "modularrouters direction $x 100 $(( au_z + 1 )) 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
say "modularrouters redstone $au_high 100 $au_z high"
expect_chat "Modular Router: redstone mode high"
expect_info $au_high 100 $au_z "redstone=high"
expect_info $au_plain 100 $au_z "redstone=always"
# The unpowered window: HIGH must refuse the fill, ALWAYS must take it.
au_seed $au_high
au_seed $au_plain
ctl wait 160 >/dev/null
au1_off=$(energy_of $au_high $au_z)
au2_off=$(energy_of $au_plain $au_z)
au1_src=$(energy_of $au_high $(( au_z + 1 )))
au2_src=$(energy_of $au_plain $(( au_z + 1 )))
echo "  AU unpowered: high $au1_off (sender $au1_src), plain $au2_off (sender $au2_src)"
# Power the HIGH router: the same sender's 6000 must now go in.
block_at $au_high "$(( au_z - 1 ))" minecraft:redstone_block
ctl wait 160 >/dev/null
au1_on=$(energy_of $au_high $au_z)
au1_src_on=$(energy_of $au_high $(( au_z + 1 )))
echo "  AU powered: high $au1_on (sender $au1_src_on)"
if [ "$SELFTEST" = router_energy_redstone ]; then
    [ "$au1_on" = "0/50000" ] \
        || fail "SELFTEST: the powered HIGH router took $au1_on FE, so the router-energy-redstone check is alive (selftest: must fail)"
fi
[ "$au1_off" = "0/50000" ] || fail "AU the unpowered HIGH router holds $au1_off FE, expected none"
[ "$au1_src" = "6000/50000" ] || fail "AU the HIGH sender holds $au1_src FE with no signal, expected its 6000 kept"
[ "$au2_off" = "6000/50000" ] || fail "AU the ALWAYS router holds $au2_off FE, expected the differential 6000"
[ "$au2_src" = "0/50000" ] || fail "AU the ALWAYS sender holds $au2_src FE, expected it drained"
[ "$au1_on" = "6000/50000" ] || fail "AU the powered HIGH router holds $au1_on FE, expected the 6000"
[ "$au1_src_on" = "0/50000" ] || fail "AU the powered HIGH sender holds $au1_src_on FE, expected it drained"
# One frame of the rig for the visual record, in this same leg.
ctl tp 503.5 100 12.5 >/dev/null
ctl look-at-block $au_high 100 $au_z west >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/au-router-energy-redstone.png" >/dev/null 2>&1; then
    echo "  AU screenshot: $SHOT_DIR/au-router-energy-redstone.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AV: the Fluid Module in the world - a source into the tank, the tank back out =="
# `CompiledFluidModule.execute` with no fluid handler at the target falls back
# to the world: `tryPickupFluid` takes a source block into the tank a bucket at
# a time, `tryPourOutFluid` puts the tank's bucket back. The pin's
# `LevelRef::pickup_fluid`/`place_fluid` are those two bucket paths.
# Four rigs at z = 0, routers facing west over the block at x - 1, each cell
# walled in stone so the water cannot flow away from the assertion:
#   545  pickup: empty tank, water source at 544 -> 544 becomes air, tank 1000
#   548  the pickup differential: full tank, water source at 547 -> both unchanged
#   551  pour: seeded tank from_router, air at 550 -> 550 becomes water[level=0],
#        tank none 0/1000
#   554  the pour differential: empty tank from_router, air at 553 -> stays air
ctl command "execute in minecraft:the_end run tp @s 550.5 100 3.5" >/dev/null
avloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 544 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 553 99 0 | jq -r '.loaded // false')" = true ]; then
        avloaded=true
        break
    fi
done
[ "$avloaded" = true ] || fail "the fluid-world rigs' chunks never loaded in phase AV"
for x in 545 548 551 554; do block_at "$x" 0 "$ROUTER[facing=west]"; done
for x in 544 547 550 553; do
    block_at "$x" 1 minecraft:stone
    block_at "$x" -1 minecraft:stone
    block_at "$(( x - 1 ))" 0 minecraft:stone
    block_at "$x" 0 minecraft:air
done
ctl wait 6
for x in 545 548 551 554; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the fluid-world rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
for x in 545 548 551 554; do
    say "modularrouters install $x 100 0 0 $FLUID_MODULE"
    expect_chat "Modular Router: $FLUID_MODULE in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
done
for x in 551 554; do
    say "modularrouters fluid $x 100 0 0 from_router"
    expect_chat "Modular Router: slot 0 fluid from_router"
done
expect_info 545 100 0 "module 0 at 545,100,0: $FLUID_MODULE dir=front target=west fluid=to_router"
expect_info 551 100 0 "module 0 at 551,100,0: $FLUID_MODULE dir=front target=west fluid=from_router"
# The pickup differential's tank is full before the source exists; the pour
# rig's tank is seeded with the bucket it must place.
ctl command 'data merge block 548 100 0 {fluid:"minecraft:water",fluid_amount:1000}' >/dev/null
ctl command 'data merge block 551 100 0 {fluid:"minecraft:water",fluid_amount:1000}' >/dev/null
# The sources go in last: a setblock beside them can change a water block.
block_at 544 0 minecraft:water
block_at 547 0 minecraft:water
ctl wait 100 >/dev/null
av1_tank=$(fluid_of 545 0); av1_world=$(state 544 100 0)
av2_tank=$(fluid_of 548 0); av2_world=$(state 547 100 0)
av3_tank=$(fluid_of 551 0); av3_world=$(state 550 100 0)
av4_tank=$(fluid_of 554 0); av4_world=$(state 553 100 0)
echo "  AV: pickup tank $av1_tank / source $av1_world, full-tank differential $av2_tank / $av2_world, pour tank $av3_tank / target $av3_world, empty-tank differential $av4_tank / $av4_world"
if [ "$SELFTEST" = fluid_world ]; then
    [ "$av3_world" != "minecraft:water[level=0]" ] \
        || fail "SELFTEST: the seeded tank poured a water source, so the fluid-world check is alive (selftest: must fail)"
fi
[ "$av1_tank" = "minecraft:water 1000/1000" ] || fail "AV the pickup tank reads $av1_tank, not minecraft:water 1000/1000"
[ "$av1_world" = "minecraft:air" ] || fail "AV the picked source still reads $av1_world, not air"
[ "$av2_tank" = "minecraft:water 1000/1000" ] || fail "AV the full-tank differential moved its tank ($av2_tank)"
[ "$av2_world" = "minecraft:water[level=0]" ] || fail "AV the full-tank differential took its source ($av2_world)"
[ "$av3_tank" = "none 0/1000" ] || fail "AV the pour tank kept $av3_tank, not none 0/1000"
[ "$av3_world" = "minecraft:water[level=0]" ] || fail "AV the poured cell reads $av3_world, not minecraft:water[level=0]"
[ "$av4_tank" = "none 0/1000" ] || fail "AV the empty-tank differential's tank reads $av4_tank"
[ "$av4_world" = "minecraft:air" ] || fail "AV the empty-tank differential poured $av4_world"
# One frame of the rigs for the visual record, in this same leg: from the wall
# top the water in the enclosed pour cell is in view (from the floor the
# enclosure hides it).
ctl tp 550.5 101 1.5 >/dev/null
ctl look-at-block 550 100 0 up >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/av-fluid-world.png" >/dev/null 2>&1; then
    echo "  AV screenshot: $SHOT_DIR/av-fluid-world.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AW: the Fluid Module's settings - absolute regulation and the forced pour =="
# `CompiledFluidModule.FluidModuleSettings` carries `regulateAbsolute` (a
# Regulator Augment's amount is compared in mB instead of a percentage of the
# regulated handler's capacity) and `forceEmpty` (the world-pour target check
# is skipped). Regulation is measured on the handler the module acts on: the
# SOURCE for a pull (`checkFluidInTank(src)`), the DESTINATION for a push.
# A cauldron cannot show the absolute mode - it gives whole thirds, so its
# tank never holds the 1..3 mB band the mB boundary is about - so the
# regulation rigs pull from another router's own one-bucket tank.
# Seven rigs at z = 0, routers facing west over the block at x - 1:
#   565 src / 566: Regulator Augment amount 3, regulate_absolute ON, src 10 mB
#        -> 10 > 3 mB: source drained, tank 10
#   568 src / 569: the same 10 mB and amount, absolute OFF -> 10/1000 is 1 %
#        (<= 3): nothing moves (the mode differential)
#   571 src / 572: absolute ON, src 3 mB -> 3 <= 3: nothing moves (the stop)
#   574 src / 575: absolute OFF, src 100 mB -> 10 % > 3: drained (relative pulls)
#   577 cell / 578: from_router, tank 1000, cell short_grass, force_empty ON
#        -> the grass becomes a water source, tank empty
#   580 cell / 581: the same with no flag -> grass and tank kept (the differential)
#   583 cell / 584: force_empty ON at stone -> nothing placed and NOTHING LOST
#        (upstream's tryPourOutFluid drains the tank anyway: a fixed defect)
# Every cell is walled in stone so placed water cannot wash a neighbour's rig.
ctl command "execute in minecraft:the_end run tp @s 590.5 100 3.5" >/dev/null
awloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 561 99 0 | jq -r '.loaded // false')" = true ] \
        && [ "$(ctl block 600 99 0 | jq -r '.loaded // false')" = true ]; then
        awloaded=true
        break
    fi
done
[ "$awloaded" = true ] || fail "the fluid-settings rigs' chunks never loaded in phase AW"
ctl command "execute in minecraft:the_end run fill 561 99 -20 600 99 16 minecraft:stone"
ctl command "execute in minecraft:the_end run fill 561 100 -20 600 108 16 minecraft:air"
ctl wait 6
for x in 566 569 572 575 578 581 584; do block_at "$x" 0 "$ROUTER[facing=west]"; done
for x in 565 568 571 574; do block_at "$x" 0 "$ROUTER[facing=east]"; done
for x in 577 580 583; do
    block_at "$(( x - 1 ))" 0 minecraft:stone
    block_at "$x" 1 minecraft:stone
    block_at "$x" -1 minecraft:stone
done
block_at 577 0 minecraft:short_grass
block_at 580 0 minecraft:short_grass
block_at 583 0 minecraft:stone
ctl wait 6
for x in 566 569 572 575 578 581 584; do
    [ "$(state "$x" 99 0)" = "minecraft:stone" ] \
        || fail "the fluid-settings rig at $x,100,0 has no floor: $(state "$x" 99 0)"
done
# The four regulation rigs: module, west aim, Regulator Augment, amount 3.
for x in 566 569 572 575; do
    say "modularrouters install $x 100 0 0 $FLUID_MODULE"
    expect_chat "Modular Router: $FLUID_MODULE in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
    say "modularrouters augment $x 100 0 0 add regulator"
    expect_chat "installed modularrouters:regulator_augment"
    say "modularrouters regulate $x 100 0 0 3"
    expect_chat "module 0 leaves 3 item(s) in the source"
done
for x in 566 572; do
    say "modularrouters fluid $x 100 0 0 regulate_absolute on"
    expect_chat "Modular Router: slot 0 fluid regulate_absolute on"
done
expect_info 566 100 0 "fluid=to_router regulate_absolute=true"
expect_info 566 100 0 "regulate=3 augments regulator"
expect_info 569 100 0 "fluid=to_router"
# The three pour rigs: module, west aim, from_router; two forced.
for x in 578 581 584; do
    say "modularrouters install $x 100 0 0 $FLUID_MODULE"
    expect_chat "Modular Router: $FLUID_MODULE in slot 0"
    say "modularrouters direction $x 100 0 0 front"
    expect_chat "Modular Router: slot 0 points front"
    say "modularrouters fluid $x 100 0 0 from_router"
    expect_chat "Modular Router: slot 0 fluid from_router"
done
# The mB/% toggle is the regulator field's neighbour: refused without the augment.
say "modularrouters fluid 578 100 0 0 regulate_absolute on"
expect_chat "Modular Router: module 0 has no regulator augment"
for x in 578 584; do
    say "modularrouters fluid $x 100 0 0 force_empty on"
    expect_chat "Modular Router: slot 0 fluid force_empty on"
done
expect_info 578 100 0 "fluid=from_router force_empty=true"
expect_info 581 100 0 "fluid=from_router"
# Seed the tanks after the rigs are built (a setblock beside them can reset one).
for pair in "565 10" "568 10" "571 3" "574 100" "578 1000" "581 1000" "584 1000"; do
    set -- $pair
    ctl command "data merge block $1 100 0 {fluid:\"minecraft:water\",fluid_amount:$2}" >/dev/null
done
ctl wait 100 >/dev/null
aw1_src=$(fluid_of 565 0); aw1_tank=$(fluid_of 566 0)
aw2_src=$(fluid_of 568 0); aw2_tank=$(fluid_of 569 0)
aw3_src=$(fluid_of 571 0); aw3_tank=$(fluid_of 572 0)
aw4_src=$(fluid_of 574 0); aw4_tank=$(fluid_of 575 0)
aw5_tank=$(fluid_of 578 0); aw5_world=$(state 577 100 0)
aw6_tank=$(fluid_of 581 0); aw6_world=$(state 580 100 0)
aw7_tank=$(fluid_of 584 0); aw7_world=$(state 583 100 0)
echo "  AW: absolute 10 -> source $aw1_src tank $aw1_tank, relative 10 -> source $aw2_src tank $aw2_tank, absolute 3 -> source $aw3_src tank $aw3_tank, relative 100 -> source $aw4_src tank $aw4_tank, forced pour $aw5_tank / $aw5_world, plain pour $aw6_tank / $aw6_world, forced at stone $aw7_tank / $aw7_world"
if [ "$SELFTEST" = fluid_settings ]; then
    [ "$aw1_src" != "none 0/1000" ] \
        || fail "SELFTEST: the absolute regulator emptied its source, so the fluid-settings check is alive (selftest: must fail)"
fi
[ "$aw1_src" = "none 0/1000" ] || fail "AW the absolute regulator left $aw1_src in its source, not none 0/1000"
[ "$aw1_tank" = "minecraft:water 10/1000" ] || fail "AW the absolute regulator's tank reads $aw1_tank, not minecraft:water 10/1000"
[ "$aw2_src" = "minecraft:water 10/1000" ] || fail "AW the relative regulator drained its source ($aw2_src): 10/1000 is 1 %, at or below 3"
[ "$aw2_tank" = "none 0/1000" ] || fail "AW the relative regulator's tank moved ($aw2_tank)"
[ "$aw3_src" = "minecraft:water 3/1000" ] || fail "AW the absolute regulator moved its source at exactly the amount ($aw3_src)"
[ "$aw3_tank" = "none 0/1000" ] || fail "AW the absolute regulator's tank moved at exactly 3 ($aw3_tank)"
[ "$aw4_src" = "none 0/1000" ] || fail "AW the relative regulator left $aw4_src in its source, not none 0/1000 (100/1000 is 10 %)"
[ "$aw4_tank" = "minecraft:water 100/1000" ] || fail "AW the relative regulator's tank reads $aw4_tank, not minecraft:water 100/1000"
[ "$aw5_tank" = "none 0/1000" ] || fail "AW the forced pour kept $aw5_tank, not none 0/1000"
[ "$aw5_world" = "minecraft:water[level=0]" ] || fail "AW the forced pour left $aw5_world, not a water source"
[ "$aw6_tank" = "minecraft:water 1000/1000" ] || fail "AW the plain pour drained its tank ($aw6_tank)"
[ "$aw6_world" = "minecraft:short_grass" ] || fail "AW the plain pour replaced its target ($aw6_world)"
[ "$aw7_tank" = "minecraft:water 1000/1000" ] || fail "AW the forced pour at stone lost its fluid ($aw7_tank)"
[ "$aw7_world" = "minecraft:stone" ] || fail "AW the forced pour at stone changed it ($aw7_world)"
ctl tp 577.5 101 1.5 >/dev/null
ctl look-at-block 577 100 0 up >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/aw-fluid-settings.png" >/dev/null 2>&1; then
    echo "  AW screenshot: $SHOT_DIR/aw-fluid-settings.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== AX: a sender's scan passes through non-solid blocks =="
# `CompiledSenderModule1.isPassable` is `!blockHasSolidSide(...) ||
# !state.isSolidRender(...)`: the scan stops only at a block that is a solid
# opaque cube, so glass, water and a torch are stepped past (before 0.2.44 this
# port stopped at every non-air block).
# Four rigs at z = 0, routers facing north, a puller `front` from a seeded source
# chest and a sender `back` whose scan runs south over z = 1 (the barrier) to the
# target chest at z = 2:
#   602 glass  -> the target receives stone (the pass)
#   608 stone  -> the target stays empty (the differential: a wall stops it)
#   614 torch  -> the target receives stone (not a glass special case)
#   620 water  -> the target receives stone (walled so the source cannot flow)
ctl command "execute in minecraft:the_end run tp @s 630.5 100 3.5" >/dev/null
axloaded=false
for _ in $(seq 1 120); do
    ctl wait 5
    if [ "$(ctl block 640 99 0 | jq -r '.loaded // false')" = true ]; then
        axloaded=true
        break
    fi
done
[ "$axloaded" = true ] || fail "the sender-through rigs' chunks never loaded in phase AX"
ctl command "execute in minecraft:the_end run forceload add 601 -26 640 16" >/dev/null
ctl command "execute in minecraft:the_end run fill 601 99 -20 640 99 16 minecraft:stone"
ctl command "execute in minecraft:the_end run fill 601 100 -20 640 108 16 minecraft:air"
ctl wait 6
for x in 602 608 614 620; do
    block_at "$x" 0 "$ROUTER[facing=north]"
    block_at "$x" -1 minecraft:chest
    block_at "$x" 2 minecraft:chest
done
block_at 602 1 minecraft:glass
block_at 608 1 minecraft:stone
block_at 614 1 minecraft:torch
# The water source is enclosed before it is placed: walls east and west, the
# router north, the chest south and the stone floor below - it cannot flow.
block_at 619 1 minecraft:stone
block_at 621 1 minecraft:stone
block_at 620 1 'minecraft:water[level=0]'
ctl wait 6
for x in 602 608 614 620; do
    ctl container "$x" 100 -1 minecraft:stone 8 >/dev/null
done
ctl wait 4
for x in 602 608 614 620; do
    say "modularrouters install $x 100 0 0 $PULLER"
    say "modularrouters direction $x 100 0 0 front"
    say "modularrouters install $x 100 0 1 $SENDER"
    say "modularrouters direction $x 100 0 1 back"
done
ctl wait 3 >/dev/null
# Eight items at one per operation need eight 20-tick cycles; poll bounded.
for _ in $(seq 1 80); do
    [ "$(count 602 100 2 minecraft:stone)" = 8 ] \
        && [ "$(count 620 100 2 minecraft:stone)" = 8 ] && break
    ctl wait 10 >/dev/null
done
ax1_target=$(count 602 100 2 minecraft:stone)
ax2_target=$(count 608 100 2 minecraft:stone)
ax3_target=$(count 614 100 2 minecraft:stone)
ax4_target=$(count 620 100 2 minecraft:stone)
ax1_source=$(count 602 100 -1 minecraft:stone)
echo "  AX: through glass $ax1_target (source $ax1_source), behind stone $ax2_target, through torch $ax3_target, through water $ax4_target"
if [ "$SELFTEST" = sender_through ]; then
    [ "$ax1_target" -eq 0 ] \
        || fail "SELFTEST: the sender delivered $ax1_target item(s) through the glass, so the sender-through check is alive (selftest: must fail)"
fi
[ "$ax1_target" = 8 ] || fail "AX the sender did not deliver through glass ($ax1_target)"
[ "$ax1_source" = 0 ] || fail "AX the glass rig's source still holds $ax1_source"
[ "$ax2_target" = 0 ] || fail "AX the sender delivered through a stone block ($ax2_target)"
[ "$ax3_target" = 8 ] || fail "AX the sender did not deliver through a torch ($ax3_target)"
[ "$ax4_target" = 8 ] || fail "AX the sender did not deliver through water ($ax4_target)"
ctl tp 610.5 101 5.5 >/dev/null
ctl look-at-block 608 100 1 up >/dev/null 2>&1 || true
ctl wait 5 >/dev/null
if [ -n "${SHOT_DIR:-}" ] && mkdir -p "$SHOT_DIR" \
    && "$CTL" --socket "$SOCK" screenshot "$SHOT_DIR/ax-sender-through.png" >/dev/null 2>&1; then
    echo "  AX screenshot: $SHOT_DIR/ax-sender-through.png"
else
    echo "  note: no screenshot in this leg (SHOT_DIR unset or ctl screenshot unsupported); no visual claim" >&2
fi
ctl command "clear @s" >/dev/null
ctl tp 0.5 100 3.5 >/dev/null
ctl wait 4

echo "== I: one package — the .hmod carries the code and the content =="
python3 - "$HMOD" "$PORT/src/runtime.rs" <<'PY'
import hashlib
import sys
import zipfile

package, runtime = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(package) as archive:
    names = archive.namelist()
    assets = [n for n in names if n.startswith('assets/modularrouters/')]
    data = [n for n in names if n.startswith('data/modularrouters/')]
    for wanted in ('horizon-mod.toml', 'Cargo.toml', 'src/lib.rs', 'src/support.rs',
                   'src/runtime.rs', 'LICENSE', 'LICENSE-NOTICE.md', 'uses.json'):
        if wanted not in names:
            raise SystemExit(f'  FAIL: {package} does not carry {wanted}')
    if 'Cargo.lock' in names:
        raise SystemExit(f'  FAIL: {package} carries a Cargo.lock')
    for carried, kind in ((assets, 'assets'), (data, 'data')):
        if not carried:
            raise SystemExit(f'  FAIL: {package} carries no {kind}/modularrouters entries')
    packed = hashlib.sha256(archive.read('src/runtime.rs')).hexdigest()
    on_disk = hashlib.sha256(open(runtime, 'rb').read()).hexdigest()
    if packed != on_disk:
        raise SystemExit(f'  FAIL: packaged runtime.rs {packed} != {on_disk}')
    print(f'  {package}: {len(names)} entries (3 src, {len(assets)} assets, {len(data)} data),'
          f' no Cargo.lock, src/runtime.rs {packed[:12]} = the port\'s (byte-identical)')
    print(f'  one file installs the router, the modules and the code: assets/{len(assets)}'
          f' + data/{len(data)} + src/ 3')
PY

echo "== L: the Speed and Stack upgrades and the five upgrade slots =="
# L1: the jar's three upgrade items (the blank base and the two this build runs)
# are in this package, and the tag that names an upgrade to another mod lists the
# two it runs.
ctl command "gamemode creative @s" >/dev/null
for id in "$BLANK_UPGRADE" "$SPEED_UPGRADE" "$STACK_UPGRADE" "$ENERGY_UPGRADE" "$FLUID_UPGRADE"; do
    ctl command "clear @s" >/dev/null
    ctl give "$id" 1 >/dev/null || fail "give $id failed (is the upgrade in this package?)"
    ctl wait 3
    held=$(ctl inventory | jq -r --arg i "$id" '.counts[$i] // 0')
    [ "$held" -ge 1 ] || fail "$id is not in the inventory after give ($held)"
done
ctl command "clear @s" >/dev/null
echo "  blank, speed, stack, energy and fluid upgrade each read back from the inventory"
for id in "$SPEED_UPGRADE" "$STACK_UPGRADE" "$ENERGY_UPGRADE" "$FLUID_UPGRADE"; do
    unzip -p "$HMOD" data/modularrouters/tags/item/upgrades.json | grep -q "\"$id\"" \
        || fail "the package's modularrouters:upgrades tag does not list $id"
done
echo "  the package's modularrouters:upgrades tag lists the four upgrades it runs"

# L2: two identical routers — one takes the upgrades, the one at 10,100,0 is the
# differential that never does.
block_at 2 0 "$ROUTER[facing=north]"
block_at 2 -1 minecraft:chest
block_at 2 5 minecraft:chest
block_at 10 0 "$ROUTER[facing=north]"
block_at 10 -1 minecraft:chest
block_at 10 5 minecraft:chest
ctl wait 4
ctl container 2 100 -1 minecraft:stone 64 >/dev/null
ctl container 10 100 -1 minecraft:stone 64 >/dev/null
for x in 2 10; do
    say "modularrouters install $x 100 0 0 $PULLER"
    say "modularrouters direction $x 100 0 0 front"
    say "modularrouters install $x 100 0 1 $SENDER"
    say "modularrouters direction $x 100 0 1 back"
done
ctl wait 4
expect_info 2 100 0 "1 item(s) every 20 ticks"
expect_info 10 100 0 "1 item(s) every 20 ticks"
echo "  with no upgrade both routers move one item per operation"
sample_steps 2 5 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the router at 2,100,0 moved $STEPS operation(s) in 6 s with no upgrade"
sample_steps 10 5 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the differential router moved $STEPS operation(s) in 6 s"

# L3: a Stack upgrade in the hand, right-clicked onto the router: two items per
# operation, and the router beside it stays at one.
ctl command "clear @s" >/dev/null
ctl give "$STACK_UPGRADE" 1 >/dev/null || fail "give $STACK_UPGRADE failed"
ctl wait 4
ctl tp 2.5 100 2.5 >/dev/null
ctl select "$STACK_UPGRADE" >/dev/null || fail "no stack upgrade in the hotbar"
ctl look-at-block 2 100 0 south >/dev/null
interact_retry 2 100 0 south >/dev/null || fail "the right-click on the router failed"
ctl wait 4 >/dev/null
expect_info 2 100 0 "2 item(s) every 20 ticks"
expect_info 2 100 0 "0 speed / 1 stack upgrade(s) of 5"
expect_info 10 100 0 "1 item(s) every 20 ticks"
echo "  the stack-upgraded router moves two items per operation, the one beside it one"
sample_steps 2 5 minecraft:stone 2 12
[ "$STEPS" -ge 3 ] || fail "the stack-upgraded router moved $STEPS operation(s) in 6 s"
sample_steps 10 5 minecraft:stone 1 12
[ "$STEPS" -ge 3 ] || fail "the differential router moved $STEPS operation(s) in 6 s"

# L4: a Speed upgrade moves the interval 20 -> 18 ticks.
ctl command "clear @s" >/dev/null
ctl give "$SPEED_UPGRADE" 1 >/dev/null || fail "give $SPEED_UPGRADE failed"
ctl wait 4
ctl tp 2.5 100 2.5 >/dev/null
ctl select "$SPEED_UPGRADE" >/dev/null || fail "no speed upgrade in the hotbar"
ctl look-at-block 2 100 0 south >/dev/null
interact_retry 2 100 0 south >/dev/null || fail "the right-click on the router failed"
ctl wait 4 >/dev/null
expect_info 2 100 0 "2 item(s) every 18 ticks"
expect_info 2 100 0 "1 speed / 1 stack upgrade(s) of 5"

# L5: three more Speed upgrades land in the same slot (its limit is nine): four
# in all, so 12 ticks. A tick-exact window then separates it from the plain
# router: `wait 360` holds exactly 30 ticks of a 12-tick cycle and 18 of a
# 20-tick one, two items each against one. Both targets keep what they hold
# already (replacing a chest with a chest is refused at this pin), so the window
# counts the difference, and both sources are topped up first so the faster
# router cannot run dry inside it.
for _ in 1 2 3; do say "modularrouters upgrade 2 100 0 add speed"; done
ctl wait 4 >/dev/null
expect_info 2 100 0 "2 item(s) every 12 ticks"
expect_info 2 100 0 "4 speed / 1 stack upgrade(s) of 5"
ctl container 2 100 -1 minecraft:stone 64 >/dev/null
ctl container 10 100 -1 minecraft:stone 64 >/dev/null
expect_info 2 100 0 "module 1 at 2,100,0: $SENDER dir=back target=south"
before_fast=$(count 2 100 5 minecraft:stone)
before_slow=$(count 10 100 5 minecraft:stone)
echo "  L5 before: the fast target $before_fast ($(state 2 100 5)), the slow target $before_slow, sources $(count 2 100 -1 minecraft:stone)/$(count 10 100 -1 minecraft:stone)"
for _t in 1 2 3 4 5 6; do
    echo "  L5 poll $_t: fast $(state 2 100 5) $(ctl container 2 100 5 | jq -c '[.slots[]? | {i:.item,c:.count}]') src $(ctl container 2 100 -1 | jq -c '[.slots[]? | {i:.item,c:.count}]') buf $(ctl container 2 100 0 | jq -c '[.slots[]? | {i:.item,c:.count}]') | slow $(state 10 100 5) $(ctl container 10 100 5 | jq -c '[.slots[]? | {i:.item,c:.count}]')"
    ctl wait 60 >/dev/null
done
after_fast=$(count 2 100 5 minecraft:stone)
after_slow=$(count 10 100 5 minecraft:stone)
echo "  L5 after: the fast target $after_fast ($(state 2 100 5)), the slow target $after_slow ($(state 10 100 5)), sources $(count 2 100 -1 minecraft:stone)/$(count 10 100 -1 minecraft:stone)"
fast=$(( after_fast - before_fast ))
slow=$(( after_slow - before_slow ))
if [ "$fast" -lt 0 ]; then
    # A container read that timed out mid-window reads as zero (runs
    # 49774670865/49779878615 both read the fast target 53 -> 0 although the
    # poll of 49785014888 shows it growing every window); re-read once and use
    # the fresh numbers instead of a negative delivery.
    echo "  L5: a negative delivery is a bad read, re-reading the targets"
    ctl wait 20 >/dev/null
    after_fast=$(count 2 100 5 minecraft:stone)
    after_slow=$(count 10 100 5 minecraft:stone)
    fast=$(( after_fast - before_fast ))
    slow=$(( after_slow - before_slow ))
    echo "  L5 re-read: the fast target $after_fast, the slow target $after_slow, delivered $fast/$slow"
fi
echo "  360 ticks: the 12-tick router delivered $fast stone, the un-upgraded one $slow"
[ "$fast" -ge 50 ] || fail "the 12-tick router delivered $fast stone in 360 ticks, expected about 60"
[ "$slow" -ge 12 ] || fail "the un-upgraded router delivered $slow stone in 360 ticks, expected about 18"
[ "$slow" -le 30 ] || fail "the un-upgraded router delivered $slow stone in 360 ticks, expected about 18"
[ "$fast" -gt $(( slow * 2 )) ] || fail "the upgraded router delivered $fast against the plain one's $slow: not twice as much"

# L6: removal is the same rule backwards — one upgrade leaves the slot, the item
# is handed back to the player, and the readout follows.
ctl command "clear @s" >/dev/null
ctl wait 3
say "modularrouters upgrade 2 100 0 remove speed"
expect_chat "Modular Router: removed modularrouters:speed_upgrade"
expect_info 2 100 0 "3 speed / 1 stack upgrade(s) of 5"
expect_info 2 100 0 "2 item(s) every 14 ticks"
ctl wait 3
back=$(ctl inventory | jq -r --arg i "$SPEED_UPGRADE" '.counts[$i] // 0')
echo "  the removed speed upgrade came back to the inventory: $back"
[ "$back" -ge 1 ] || fail "the removed speed upgrade did not reach the inventory ($back)"
say "modularrouters upgrade 2 100 0 remove stack"
expect_chat "Modular Router: removed modularrouters:stack_upgrade"
expect_info 2 100 0 "3 speed / 0 stack upgrade(s) of 5"
expect_info 2 100 0 "1 item(s) every 14 ticks"
say "modularrouters upgrade 2 100 0 remove speed"
say "modularrouters upgrade 2 100 0 remove speed"
say "modularrouters upgrade 2 100 0 remove speed"
ctl wait 4
expect_info 2 100 0 "0 speed / 0 stack upgrade(s) of 5"
expect_info 2 100 0 "1 item(s) every 20 ticks"
say "modularrouters upgrade 2 100 0 remove speed"
expect_chat "Modular Router: no modularrouters:speed_upgrade installed"

# L7: the five slots and the per-slot limits: five slots of nine Speed upgrades
# is 45, which the 2-tick floor clamps, and a sixth upgrade has nowhere to go.
block_at 14 0 "$ROUTER[facing=north]"
ctl wait 4
ctl command 'data merge block 14 100 0 {Upgrades:[{item:"modularrouters:speed_upgrade",count:9},{item:"modularrouters:speed_upgrade",count:9},{item:"modularrouters:speed_upgrade",count:9},{item:"modularrouters:speed_upgrade",count:9},{item:"modularrouters:speed_upgrade",count:9}]}' >/dev/null
ctl wait 3
expect_info 14 100 0 "45 speed / 0 stack upgrade(s) of 5"
expect_info 14 100 0 "1 item(s) every 2 ticks"
say "modularrouters upgrade 14 100 0 add speed"
expect_chat "Modular Router: all 5 upgrade slots are full"
expect_info 14 100 0 "45 speed / 0 stack upgrade(s) of 5"

# L8: the tag names minecraft:gunpowder as an upgrade (the harness pack), and an
# upgrade whose behaviour this build does not ship is refused, not silently
# installed as a count it cannot run.
ctl command "clear @s" >/dev/null
ctl give minecraft:gunpowder 1 >/dev/null
ctl wait 4
ctl tp 14.5 100 2.5 >/dev/null
ctl select minecraft:gunpowder >/dev/null || fail "no gunpowder in the hotbar"
ctl look-at-block 14 100 0 south >/dev/null
interact_retry 14 100 0 south >/dev/null || fail "the right-click on the router failed"
ctl wait 4 >/dev/null
expect_chat "minecraft:gunpowder is an upgrade this build does not install"
expect_info 14 100 0 "45 speed / 0 stack upgrade(s) of 5"
ctl command "clear @s" >/dev/null

# L9: the upgrades live in the block entity's saved compound: a relaunch keeps
# them and the router keeps running at the shorter interval.
say "modularrouters upgrade 2 100 0 add stack"
say "modularrouters upgrade 2 100 0 add speed"
ctl wait 4
save_and_quit
launch
expect_info 2 100 0 "1 speed / 1 stack upgrade(s) of 5"
expect_info 2 100 0 "2 item(s) every 18 ticks"
ctl container 2 100 -1 minecraft:stone 64 >/dev/null
ctl wait 4
sample_steps 2 5 minecraft:stone 2 12
[ "$STEPS" -ge 3 ] || fail "the upgraded router stopped moving two items after a relaunch"

echo "== J1: the forty-seven carried recipes craft in a real crafting table =="
# A carried recipe whose ingredient is in the 1.21.1 object form
# (`{"item": "..."}`) is rejected by the 26.3 parser at load, so the recipe is
# dead data. The server names it once, at startup: print those lines as the
# explanation, then let the crafting table be the assertion (and check the log
# again afterwards, so a rejected recipe is a failure even if no craft below
# happens to cover it).
rejected=$(grep -a "recipes: invalid ingredient" "$HORIZON_HOME/logs/latest.log" || true)
if [ -n "$rejected" ]; then
    echo "  the server rejected these ingredients at load:" >&2
    echo "$rejected" | sed 's/^/  /' >&2
fi
block_at 22 -8 minecraft:crafting_table
ctl tp 21.5 100 -7.5 >/dev/null
ctl wait 4
ctl command "gamemode survival @s" >/dev/null
ctl wait 3
python3 "$PORT/tools/craft_check.py" "$SOCK" "$CTL" 22 100 -8 \
    || fail "the crafting-table recipe check failed"
ctl close >/dev/null 2>&1 || true
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl wait 3
[ -z "$rejected" ] || fail "the server rejected a carried recipe ingredient (see the lines above)"

echo "== J2: every carried item is give-able, and an unknown id is refused =="
for id in "$BLANK" "$PULLER" "$PULLER2" "$SENDER" "$SENDER2" "$VOID" "$DROPPER" "$VACUUM" "$FLINGER" "$PLACER" "$BREAKER" "$EXTRUDER1" "$EXTRUDER2" "$DETECTOR" "$DISTRIBUTOR" "$PLAYER" "$ENERGY_OUTPUT" "$ROUTER" "$FILTER_ROUND_ROBIN_AUGMENT" "$REDSTONE_AUGMENT" "$MIMIC_AUGMENT" "$PICKUP_DELAY_AUGMENT" "$FAST_PICKUP_AUGMENT" "$XP_VACUUM_AUGMENT" "$REGEX_FILTER" "$MOD_FILTER" "$BULK_FILTER" "$TAG_FILTER" "$INSPECTION_FILTER"; do
    ctl command "clear @s" >/dev/null
    ctl give "$id" 1 >/dev/null || fail "give $id failed"
    ctl wait 3
    held=$(ctl inventory | jq -r --arg i "$id" '.counts[$i] // 0')
    [ "$held" -ge 1 ] || fail "$id is not in the inventory after give ($held)"
done
echo "  blank module, both pullers, both senders, void, dropper, vacuum, flinger, placer, breaker, extruder Mk1, extruder Mk2, detector, distributor, player and energy output modules, the filter round robin, redstone, mimic, pickup delay and fast pickup augments, the regex, mod, bulk item, tag and inspection filters and the router each read back"
unknown=$(ctl command "give @s modularrouters:not_a_module 1" | jq -r '.chat[]?' | tr '\n' ' ')
echo "  give modularrouters:not_a_module: $unknown"
case "$unknown" in
    *"Unknown item"*) ;;
    *) fail "an unknown modularrouters item was accepted: $unknown" ;;
esac
ctl command "clear @s" >/dev/null

echo "== J3: the router's loot table drops it, with a vanilla block as the control =="
ctl command "gamemode survival @s" >/dev/null
ctl command "clear @s" >/dev/null
ctl give minecraft:iron_pickaxe 1 >/dev/null
ctl wait 4
ctl select minecraft:iron_pickaxe >/dev/null || fail "no pickaxe in the hotbar"
block_at 22 -10 "$ROUTER[facing=north]"
block_at 24 -10 minecraft:crafting_table
# The vanilla block first: a break that reports no drop at all would make the
# router's assertion meaningless, so the harness proves itself on a block whose
# loot table ships with the game.
ctl tp 24.5 100 -8.5 >/dev/null
ctl wait 5
ctl look-at-block 24 100 -10 >/dev/null 2>&1 || true
reply=$(ctl break 24 100 -10) || fail "cannot break the crafting table: $reply"
echo "  vanilla crafting table: $reply"
got=$(jq -r '.drops["minecraft:crafting_table"] // 0' <<<"$reply")
[ "$got" -ge 1 ] || fail "the vanilla control block dropped $got of itself: $reply"
ctl tp 22.5 100 -8.5 >/dev/null
ctl wait 4
ctl look-at-block 22 100 -10 >/dev/null 2>&1 || true
reply=$(ctl break 22 100 -10) || fail "cannot break the router: $reply"
echo "  router: $reply"
got=$(jq -r --arg d "$ROUTER" '.drops[$d] // 0' <<<"$reply")
[ "$got" -ge 1 ] || fail "the router dropped $got of itself: $reply"
[ "$(state 22 100 -10)" = "minecraft:air" ] || fail "the broken router is still there: $(state 22 100 -10)"
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null

echo "== J4: every carried recipe and loot table is in the 26.3 dialect =="
python3 "$PORT/tools/data_shape.py" "$HMOD" \
    || fail "a carried recipe or loot table is in the 1.21.1 dialect (see the lines above)"

echo "== K: a module id this port does not implement is carried, not destroyed =="
# The harness pack put minecraft:stick in modularrouters:modules: a module id
# this port implements nothing for. modularrouters:blank_module and dirt are not
# in the tag (the jar's tag lists only real modules), so they stay refused.
block_at 4 4 "$ROUTER[facing=north]"
ctl wait 4
ctl command "gamemode creative @s" >/dev/null
ctl command "clear @s" >/dev/null

say "modularrouters install 4 100 4 0 minecraft:dirt"
expect_chat "Unknown module 'minecraft:dirt'"
expect_info 4 100 4 "0 of 9 module(s)"
say "modularrouters install 4 100 4 0 modularrouters:blank_module"
expect_chat "Unknown module 'modularrouters:blank_module'"
expect_info 4 100 4 "0 of 9 module(s)"

say "modularrouters install 4 100 4 0 minecraft:stick"
expect_chat "Modular Router: minecraft:stick in slot 0"
expect_info 4 100 4 "module 0 at 4,100,4: minecraft:stick"
expect_info 4 100 4 "1 of 9 module(s)"
say "modularrouters direction 4 100 4 0 left"
expect_chat "Modular Router: slot 0 points left"
expect_info 4 100 4 "module 0 at 4,100,4: minecraft:stick dir=left"
say "modularrouters remove 4 100 4 0"
expect_chat "Modular Router: removed minecraft:stick"
expect_info 4 100 4 "0 of 9 module(s)"

# The right-click path: the same foreign item, held in the hand.
ctl give minecraft:stick 1 >/dev/null
ctl wait 4
ctl tp 4.5 100 6.5 >/dev/null
ctl select minecraft:stick >/dev/null || fail "no stick in the hotbar"
ctl look-at-block 4 100 4 south >/dev/null
interact_retry 4 100 4 south >/dev/null || fail "the right-click on the router failed"
ctl wait 4 >/dev/null
expect_info 4 100 4 "module 0 at 4,100,4: minecraft:stick"

# Save and relaunch: the module is in the block entity's saved compound.
save_and_quit
launch
expect_info 4 100 4 "module 0 at 4,100,4: minecraft:stick"
expect_info 4 100 4 "1 of 9 module(s)"
say "modularrouters remove 4 100 4 0"
expect_chat "Modular Router: removed minecraft:stick"
expect_info 4 100 4 "0 of 9 module(s)"

# A foreign id written straight into the block entity's list: the read/rewrite
# an install performs must keep it (0.2.2 dropped it on the read, and the next
# install erased it from the save).
block_at 8 4 "$ROUTER[facing=north]"
ctl wait 4
ctl command 'data merge block 8 100 4 {Modules:[{item:"example:foreign_module",dir:"front",whitelist:0b,filter:[]}]}' >/dev/null
ctl wait 3
expect_info 8 100 4 "module 0 at 8,100,4: example:foreign_module dir=front"
say "modularrouters install 8 100 4 1 $PULLER"
expect_chat "Modular Router: $PULLER in slot 1"
expect_info 8 100 4 "module 0 at 8,100,4: example:foreign_module"
expect_info 8 100 4 "2 of 9 module(s)"
say "modularrouters remove 8 100 4 0"
expect_chat "Modular Router: removed example:foreign_module"
expect_info 8 100 4 "1 of 9 module(s)"

echo "PASS: a router with a Puller Mk1 and a Sender Mk1 moved 6 stone from one chest to another exactly one item per 20-tick operation with active=true, a placed router faced its placer, a right-click installed a module, the modules survived a relaunch, and a puller with no sender / a filter that refuses / a wall in the way moved nothing; a Stack upgrade installed by right-click doubled the items per operation to exactly two against an un-upgraded router beside it, a Speed upgrade moved the interval 20 -> 18 -> 12 ticks and the 12-tick router delivered about twice the plain one in a 360-tick window, removing an upgrade handed it back and returned the interval, five full slots clamped to the 2-tick floor and refused a sixth, an upgrade the tag names but this build does not run was refused, and the upgrades survived a relaunch; the nine module recipes, the two Puller Mk2 and two Sender Mk2 recipes, the three upgrade recipes and the seven augment recipes craft their declared id and count in a real table with the grid emptied (or the recipe's vanilla bucket remainder left) and the distinctive ingredient consumed, wrong-ingredient controls craft nothing, all twenty-three item ids read back from the inventory, an unknown id is refused, the router's loot table drops it, one .hmod carries the code and the content, and a module id this port does not implement (minecraft:stick, registered by the harness pack, and example:foreign_module written into the block entity) installs by command and by right-click, reads back by /modularrouters info, keeps its direction, survives a save and relaunch and is removed, while dirt and the blank module are still refused; the Puller Mk2's target is selected by a sneak right-click with the module in hand (the chest does not open), the installed module names it in /modularrouters info, and it pulls exactly one item per operation from ten blocks away while an unselected Mk2, a target thirteen blocks out and a Mk1 at the same distance all leave the buffer empty, a direction it is given does not change the block it pulls from, and the target survives a relaunch; the Range Augments are *module* augments in four slots, one block of reach each: a Mk2 whose target is fourteen blocks out moves nothing at range=12 and exactly one item per operation once four Range Up augments (installed by sneak right-click) take it to 16, one Range Down augment on a twelve-block target stops the pull at range=11 and comes back to the inventory when removed, a Sender Mk1's twelve-block scan starts delivering at range=16 with eight Range Up augments, a Range augment is refused on a module that is not ranged, a saved slot of fifteen reads as twelve (range=24, the hard maximum) and a fifth slot is cut, and the augments survive a relaunch; the Stack Augment is the augment whose number overrides the router rather than adding to it: a Mk1 whose router holds one Stack Upgrade (2 item(s) per operation) and whose module holds two Stack Augments moves exactly four per operation, not eight, the identical module with no upgrade at all moves four as well while the plain Mk1 beside them moves one, six augments in one slot read items=64 and fill the one-slot buffer with a whole stack in one operation, a seventh is refused at the slot's limit, and the count survives a relaunch; the Regulator Augment makes a pull leave the module's saved amount in the source — a Mk1 pulling from twelve stone with the amount at 3 stops with nine in its buffer and three still in the chest, the identical rig with no augment empties the chest into its buffer, the amount is refused on a module without the augment, and a source of exactly three is never touched; the Void Module destroys the router's own buffer down to its saved amount — eight stone written into its buffer are gone, the same module with a Regulator Augment and an amount of 3 stops with three left, a Sender Mk1 with no target beside it keeps all eight (the differential), and a Void whose whitelist omits the item touches nothing, while its recipe crafts in a real table and leaves the lava bucket's bucket in the grid; the Sender Mk2 is a targeted ranged sender — eight stone in a router's buffer reach a chest ten blocks out that was selected with a sneak right-click (chest 8, buffer 0), an identical Mk2 with no target keeps all eight although a chest sits ten blocks along its facing, a target 25 blocks out moves nothing at range=24 and exactly one item per operation once one Range Up augment takes it to 25, and no line of sight is needed anywhere in it; and a Sender's Regulator Augment is its target's floor rather than its source's — a Mk1 sending into a chest of six with an amount of ten adds exactly four and stops (chest 10, buffer 4), the identical Mk1 with no augment empties all eight into it (14/0, the differential), a chest already holding the amount takes nothing (10/8, the boundary), a Sender Mk2 with the same amount and a selected chest does the same (10/4), and re-setting the amount answers that it is already set; and the Dropper Module throws the filtered buffer stack into the block in its direction with no velocity — eight stone written into a dropper's buffer are eight stone on the floor of the block north of it with the buffer empty, a Void Module beside it destroys its eight and puts none on the ground (the differential), a dropper whose whitelist names dirt throws nothing (8 still in the buffer, 0 on the ground), a dropper with a Regulator Augment at 3 keeps three and throws five, and its recipe crafts in a real table; and the Vacuum Module fills the router's buffer from the dropped items in a box six blocks in every direction around it — eight stone summoned at the edge of that reach are eight in the buffer with none left on the ground, the same rig with a whitelist naming dirt collects none of the eight, an identical vacuum one block past the reach collects none, a vacuum whose buffer already holds eight dirt collects none of the stone (the buffer's own item decides what it collects), a vacuum with a Regulator Augment at 3 stops at three and leaves five, and a vacuum whose buffer is already full takes nothing from the sixty-four stone in its reach (it resolves no dropped item at all), and its recipe crafts in a real table; and the Flinger Module is the Dropper Module with a velocity — eight stone in a flinger's buffer with dir=front on an east-facing router at speed 1 land as eight stone past the adjacent block with the buffer empty, the identical flinger at speed 0 leaves them in the adjacent block exactly as a dropper does (the speed), a dir=up flinger throws them above the router with none east (the base pitch of 90 degrees), a pitch 90 throw on a horizontal aim puts them straight up and back into the adjacent block, a yaw 60 throw lands them north of the row, a flinger whose whitelist names dirt throws nothing, and its recipe crafts in a real table; and the Placer Module puts one buffered item back into the world as a block in the block its direction names — eight stone in a placer's buffer with dir=front on a north-facing router become one stone block at 201,100,-1 at exactly one item per placement (seven left in the buffer, and the occupied block refuses every later operation), nothing is taken from a pre-filled destination (buffer 8), dir=none places nothing (buffer 8), a stick places nothing (no block form, buffer 8), a whitelist naming dirt places nothing (buffer 8), the Stack Augment is refused on the module itself and it still takes one per placement, a dir=up placer places above the router with none north, a Regulator Augment at 3 refuses a buffer of exactly three and places one of four, and its recipe crafts in a real table; and the Breaker Module breaks the block in its direction with its saved pickaxe and sends the passing drops into the buffer — iron on stone reads air and one cobblestone in the buffer, a dirt whitelist leaves the stone, glass breaks for no drops, a buffer already at the Regulator amount breaks nothing, MatchType BLOCK and ITEM reverse each other on the same stone, a stone-tier stick refuses diamond ore while iron takes one diamond, and dir=none breaks nothing; its recipe crafts in a real table; and the Extruder Module Mk1 is that pair joined into one redstone-driven arm — a powered router with one buffered stone puts a stone block into the air at 281,100,-1 and leaves its buffer empty, an unpowered rig and a dirt whitelist move nothing, a stone-tier stick refuses diamond ore at distance 1 while an iron pickaxe takes one diamond, dir=none moves nothing, and removing the signal withdraws the block to air with one cobblestone back in the buffer; its recipe crafts in a real table; and the Detector Module emits from the router block while its buffer passes its filter — a lamp on the output face of a north-facing router with eight stone buffered lights at the default strength, a wire pair beyond it reads exactly 15 then 14, a dirt whitelist and an empty buffer leave their lamps dark, and a strong 7 conducts through a stone block to read exactly 7 on the wire beyond it; its recipe crafts in a real table; and the Extruder Module Mk2 puts out camouflaged template frames from its ghost template instead of the buffer — a powered router with one stone in its template puts a template frame at 341,100,-1 camouflaged as stone (read back with /data get block) with its buffer empty, the chest behind the frame still holding eight and the template unchanged, a dirt template camouflages dirt, an unpowered rig and a dir=none rig put out nothing, a stick spacer steps over to a stone frame one further out, and removing the signal takes the frame back; its recipe crafts in a real table; and the Distributor Module splits a buffered stack over its selected list by its saved strategy — eight stone round robin over two sneak-selected chests land four and four with the buffer empty, the single-target Sender Mk2 beside it puts all eight in its own chest, nearest-first fills the near chest with all eight, a distributor with no target keeps its eight, and a pulling distributor round robins eight out of two sources into its buffer (four left in each); its shaped recipe crafts in a real table; and the Player Module moves items between the buffer and its saved owner's live inventory — eight stone in the owner's inventory pull into the buffer (buffer 8, inventory 0), a non-owner saved identity and a reversed module with an empty buffer move nothing; its shaped recipe crafts in a real table; and the Energy Output Module pushes a seeded router's FE into its neighbour at the Energy Upgrades' transfer rate (6000/100000 FE on the receiver and 0/100000 on the pusher after enough operations), while the identical rig with no module installed keeps its 6000 FE and its neighbour stays at 0; the energy output and energy upgrade recipes craft in a real table; and the Fluid Module Mk1 pulls a seeded neighbour cauldron's bucket of water into the router's tank (minecraft:water 1000/1000 read back by /modularrouters info) and pushes its seeded tank out into an empty cauldron (water_cauldron level 3), while the identical module-less rig keeps its seeded 500 mB and its cauldron stays full; the fluid module and fluid upgrade recipes craft in a real table, and the Energy Distributor splits a seeded router's 6000 FE over its two sneak-selected receivers (3000/150000 FE on each, 0/150000 on the sender and on an unselected in-range router) and pulls both selected sources dry into its buffer (12000/150000 FE), while a target-less distributor and a module-less rig beside them keep their seeded 6000 FE and their neighbours stay at 0; its recipe crafts in a real table; and the Fluid Module Mk2 moves its tank's seeded bucket into its one selected cauldron ten blocks away (water_cauldron[level=3], tank none 0/1000) while the unselected cauldron beside it stays empty, drains a second re-seeded bucket into that cauldron after its one target is replaced, fills its tank from two selected sources through two Mk2 modules, moves nothing at thirteen blocks until a Range Up augment, and moves nothing on an unselected-target or module-less rig; its two recipes craft in a real table; and the Activator Module uses its buffer stack as a fake player would — eight torches aimed at a stone two blocks out place one south wall torch and keep seven, a water source between the router and a log does not stop the axe from stripping it, eight snowballs thrown into the air empty the buffer one per operation, a stick buffer, a dirt whitelist, a module-less rig and a stone six blocks out all move nothing; its recipe crafts in a real table; and the Creative Module mints its filter's saved stacks into the router's own buffer round robin (the saved cursor alternates stone and dirt into a drained buffer, an empty filter mints nothing, a module-less rig mints nothing, and a seeded buffer stops at its stack limit), with the raw filter stack's count kept by the save and shown by /modularrouters info; and the Filter Round Robin Augment makes a module's filter match one entry at a time and advance to the next after each successful operation: a void module with the augment and a whitelist [stone, dirt] consumes exactly one of eight stone and then sticks at seven because the next entry refuses stone, the identical un-augmented void empties its eight, a one-entry filter has nothing to advance to and empties too, re-seeding dirt proves the saved cursor moved to dirt (one dirt consumed, then stuck at seven), one augment per module is the limit and a Creative Module refuses it, and its recipe crafts in a real table; and the smart filters are filter entries that are their own matcher: a void module whose filter holds a Regex Filter entry matching (stone|dirt) empties a buffer of eight dirt, the identical rig with a plain stone entry keeps all eight (the differential), a regex naming minecraft:dirt keeps them too (upstream matches only the path after the colon), a Mod Filter entry for minecraft empties eight stone while one for modularrouters keeps them, the saved entries read back from /modularrouters info, and both filter items are give-able; and the Redstone Augment is the augment that unlocks a module's saved redstone mode (RedstoneBehaviour.shouldRun): a puller with it in high mode pulls nothing while unpowered and drains its six-stone source once a redstone block is placed beside the router, the identical puller without the augment pulls in both states (the differential), low mode pulls unpowered and stops powered, never mode never pulls, pulse mode pulls exactly once per rising edge and nothing while the signal is held, the mode is refused on a module without the augment and the augment is limited to one per module, and its recipe crafts in a real table; and the Mimic Augment makes an Extruder Mk2's template frames answer as their camouflage - the frame saves Mimic:1b, a glowstone-camouflaged one lights its cell to 15 while a plain frame nineteen blocks away stays dark, and a diamond pickaxe takes the obsidian's 188 ticks on the mimicked frame against 10 on the plain one - limited to one on the Mk2 and refused on every other module, and its recipe crafts in a real table; and the Pickup Delay Augment is the Dropper's and the Flinger's alone (20 per slot): a dropper holding twenty of them throws a stack that still carries the full 200-tick pickup delay (its saved PickupDelay + Age is exactly 200, while the identical plain dropper beside it carries 0) and the player collects it only once that delay expires, the plain drop at once, and its recipe crafts in a real table; and the Fast Pickup Augment is the Vacuum Module's alone (one per slot): a stone that still carries its 200-tick pickup delay is skipped by a plain vacuum and taken at once by the identical vacuum with the augment, the plain one takes the same stone once the delay expires (the delay, not the vacuum, is the difference), and a named SELFTEST inverts the at-once assertion; and the XP Vacuum Augment is the Vacuum Module's alone (one per slot): an 8-point experience orb becomes one Bottle o' Enchanting in an augmented vacuum's buffer while the identical plain vacuum's buffer stays empty and its orb stays in the world (the differential), a following 7-point orb proves the leftover point was kept, and a named SELFTEST inverts the bottle assertion; and the Pushing Augment is the Extruder Mk1/Mk2's alone (64 per slot, refused on a Puller): two identical extruders place their block into the cell a summoned cow occupies, and the augmented one shoves its cow several blocks along the facing while the plain one (the base 0.55 push) keeps its cow within one block (the differential), and a named SELFTEST inverts the shove; and a broken, configured router keeps its two modules, its Stack Upgrade, its buffer stack with its damage component and its saved settings on the item it drops, and placing that item again restores them (the same module lines, upgrade count and buffer readout), while an identical plain router beside it reads empty, and a named SELFTEST inverts the restored readout; and the router's own redstone mode gates its whole operation: a router in high mode with a plain puller pulls nothing while no signal touches it and exactly one item per operation once a redstone block is placed beside it (every sampled buffer change is +1), while the identical router left in always pulls in both states, the module-level redstone command is still refused on a module without its augment, and a named SELFTEST inverts the powered pull; and the router's FE buffer honours its redstone mode: a HIGH router with an Energy Upgrade beside an Energy Output sender kept 0 FE with no signal beside it while its sender kept the seeded 6000, the identical ALWAYS router took the 6000 (the differential), the HIGH router took it too once powered, and a named SELFTEST inverts the powered take; and the Fluid Module in the world (no fluid handler at its target) takes a water source into its tank as a bucket (the source becomes air, tank minecraft:water 1000/1000) while an identical module whose tank is already full leaves the source and its tank alone (the differential), pours its seeded bucket back into an air cell (ctl block reads minecraft:water[level=0], tank none 0/1000) while the identical module with an empty tank leaves it air (the second differential), and a named SELFTEST inverts the poured block; and the Fluid Module's settings govern its regulation and its world pour: with a Regulator Augment at amount 3 the absolute mode drained a 10 mB source into the tank while the identical module in the default percentage mode left the same 10 mB (1 % is at or below 3, the differential), a source of exactly 3 mB was not touched (the inclusive stop), a 100 mB source (10 %) was drained in the percentage mode, a from_router module with force_empty poured its bucket into a short_grass cell that the flagless twin left alone (the differential), a forced pour at stone placed nothing and lost no fluid, and a named SELFTEST inverts the absolute pull, and a Sender's scan passes through blocks that are not solid-render: a chest behind glass, behind a torch and behind water each receive its stone while the identical sender behind a stone wall moves nothing (the differential), and a named SELFTEST inverts the delivery"
