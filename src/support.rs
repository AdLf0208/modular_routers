//! Game glue for Modular Routers' router: the block entity's Part, its saved
//! modules, upgrade slots and buffer, the module tick, the install and readout
//! paths and `/modularrouters`.
//!
//! Upstream a router is a block entity with nine module slots, five upgrade
//! slots and a one-slot buffer, ticked on the server and exposed to neighbours
//! as the block's item container. This slice keeps the installed modules in the
//! block entity's saved compound (their direction and filter), the upgrades in
//! its five slots and the buffer in its one item slot, and runs each module's
//! operation every `tickRate` ticks: a Puller Mk1 takes from the container beside
//! it into the buffer, a Sender Mk1 pushes from the buffer into the first
//! container along its facing.
//!
//! The rules — the tick rate, how many items, which face, what a filter accepts
//! — are [`crate::runtime`]'s; this file reads the world, calls those rules and
//! writes the result back.

use std::collections::{BTreeMap, HashMap};
use std::sync::{Mutex, OnceLock};

use mod_api::{
    ActionOutcome, BlockDropsEvent, BlockEntityPart, BlockEntityTickEvent, BlockEntityTicksEvent,
    BlockEntityUpdateTagEvent, BlockHit, BlockKey, BlockPart, BlockShapeKind, BlockSignalEvent,
    BlockState, BlockUpdateFlags, Capability, Command, CommandArgumentValue, Compound, Direction,
    ENERGY, EnergyHandler, EquipmentSlot, ExplosionResistanceEvent, FLUIDS, Flow, FluidResource,
    FluidStack, GameMode, Hand, Host, HostBlockStates, HostSide, HostTransaction, ITEM_ENERGY,
    ITEM_FLUIDS, ITEMS, Identifier, IsSignalSourceEvent, ItemKey, ItemPart, ItemResource,
    ItemStack, LevelHost, LevelRef, LightEmissionEvent, ModContainer, NeighbourUpdate,
    OnBlockPlacedByEvent, PlayerAction, PlayerActionSetup, PlayerBreakSpeedEvent, PlayerRef,
    Registrar, ResourceHandler, RightClickBlockEvent, RunModCommandEvent, ServerHost,
    StateForPlacementEvent, Tag, Text, Transaction,
};

use crate::runtime::{
    AUGMENT_SLOTS, Augment, AugmentKind, Augments, BUFFER_SLOTS, Break, DEFAULT_PICKAXE,
    DISTRIBUTOR_MAX_TARGETS, Detector, DistributionStrategy, Distributor, Dropped,
    EXTRUDER1_BASE_RANGE, EXTRUDER2_BASE_RANGE, EXTRUDER2_TEMPLATE_SLOTS, Emission, EnergyStore,
    FACE_COUNT, FACE_NAMES, Face, Facing, Filter, FilterEntry, Flinger, FluidSettings, FluidStore,
    InspectionValues, MAX_FILTER_ITEMS, MODULE_SLOTS, MatchType, Module, ModuleKind,
    PickupDelayRule, PlayerSection, PlayerSettings, Pos, RedstoneBehaviour, Relative, Slot,
    SmartFilter, Stack, Target, TemplateSlot, UPGRADE_SLOTS, Upgrade, UpgradeKind, Upgrades,
    VacuumOp, activator_accepts, activator_target, break_allowed, break_decision,
    buffer_after_pull, buffer_after_send, camouflage_state, detector_emissions, distributor_choice,
    drop_point, emission_signal, energy_capacity, extruder_break_offset, extruder_place_offset,
    extruder_should_extend, extruder2_template, face_of_normal, facing_for_placement,
    facing_of_state, fling_velocity, in_range, is_operation_tick, items_per_operation,
    mimicked_break_speed, mimicked_explosion_resistance, mimicked_light, opposite_face, parse_pos,
    phase_of, pick_creative, pick_drop, pick_place, pick_pull, pick_send, pick_void,
    plan_player_insert, push_velocity, regulated_measure, regulation_allows,
    router_energy_should_run, router_should_run, scan_passes, scan_positions, send_quota,
    side_towards, split_count, step, tick_rate, tool_tier, uuid_from_text, uuid_text, vacuum_box,
    vacuum_centre, world_pour_target,
};

/// The router block (and its item).
const ROUTER: &str = "modularrouters:modular_router";
/// The block state property upstream calls `Active` (true while a module works).
const ACTIVE: &str = "active";
/// The block state property holding the router's facing.
const FACING: &str = "facing";
/// The block state property upstream calls `CAN_EMIT` (`ModularRouterBlock.CAN_EMIT`):
/// true while a Detector Module is installed, which is also what
/// `isSignalSource` answers.
const CAN_EMIT: &str = "can_emit";
/// `ModularRouterBlockEntity.NBT_MODULES`.
const KEY_MODULES: &str = "Modules";
/// Upstream's own key for the five upgrade slots (`NBT_UPGRADES`): a list of
/// `{item, count}` slots, the port's shape for what Java stores as an item list.
const KEY_UPGRADES: &str = "Upgrades";
/// The router's FE buffer in its saved compound: upstream keeps it as the
/// `EnergyBuffer` compound's `Energy`/`Excess` ints (`RouterEnergyBuffer`); this
/// port keeps the two ints at the top level, beside `Modules`/`Upgrades`, so a
/// `/data merge block … {energy: …}` can seed a rig the way upstream's save does.
const KEY_ENERGY: &str = "energy";
const KEY_ENERGY_EXCESS: &str = "energy_excess";
/// The router's fluid tank in its saved compound, beside the FE store: the
/// fluid id and its millibuckets. Upstream the fluid lives in the buffer
/// container item and this port saves it instead (slice 24's gauge); the two
/// top-level fields keep it seedable by `/data merge block` the way the FE
/// store is.
const KEY_FLUID: &str = "fluid";
const KEY_FLUID_AMOUNT: &str = "fluid_amount";
/// `CompiledExtruderModule1.NBT_EXTRUDER_DIST`, held in the router's
/// `getExtensionData()`: how far the Mk1 arm is currently extended **per absolute
/// facing** (upstream's key is `"ExtruderDist" + facing`). A block entity's saved
/// data lives in its compound here, so the six arms travel with the router.
const KEY_EXTENSION: &str = "ExtruderDist";
const MODULE_ITEM: &str = "item";
const MODULE_DIR: &str = "dir";
const MODULE_WHITELIST: &str = "whitelist";
const MODULE_FILTER: &str = "filter";
/// The amount a Regulator Augment makes the module leave in the source
/// (`ModuleSettings.regulatorAmount`). Upstream keeps it in the item's settings
/// component; this port keeps the module's settings in the router's save, so it
/// rides beside them. Written only when it is not the default of zero.
const MODULE_REGULATE: &str = "Regulate";
/// A targeted module's selected block inside its `Modules` entry: upstream keeps
/// it on the module item (`ModDataComponents.MODULE_TARGET_LIST`); this port keeps
/// the module's settings in the router's save, so the target travels with them.
const MODULE_TARGET: &str = "Target";
/// A distributor's selected blocks inside its `Modules` entry: upstream keeps
/// the list on the module item (`MODULE_TARGET_LIST`, up to eight targets);
/// this port keeps a module's settings in the router's save, so the list rides
/// beside the single `Target` an Mk2 carries, in the same entry shape.
const MODULE_TARGETS: &str = "Targets";
/// A distributor's two settings inside its `Modules` entry: upstream keeps
/// them in the `DISTRIBUTOR_SETTINGS` component; this port keeps them beside
/// `dir` and `filter` as `{strategy, pulling}`.
const MODULE_DISTRIBUTOR: &str = "Distributor";
const DIST_STRATEGY: &str = "strategy";
const DIST_PULLING: &str = "pulling";
/// The round-robin cursor inside the module's entry
/// (`CompiledDistributorModule.nextTarget`): upstream holds it in the compiled
/// module, reset whenever the router recompiles; this port saves it, so the
/// scan resumes where the last operation left it.
const MODULE_DIST_NEXT: &str = "DistNext";
/// The Creative Module's round-robin cursor inside its entry
/// (`CompiledCreativeModule.pos`): upstream holds it in the compiled module;
/// this port saves it, so the walk over the saved filter stacks resumes where
/// the last operation left it.
const MODULE_CREATIVE_NEXT: &str = "CreativeNext";
/// The Filter Round Robin cursor inside the module's entry (`Filter.rrCounter`,
/// upstream's `RR_COUNTER` data component on the module stack): the filter entry
/// the next operation matches. Written only when it is not the default of zero.
const MODULE_RR_COUNTER: &str = "RrCounter";
/// The XP an XP Vacuum has taken but not yet turned into bottles inside the
/// module's entry (`CompiledVacuumModule.xpBuffered`): upstream holds it in the
/// compiled module and loses it on recompile; this port saves it, so the points
/// survive a reload. Written only when it is not zero.
const MODULE_XP_BUFFER: &str = "XpBuffer";
/// The module's saved redstone mode (`ModuleSettings.redstoneBehaviour`):
/// upstream keeps it in the module stack's common-settings component; this port
/// keeps the module's settings in the router's save, so it rides beside them.
/// Written only when it is not the default ALWAYS.
const MODULE_REDSTONE: &str = "Redstone";
/// The router's incoming signal at the previous operation (`lastPower` upstream,
/// a transient field there): what a rising edge is measured against, so a PULSE
/// module runs once per edge. This port's only state is the block entity's saved
/// compound, so it is saved here; upstream resets it on load.
const KEY_LAST_POWER: &str = "LastPower";
/// The router's own saved redstone mode (`ModularRouterBlockEntity.NBT_REDSTONE_MODE`,
/// a top-level key of its compound, written only when not ALWAYS upstream): the
/// router screen's redstone button, which gates the whole operation tick. The
/// lower-case serialized names are the ones a module's mode and the item's
/// `saved_redstone` component use; an absent or unknown name reads ALWAYS, as
/// `RedstoneBehaviour.forValue` does.
const KEY_REDSTONE_MODE: &str = "Redstone";
/// A player module's two settings and bound owner inside its `Modules`
/// entry: upstream keeps them in the module item's `PLAYER_SETTINGS` and
/// `OWNER` components; this port keeps them beside `dir` and `filter` as
/// `{owner, direction, section}`, the owner as its UUID text.
const MODULE_PLAYER: &str = "Player";
const PLAYER_OWNER: &str = "owner";
const PLAYER_DIRECTION: &str = "direction";
const PLAYER_SECTION: &str = "section";
/// A fluid module's settings inside its `Modules` entry: upstream keeps
/// `FluidModuleSettings` in the module item's `FLUID_SETTINGS` component;
/// this port keeps them beside `dir` and `filter` as `{direction, max}`.
const MODULE_FLUID: &str = "Fluid";
const FLUID_DIRECTION: &str = "direction";
const FLUID_MAX: &str = "max";
/// `FluidModuleSettings.force_empty`: the world pour skips its target check.
const FLUID_FORCE_EMPTY: &str = "force_empty";
/// `FluidModuleSettings.regulate_absolute`: the Regulator augment's amount is
/// mB, not a percentage.
const FLUID_REGULATE_ABSOLUTE: &str = "regulate_absolute";
/// The item tag upstream refuses to move into or out of a player inventory
/// (`CompiledPlayerModule.isItemBlacklisted`); the jar ships it empty.
const PLAYER_BLACKLIST_TAG: &str = "modularrouters:player_module_blacklist";
/// The item tag (`CompiledActivatorModule`'s `ACTIVATOR_BLACKLIST`) whose
/// items an Activator never uses; the jar ships one optional entry.
const ACTIVATOR_BLACKLIST_TAG: &str = "modularrouters:activator_blacklist";
/// The Activator's fake player: one fixed identity for the
/// `player_perform_action_scoped` actor (the pin's own machine actor is
/// found-or-created by UUID the same way), created for one operation and
/// removed again — upstream keeps one fake player per router instead.
const ACTIVATOR_UUID: u128 = 0x4d4f_4455_4c41_5252_4f55_5445_5231;
/// The fake player's name: at the pin `fake_player` refuses names outside
/// `valid_name` (1–16 printable chars, `lan/conn.rs`), so the actor stays
/// within the vanilla 16-char cap (run 49704029237 diagnosed `None` here
/// for the 24-char "ModularRoutersActivator").
const ACTIVATOR_ACTOR: &str = "ModularActivator";
const TARGET_X: &str = "x";
const TARGET_Y: &str = "y";
const TARGET_Z: &str = "z";
const TARGET_FACE: &str = "face";
const TARGET_DIMENSION: &str = "dim";
/// The item component a targeted module carries between the player's hand and an
/// install (`ModDataComponents.MODULE_TARGET_LIST`). It is declared in
/// `component_types`, because a patch naming a type the game does not know is not
/// a value the item can hold.
const TARGET_COMPONENT: &str = "modularrouters:target";
/// The item component a distributor carries its selected blocks in between
/// sneak-clicks and an install (`ModDataComponents.MODULE_TARGET_LIST`
/// upstream): a list of the same `{x, y, z, face, dim}` entries.
const TARGET_LIST_COMPONENT: &str = "modularrouters:targets";
/// A flinger's flight settings inside its `Modules` entry: upstream keeps
/// `FlingerSettings` in the module item's `FLINGER_SETTINGS` component; this port
/// keeps a module's settings in the router's save, so they ride beside `dir` and
/// `filter` as `{speed, pitch, yaw}` floats.
const MODULE_FLINGER: &str = "Flinger";
const FLINGER_SPEED: &str = "speed";
const FLINGER_PITCH: &str = "pitch";
const FLINGER_YAW: &str = "yaw";
/// A breaker's two settings inside its `Modules` entry: upstream keeps the
/// pickaxe in `PICKAXE` and the `MatchType` in `BREAKER_SETTINGS`; this port
/// keeps a module's settings in the router's save, so they ride beside `dir` and
/// `filter` as `{pickaxe, match}` strings.
const MODULE_BREAKER: &str = "Breaker";
const BREAKER_PICKAXE: &str = "pickaxe";
const BREAKER_MATCH: &str = "match";
/// A detector's two settings inside its `Modules` entry: upstream keeps the
/// pair in the module item's `DETECTOR_SETTINGS` component; this port keeps a
/// module's settings in the router's save, so they ride beside `dir` and
/// `filter` as `{level, strong}`.
const MODULE_DETECTOR: &str = "Detector";
const DETECTOR_LEVEL: &str = "level";
const DETECTOR_STRONG: &str = "strong";
/// An Extruder Mk2's ghost-template buffer inside its `Modules` entry:
/// upstream keeps it in the module item's `EXTRUDER2_TEMPLATE` component;
/// this port keeps it in the router's save, so the nine slots ride beside
/// `dir` and `filter` as a list of `{item, count}` ghosts.
const MODULE_TEMPLATE: &str = "Template";
const TEMPLATE_ITEM: &str = "item";
const TEMPLATE_COUNT: &str = "count";
/// The block an Extruder Mk2 puts out (`ModBlocks.TEMPLATE_FRAME`, no item):
/// a camouflageable frame whose block entity carries the template block's
/// state, exactly as upstream's `TemplateFrameBlockEntity` saves it.
const TEMPLATE_FRAME: &str = "modularrouters:template_frame";
/// `TemplateFrameBlockEntity.NBT_CAMO_NAME` / `NBT_MIMIC`: the camouflage
/// blockstate tag and the extended-mimic flag on a placed frame.
const FRAME_CAMOUFLAGE: &str = "CamouflageName";
const FRAME_MIMIC: &str = "Mimic";
const CAMO_NAME: &str = "Name";
const CAMO_PROPERTIES: &str = "Properties";

/// The save key a smart filter's entries ride under inside its filter entry:
/// the filter's own kind, so a save reads as the filter it is (`regex` for the
/// Regex Filter, `mods` for the Mod Filter).
fn smart_key(smart: &SmartFilter) -> &'static str {
    match smart {
        SmartFilter::Regex(_) => "regex",
        SmartFilter::Mod(_) => "mods",
        SmartFilter::Bulk(_) => "bulk",
        SmartFilter::Tag { .. } => "tags",
        SmartFilter::Inspection { .. } => "inspection",
    }
}

/// The component id a targeted module carries its selected block in, for
/// `Hooks::component_types` to register.
pub(crate) fn target_component() -> &'static str {
    TARGET_COMPONENT
}
/// The component id a distributor carries its target list in, for
/// `Hooks::component_types` to register (see [`TARGET_LIST_COMPONENT`]).
pub(crate) fn target_list_component() -> &'static str {
    TARGET_LIST_COMPONENT
}
/// One upgrade slot's fields inside `Upgrades`.
const UPGRADE_ITEM: &str = "item";
const UPGRADE_COUNT: &str = "count";
/// A module's four augment slots inside its `Modules` entry: upstream keeps them
/// on the module item (`ModDataComponents.AUGMENTS`, an `ItemContainerContents`);
/// this port keeps the module's settings in the router's save, so they travel with
/// them — the same list shape the upgrades use (`{item, count}`).
const MODULE_AUGMENTS: &str = "Augments";
const AUGMENT_ITEM: &str = "item";
const AUGMENT_COUNT: &str = "count";
/// The buffer slot in the block entity's item list.
const BUFFER_SLOT: usize = 0;
/// The item registry a module id is looked up in (`BuiltInRegistries.ITEM`).
const ITEM_REGISTRY: &str = "minecraft:item";
/// The item tag that declares a module: the jar ships it, and a mod's own module
/// item joins it with a data pack. It is the port's module registry.
const MODULE_TAG: &str = "modularrouters:modules";
/// The item tag that declares an upgrade, upstream's other registry tag. Only
/// Speed and Stack have a behaviour here; a tagged upgrade this build does not
/// run is refused rather than counted as one it can.
const UPGRADE_TAG: &str = "modularrouters:upgrades";
/// The item tag that declares a module augment. The four this build runs have a
/// behaviour here; a tagged augment it does not run is carried one per slot and
/// stays inert.
const AUGMENT_TAG: &str = "modularrouters:augments";
/// The three airs: the fallback passable set for a sender's scan on a host
/// with no resolved block-state tables. The scan itself passes through
/// anything that is not solid-render (`CompiledSenderModule1.isPassable`),
/// so this set only decides when `is_solid_render` cannot answer.
const AIRS: [&str; 3] = ["minecraft:air", "minecraft:cave_air", "minecraft:void_air"];

// ---------------------------------------------------------------------------
// The part
// ---------------------------------------------------------------------------

/// The router block's Part: what the game asks the *block* (the state a placement
/// chooses).
struct Router;

/// The router block entity's Part: each server tick. A distinct type because the engine
/// refuses the same Part attached to a block and to its block entity type ("attached …
/// twice"), which crashed the world at load in 0.2.0.
struct RouterEntity;

/// What every router's Detector Modules currently emit, by (dimension,
/// position) and absolute face. `block_signal` is asked from inside the
/// level's update and may not read the world ("answer from your own state"),
/// and a block entity's saved compound is not reachable through its
/// `LevelHost`, so the tick publishes each router's emission here — the cache
/// `morered`'s wires keep the same way — and the hook answers from it. An
/// absent entry is no emission, which is also the answer before a router's
/// first operation tick after a load.
/// One router's emission cache key and value (`detector_out` above).
type DetectorCache = HashMap<(String, [i32; 3]), [Option<Emission>; FACE_COUNT]>;

static DETECTOR_OUT: OnceLock<Mutex<DetectorCache>> = OnceLock::new();

fn detector_out() -> &'static Mutex<DetectorCache> {
    DETECTOR_OUT.get_or_init(|| Mutex::new(HashMap::new()))
}

#[mod_api::horizon_part]
impl BlockPart for Router {
    /// `BlockState.getSignal` / `getDirectSignal`: upstream's
    /// `ModularRouterBlock.getSignal` answers the block entity's per-face
    /// detector level (weak or strong, by the read), or vanilla's when no
    /// detector may emit. The level this port resolved on the operation tick
    /// lives in [`detector_out`]; a face no detector filled answers 0.
    fn block_signal(&self, level: &dyn LevelHost, event: &mut BlockSignalEvent) {
        if level.state_block(event.state) != Some(ROUTER) {
            return;
        }
        let Some(face) = Direction::ALL
            .iter()
            .position(|direction| *direction == event.face)
        else {
            return;
        };
        let key = (
            event.dimension.key().id().to_string(),
            [event.pos.x, event.pos.y, event.pos.z],
        );
        let out = detector_out()
            .lock()
            .expect("the detector emission cache is never held across a panic")
            .get(&key)
            .and_then(|faces| faces[face]);
        event.signal = emission_signal(out, event.direct);
    }

    /// `BlockState.isSignalSource`: upstream answers the `can_emit` state, so
    /// a router with a Detector Module installed is one even while it emits
    /// nothing (an empty or refused buffer), and redstone wire beside it
    /// connects. The state is the only thing this hook is told, so the answer
    /// is parsed from its text.
    fn is_signal_source(&self, level: &dyn LevelHost, event: &mut IsSignalSourceEvent) {
        if level.state_block(event.state) != Some(ROUTER) {
            return;
        }
        if let Some(text) = level.state_string(event.state)
            && text.contains("can_emit=true")
        {
            event.source = true;
        }
    }

    /// `getStateForPlacement`: a placed router faces the opposite of its placer,
    /// as upstream's `ctx.getHorizontalDirection().getOpposite()` does.
    fn state_for_placement(
        &self,
        level: &dyn LevelHost,
        event: &mut StateForPlacementEvent<'_>,
    ) -> Option<Option<BlockState>> {
        // `state_for_placement` is asked for every block placed, so answer only
        // for this one (`BlockState.getBlock()`).
        if level.state_block(event.state) != Some(ROUTER) {
            return None;
        }
        let facing = facing_for_placement(event.context.yaw);
        level
            .state_with_property(event.state, FACING, facing.name())
            .map(Some)
    }
}

#[mod_api::horizon_part]
impl BlockPart for RouterEntity {}

#[mod_api::horizon_part]
impl BlockEntityPart for RouterEntity {
    /// The router ticks on the server, as upstream's `EntityBlock.getTicker`. The
    /// Part is attached to this block only, so every block it is asked about is a
    /// router.
    fn block_entity_ticks(&self, _host: &dyn Host, event: &mut BlockEntityTicksEvent<'_>) {
        event.ticks = true;
    }

    /// One server tick of one router (`ModularRouterBlockEntity.serverTick`): on
    /// the router's own operation tick, run every installed module in slot order.
    fn block_entity_tick(&self, host: &mut dyn ServerHost, event: &mut BlockEntityTickEvent<'_>) {
        run_tick(host, event);
    }
}

// ---------------------------------------------------------------------------
// The template frame's mimicked properties
// ---------------------------------------------------------------------------

/// `TemplateFrameBlockEntity`'s saved camouflage as the frame answers it: the
/// `Mimic` flag and the camouflage state's own light, explosion resistance and
/// destroy time, measured from the game's state registry.
#[derive(Clone, Copy, PartialEq)]
struct MimicFacts {
    extended: bool,
    camouflage: Option<BlockState>,
    light: u8,
    resistance: f32,
    hardness: f32,
}

/// One frame's facts by (dimension, position). The block-property hooks that
/// only get a `LevelHost` cannot read the block entity, so `light_emission`
/// (which gets a `Host`, and is asked for every `dynamic_light` cell as its
/// chunk comes in and after every `check_light`) publishes them here - the
/// cache the Router's detector emission keeps the same way.
type FrameCache = HashMap<(String, Pos), MimicFacts>;

static FRAME_FACTS: OnceLock<Mutex<FrameCache>> = OnceLock::new();

fn frame_facts() -> &'static Mutex<FrameCache> {
    FRAME_FACTS.get_or_init(|| Mutex::new(HashMap::new()))
}

/// Record one frame's facts.
fn publish_frame(dimension: &str, pos: Pos, facts: MimicFacts) {
    frame_facts()
        .lock()
        .expect("the frame cache is never held across a panic")
        .insert((dimension.to_string(), pos), facts);
}

/// A frame's published facts.
fn frame_at(dimension: &str, pos: Pos) -> Option<MimicFacts> {
    frame_facts()
        .lock()
        .expect("the frame cache is never held across a panic")
        .get(&(dimension.to_string(), pos))
        .copied()
}

/// Whether `state` is the template frame block's: `state_block` is a
/// `LevelHost` read, so a hook that only gets a `Host` compares against the
/// block's default state (the frame declares one state).
fn is_template_frame(host: &dyn Host, state: BlockState) -> bool {
    host.block_key(TEMPLATE_FRAME)
        .and_then(|block| host.block_state_default(block))
        .is_some_and(|default| default == state)
}

/// The camouflage state a frame's saved data names: upstream writes
/// `CamouflageName` as `NbtUtils.writeBlockState`, a `Name` string plus a
/// `Properties` compound, and the game resolves the whole state string.
fn camouflage_of(host: &dyn Host, data: &Compound) -> Option<BlockState> {
    let Some(Tag::Compound(camo)) = data.get(&FRAME_CAMOUFLAGE.into()) else {
        return None;
    };
    let name = match camo.get(&CAMO_NAME.into()) {
        Some(Tag::String(name)) => name.to_string_lossy(),
        _ => return None,
    };
    let properties: Vec<(String, String)> = match camo.get(&CAMO_PROPERTIES.into()) {
        Some(Tag::Compound(saved)) => saved
            .iter()
            .filter_map(|(key, value)| match value {
                Tag::String(value) => Some((key.to_string_lossy(), value.to_string_lossy())),
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    };
    host.block_state_id(&camouflage_state(&name, &properties))
}

/// The facts a frame's saved compound stands for.
fn facts_of(host: &dyn Host, data: &Compound) -> MimicFacts {
    let extended = matches!(data.get(&FRAME_MIMIC.into()), Some(Tag::Byte(1)));
    let Some(camouflage) = camouflage_of(host, data) else {
        return MimicFacts {
            extended,
            camouflage: None,
            light: 0,
            resistance: 0.0,
            hardness: 0.0,
        };
    };
    let states = host.block_states();
    MimicFacts {
        extended,
        camouflage: Some(camouflage),
        light: states.light_emission(camouflage).unwrap_or(0),
        resistance: states.explosion_resistance(camouflage).unwrap_or(0.0),
        hardness: states.destroy_speed(camouflage).unwrap_or(0.0),
    }
}

/// The template frame block's Part: the properties upstream's
/// `CamouflageableBlock` overrides answer from the frame's saved camouflage.
struct Frame;

#[mod_api::horizon_part]
impl BlockPart for Frame {
    /// `CamouflageableBlock.getLightEmission`: the camouflage's own light while
    /// the frame is extended-mimicking (the frame's block row declares
    /// `dynamic_light`). Also the point that publishes the facts for the hooks
    /// that only get a `LevelHost`.
    fn light_emission(&self, host: &dyn Host, event: &mut LightEmissionEvent) -> Option<u8> {
        if !is_template_frame(host, event.state) {
            return None;
        }
        let dimension = event.dimension.key().id().to_string();
        let pos = [event.pos.x, event.pos.y, event.pos.z];
        let level = host.level(&dimension)?;
        let entity = host.block_entity(level, pos)?;
        let data = entity.data(host)?;
        let facts = facts_of(host, &data);
        publish_frame(&dimension, pos, facts);
        Some(mimicked_light(facts.extended, facts.light))
    }

    /// `CamouflageableBlock.getExplosionResistance`: the camouflage block's
    /// resistance while extended-mimicking.
    fn explosion_resistance(
        &self,
        level: &dyn LevelHost,
        event: &mut ExplosionResistanceEvent<'_>,
    ) -> Option<f32> {
        if level.state_block(event.state) != Some(TEMPLATE_FRAME) {
            return None;
        }
        let pos = [event.pos.x, event.pos.y, event.pos.z];
        let facts = frame_at(event.explosion.dimension, pos)?;
        mimicked_explosion_resistance(facts.extended, facts.resistance)
    }

    /// `CamouflageableBlock.isSignalSource` is true for a frame whatever it
    /// camouflages, so redstone wire beside it connects.
    fn is_signal_source(&self, level: &dyn LevelHost, event: &mut IsSignalSourceEvent) {
        if level.state_block(event.state) == Some(TEMPLATE_FRAME) {
            event.source = true;
        }
    }
}

/// The template frame block entity's Part: what a client's copy of the frame
/// needs. A mod block entity sends no update tag of its own, so without this the
/// client's copy has neither `Mimic` nor `CamouflageName` and its light engine
/// (and its break-speed prediction) answers as for a plain frame.
struct FrameEntity;

#[mod_api::horizon_part]
impl BlockPart for FrameEntity {}

#[mod_api::horizon_part]
impl BlockEntityPart for FrameEntity {
    /// `TemplateFrameBlockEntity.getUpdateTag`: the camouflage and the mimic
    /// flag, the two fields the client's light and break-speed answers read.
    fn block_entity_update_tag(
        &self,
        event: &mut BlockEntityUpdateTagEvent<'_>,
    ) -> Option<Compound> {
        let mut tag = Compound::new();
        for key in [FRAME_MIMIC, FRAME_CAMOUFLAGE] {
            if let Some(value) = event.entity.nbt.get(&key.into()) {
                tag.insert(key.into(), value.clone());
            }
        }
        Some(tag)
    }
}

/// `MiscEventHandler.onDigSpeedCheck`: a template frame whose camouflage is
/// set and extended-mimicking takes the player's dig speed for the camouflage,
/// so its destroy progress is the camouflage's. The speed is the frame's own
/// for the same tool, scaled by the two hardnesses: progress is
/// speed / hardness, and one tool mines both blocks at the same speed when it
/// can harvest them.
pub(crate) fn player_break_speed(host: HostSide<'_>, event: &mut PlayerBreakSpeedEvent) -> Flow {
    let host: &dyn Host = match host {
        HostSide::Server(host) => &*host,
        HostSide::Client(host) => &*host,
    };
    let Some(entity) = host.entity(event.player) else {
        return Flow::Continue;
    };
    let Some(level) = entity.level(host) else {
        return Flow::Continue;
    };
    // The event names the game's numeric state; the frame's own state is read
    // back as the vocabulary value and is the only one this hook answers.
    let Some(state) = level.block_state(host, event.pos) else {
        return Flow::Continue;
    };
    if !is_template_frame(host, state) {
        return Flow::Continue;
    }
    let Some(frame) = host.block_entity(level, event.pos) else {
        return Flow::Continue;
    };
    let Some(data) = frame.data(host) else {
        return Flow::Continue;
    };
    let facts = facts_of(host, &data);
    if !facts.extended {
        return Flow::Continue;
    }
    let Some(camouflage) = facts.camouflage else {
        return Flow::Continue;
    };
    let Some(frame_hardness) = host.block_states().destroy_speed(state) else {
        return Flow::Continue;
    };
    // Vanilla's harvest divisor: 30 for a block the tool can harvest, 100
    // for one it cannot (`hasCorrectToolForDrops`). The frame requires no
    // tool, so its own is 30; the camouflage's is the game's answer for the
    // held stack.
    let tool = host
        .living(entity)
        .and_then(|living| living.equipment(host, EquipmentSlot::MainHand));
    let requires = host
        .block_states()
        .requires_correct_tool(camouflage)
        .unwrap_or(false);
    let correct = tool
        .as_ref()
        .and_then(|tool| {
            host.block_states()
                .is_correct_tool_for_drops(camouflage, tool)
        })
        .unwrap_or(false);
    event.new_speed = mimicked_break_speed(
        event.original_speed,
        frame_hardness,
        facts.hardness,
        requires && !correct,
    );
    Flow::Continue
}

/// A router's FE buffer as an [`EnergyHandler`]: the router's own saved store,
/// sized by its installed Energy Upgrades (50,000 FE and 1,000 FE per router
/// tick each). Stateless apart from where the router stands: every call reads
/// the saved compound, so a fill from a neighbour and this router's own tick
/// read the same numbers, and a router out of the world for its own tick
/// answers nothing (its tick works from its checked view instead).
struct RouterEnergy {
    level: LevelRef,
    pos: Pos,
}

/// What one read of a router's save answers the FE handler: the store and
/// Energy Upgrade count, plus the two redstone inputs the buffer's transfer
/// gate reads (the router's own saved mode and the arm extension its power
/// walk skips).
struct RouterEnergyView {
    store: EnergyStore,
    upgrades: u32,
    mode: RedstoneBehaviour,
    extension: [i32; FACE_COUNT],
}

impl RouterEnergy {
    /// The router's store, upgrades and redstone inputs as its save stands, or
    /// `None` when no router stands here any more.
    fn view(&self, host: &dyn Host) -> Option<RouterEnergyView> {
        let entity = host.block_entity(self.level, self.pos)?;
        let data = entity.data(host)?;
        Some(RouterEnergyView {
            store: read_energy_store(&data),
            upgrades: read_upgrades(&data).energy(),
            mode: read_router_redstone(&data),
            extension: read_extension(&data),
        })
    }

    /// Write a store back through the block entity's transactional merge.
    fn write(&self, host: &mut dyn ServerHost, store: &EnergyStore) -> bool {
        let Some(entity) = host.block_entity(self.level, self.pos) else {
            return false;
        };
        let mut patch = Compound::new();
        write_energy_store(&mut patch, store);
        entity.merge_data(host, patch).unwrap_or(false)
    }

    /// `RouterEnergyBuffer.receiveEnergy`/`extractEnergy`:
    /// `getRedstoneBehaviour().shouldRun(getRedstonePower() > 0, false)`.
    /// The handler has no tick view, so the signal is the same six-face walk
    /// the operation tick reads ([`router_power`]) over the extension the save
    /// carries (upstream's `getExtensionData` is the same saved source).
    fn transfer_allowed(&self, host: &dyn Host, view: &RouterEnergyView) -> bool {
        let signal = router_power(host, self.level, self.pos, &view.extension);
        router_energy_should_run(view.mode, signal)
    }
}

impl EnergyHandler for RouterEnergy {
    /// The visible charge (`getEnergyStored`): excess above a shrunken
    /// capacity does not show.
    fn amount(&self, host: &mut dyn ServerHost) -> u32 {
        self.view(&*host)
            .map_or(0, |view| view.store.amount(view.upgrades))
    }

    /// 50,000 FE per Energy Upgrade installed.
    fn capacity(&self, host: &mut dyn ServerHost) -> u32 {
        self.view(&*host)
            .map_or(0, |view| energy_capacity(view.upgrades))
    }

    /// `receiveEnergy`: at most the room and 1,000 FE per Energy Upgrade, and
    /// nothing at all while the router's redstone mode is unsatisfied.
    fn insert(&self, host: &mut dyn ServerHost, _tx: &Transaction, amount: u32) -> u32 {
        let Some(view) = self.view(&*host) else {
            return 0;
        };
        if !self.transfer_allowed(&*host, &view) {
            return 0;
        }
        let mut store = view.store;
        let moved = store.insert(view.upgrades, amount);
        if moved == 0 || !self.write(host, &store) {
            return 0;
        }
        moved
    }

    /// `extractEnergy`: at most the visible charge and the transfer rate, and
    /// nothing at all while the router's redstone mode is unsatisfied.
    fn extract(&self, host: &mut dyn ServerHost, _tx: &Transaction, amount: u32) -> u32 {
        let Some(view) = self.view(&*host) else {
            return 0;
        };
        if !self.transfer_allowed(&*host, &view) {
            return 0;
        }
        let mut store = view.store;
        let moved = store.extract(view.upgrades, amount);
        if moved == 0 || !self.write(host, &store) {
            return 0;
        }
        moved
    }
}

/// The router's tank as the block's `FLUIDS` capability on every side
/// (upstream registers the buffer item's fluid handler the same way): the
/// saved tank, read and written through the block entity's transactional
/// merge, answering nothing while the router itself ticks (its tick works
/// from its checked view instead), as the energy handler does.
struct RouterFluids {
    level: LevelRef,
    pos: Pos,
}

impl RouterFluids {
    fn view(&self, host: &dyn Host) -> Option<FluidStore> {
        let entity = host.block_entity(self.level, self.pos)?;
        let data = entity.data(host)?;
        Some(read_fluid_store(&data))
    }

    fn write(&self, host: &mut dyn ServerHost, tank: &FluidStore) -> bool {
        let Some(entity) = host.block_entity(self.level, self.pos) else {
            return false;
        };
        let mut patch = Compound::new();
        write_fluid_store(&mut patch, tank);
        entity.merge_data(host, patch).unwrap_or(false)
    }
}

impl ResourceHandler<FluidResource> for RouterFluids {
    fn size(&self, host: &mut dyn ServerHost) -> usize {
        usize::from(self.view(&*host).is_some())
    }

    fn resource(&self, host: &mut dyn ServerHost, index: usize) -> Option<FluidResource> {
        if index != 0 {
            return None;
        }
        let tank = self.view(&*host)?;
        if tank.is_empty() {
            return None;
        }
        let key = host.fluid_key(tank.fluid())?;
        Some(FluidResource::of(&FluidStack::new(key, 1)))
    }

    fn amount(&self, host: &mut dyn ServerHost, index: usize) -> u32 {
        if index != 0 {
            return 0;
        }
        self.view(&*host).map_or(0, |tank| tank.amount())
    }

    fn capacity(&self, host: &mut dyn ServerHost, index: usize, resource: &FluidResource) -> u32 {
        if index != 0 {
            return 0;
        }
        let Some(tank) = self.view(&*host) else {
            return 0;
        };
        match fluid_id_of(&*host, resource) {
            Some(id) if tank.is_empty() || id == tank.fluid() => tank.capacity(),
            _ => 0,
        }
    }

    fn insert(
        &self,
        host: &mut dyn ServerHost,
        _tx: &Transaction,
        index: usize,
        resource: &FluidResource,
        amount: u32,
    ) -> u32 {
        if index != 0 {
            return 0;
        }
        let Some(id) = fluid_id_of(&*host, resource) else {
            return 0;
        };
        let Some(mut tank) = self.view(&*host) else {
            return 0;
        };
        let moved = tank.insert(&id, amount);
        if moved == 0 || !self.write(host, &tank) {
            return 0;
        }
        moved
    }

    fn extract(
        &self,
        host: &mut dyn ServerHost,
        _tx: &Transaction,
        index: usize,
        resource: &FluidResource,
        amount: u32,
    ) -> u32 {
        if index != 0 {
            return 0;
        }
        let Some(id) = fluid_id_of(&*host, resource) else {
            return 0;
        };
        let Some(mut tank) = self.view(&*host) else {
            return 0;
        };
        if tank.fluid() != id {
            return 0;
        }
        let moved = tank.extract(amount);
        if moved == 0 || !self.write(host, &tank) {
            return 0;
        }
        moved
    }
}

/// The id a fluid resource names, resolved or as saved.
fn fluid_id_of(host: &dyn Host, resource: &FluidResource) -> Option<String> {
    match resource.fluid() {
        mod_api::FluidIdentity::Resolved(key) => Some(key.id(host)),
        mod_api::FluidIdentity::Unresolved(fluid) => Some(fluid.id(host)),
        _ => None,
    }
}

/// Declare what the game answers for the router block: its block entity type,
/// the one-slot container every side reaches, and the Part that gives it a
/// facing, a tick and the per-tick module run.
pub(crate) fn declare(r: &mut dyn Registrar) {
    let router = r.block_key(ROUTER);
    let router_item = r.item_key(ROUTER);
    let _ = ROUTER_ITEM.set(router_item);
    r.item_part(router_item, RouterItemPart);
    let kind = r
        .block_entity_type("modular_router")
        .blocks(&["modular_router"])
        .build();
    r.block_part(router, Router);
    let attached = r.block_entity_part(&kind, RouterEntity);
    debug_assert!(
        attached.is_ok(),
        "the router part attaches once: {attached:?}"
    );
    r.block_container(&router, container());
    // The router's FE buffer as the block's energy capability on every side
    // (upstream registers `Capabilities.EnergyStorage.BLOCK` for the router's
    // storage): a neighbour cable or machine fills and drains the same saved
    // store the Energy Output Module pushes from. The capacity is not the
    // static `block_energy` declaration's — it is 50,000 FE per installed
    // Energy Upgrade — so the handler is this port's own, reading the router's
    // saved upgrades (the `powah` pattern for a per-block-entity handler).
    r.block_capability_before_game(&ENERGY, &router, |_host, at, _state, entity| {
        entity?;
        Some(Box::new(RouterEnergy {
            level: at.level,
            pos: at.pos,
        }) as Box<dyn EnergyHandler>)
    });
    // The router's tank as the block's fluid capability on every side, as
    // upstream registers the buffer item's fluid handler for the router
    // block: a neighbour pipe or module fills and drains the same saved
    // tank the Fluid Module pulls into.
    r.block_capability_before_game(&FLUIDS, &router, |_host, at, _state, entity| {
        entity?;
        Some(Box::new(RouterFluids {
            level: at.level,
            pos: at.pos,
        }) as Box<dyn ResourceHandler<FluidResource>>)
    });
    // The template frame an Extruder Mk2 puts out: its block entity holds the
    // camouflage state, and nothing ticks it (upstream's frame BE has no
    // ticker either — the router writes it when it places the frame).
    let frame = r.block_key(TEMPLATE_FRAME);
    r.block_part(frame, Frame);
    let frame_kind = r
        .block_entity_type("template_frame")
        .blocks(&["template_frame"])
        .build();
    let attached = r.block_entity_part(&frame_kind, FrameEntity);
    debug_assert!(
        attached.is_ok(),
        "the frame part attaches once: {attached:?}"
    );
}

/// The buffer is the block's item container on all six sides, as upstream
/// registers `Capabilities.ItemHandler.BLOCK` for every side. No menu: the
/// router screen is a gap, and the commands stand in for it.
fn container() -> ModContainer {
    ModContainer {
        slots: BUFFER_SLOTS,
        faces: std::array::from_fn(|_| vec![BUFFER_SLOT]),
        inputs: vec![BUFFER_SLOT],
        outputs: vec![BUFFER_SLOT],
        menu: None,
    }
}

// ---------------------------------------------------------------------------
// The saved compound
// ---------------------------------------------------------------------------

/// An `i32` field of the block entity's saved compound.
fn int(nbt: &Compound, name: &str) -> Option<i32> {
    match nbt.get(&name.into()) {
        Some(Tag::Int(value)) => Some(*value),
        _ => None,
    }
}

/// A `String` field of the block entity's saved compound.
fn string(nbt: &Compound, name: &str) -> Option<String> {
    match nbt.get(&name.into()) {
        Some(Tag::String(value)) => Some(value.to_string_lossy()),
        _ => None,
    }
}

/// A count that was saved as an int, never negative.
fn count(nbt: &Compound, name: &str) -> u32 {
    u32::try_from(int(nbt, name).unwrap_or(0).max(0)).unwrap_or(0)
}

/// An `f32` field of a saved compound: `Tag::Float` holds its IEEE bits.
fn float(nbt: &Compound, name: &str) -> Option<f32> {
    match nbt.get(&name.into()) {
        Some(Tag::Float(bits)) => Some(f32::from_bits(*bits)),
        _ => None,
    }
}

/// A flinger's settings (`FlingerSettings`), read through
/// [`Flinger::validated`] so a save outside the module's ranges behaves as the
/// item's component does when it is read: the default triple, not a partial one.
fn read_flinger(entry: &Compound) -> Flinger {
    let Some(Tag::Compound(settings)) = entry.get(&MODULE_FLINGER.into()) else {
        return Flinger::DEFAULT;
    };
    Flinger::new(
        float(settings, FLINGER_SPEED).unwrap_or(0.0),
        float(settings, FLINGER_PITCH).unwrap_or(0.0),
        float(settings, FLINGER_YAW).unwrap_or(0.0),
    )
    .validated()
}

/// Write a flinger's settings into the module's saved entry.
fn write_flinger(entry: &mut Compound, flinger: Flinger) {
    let mut settings = Compound::new();
    settings.insert(FLINGER_SPEED.into(), Tag::Float(flinger.speed.to_bits()));
    settings.insert(FLINGER_PITCH.into(), Tag::Float(flinger.pitch.to_bits()));
    settings.insert(FLINGER_YAW.into(), Tag::Float(flinger.yaw.to_bits()));
    entry.insert(MODULE_FLINGER.into(), Tag::Compound(settings));
}

/// A breaker's saved pickaxe and match type, defaulting exactly as
/// `IPickaxeUser.getPickaxe` and `BreakerSettings.DEFAULT` do when a save has
/// neither field.
fn read_breaker(entry: &Compound) -> Break {
    let Some(Tag::Compound(settings)) = entry.get(&MODULE_BREAKER.into()) else {
        return Break::default();
    };
    Break::new(
        string(settings, BREAKER_PICKAXE).unwrap_or_else(|| DEFAULT_PICKAXE.to_string()),
        string(settings, BREAKER_MATCH)
            .and_then(|name| MatchType::from_name(&name))
            .unwrap_or(MatchType::ByItem),
    )
}

/// A detector's settings (`DetectorSettings`), read through
/// [`Detector::validated`] so a saved level outside 0–15 behaves as the
/// item's component does when it is read: the default (15, weak).
fn read_detector(entry: &Compound) -> Detector {
    let Some(Tag::Compound(settings)) = entry.get(&MODULE_DETECTOR.into()) else {
        return Detector::DEFAULT;
    };
    Detector {
        level: int(settings, DETECTOR_LEVEL).unwrap_or(15),
        strong: matches!(settings.get(&DETECTOR_STRONG.into()), Some(Tag::Byte(1))),
    }
    .validated()
}

/// Write a detector's settings into the module's saved entry.
fn write_detector(entry: &mut Compound, detector: Detector) {
    let mut settings = Compound::new();
    settings.insert(DETECTOR_LEVEL.into(), Tag::Int(detector.level));
    settings.insert(DETECTOR_STRONG.into(), Tag::Byte(i8::from(detector.strong)));
    entry.insert(MODULE_DETECTOR.into(), Tag::Compound(settings));
}

/// An Extruder Mk2's nine ghost-template slots (`Template`), in slot order.
/// A slot with no entry, no item, or a non-compound entry is empty — and an
/// empty slot is load-bearing (expansion stops there), so the read keeps
/// holes instead of compacting the list. A slot naming an item but no count
/// holds one copy, as an augment slot does.
fn read_template(entry: &Compound) -> [Option<TemplateSlot>; EXTRUDER2_TEMPLATE_SLOTS] {
    let mut slots: [Option<TemplateSlot>; EXTRUDER2_TEMPLATE_SLOTS] = std::array::from_fn(|_| None);
    let Some(Tag::List(entries)) = entry.get(&MODULE_TEMPLATE.into()) else {
        return slots;
    };
    for (index, held) in slots.iter_mut().zip(entries.iter()) {
        let Tag::Compound(slot) = held else {
            continue;
        };
        let Some(item) = string(slot, TEMPLATE_ITEM) else {
            continue;
        };
        let count = if slot.contains_key(&TEMPLATE_COUNT.into()) {
            count(slot, TEMPLATE_COUNT)
        } else {
            1
        };
        *index = Some(TemplateSlot::new(item, count));
    }
    slots
}

/// Write an Extruder Mk2's template into the module's saved entry: one
/// `{item, count}` per slot up to the last filled one, an empty compound for
/// a hole expansion must stop at. An all-empty template writes no key.
fn write_template(
    entry: &mut Compound,
    template: &[Option<TemplateSlot>; EXTRUDER2_TEMPLATE_SLOTS],
) {
    let last = template.iter().rposition(Option::is_some);
    let Some(last) = last else {
        return;
    };
    let entries: Vec<Tag> = template[..=last]
        .iter()
        .map(|slot| match slot {
            Some(slot) => {
                let mut ghost = Compound::new();
                ghost.insert(TEMPLATE_ITEM.into(), Tag::String(slot.item.as_str().into()));
                ghost.insert(
                    TEMPLATE_COUNT.into(),
                    Tag::Int(i32::try_from(slot.count).unwrap_or(i32::MAX)),
                );
                Tag::Compound(ghost)
            }
            None => Tag::Compound(Compound::new()),
        })
        .collect();
    entry.insert(MODULE_TEMPLATE.into(), Tag::List(entries));
}

/// Write a breaker's settings into the module's saved entry.
fn write_breaker(entry: &mut Compound, breaker: &Break) {
    let mut settings = Compound::new();
    settings.insert(
        BREAKER_PICKAXE.into(),
        Tag::String(breaker.pickaxe.as_str().into()),
    );
    settings.insert(
        BREAKER_MATCH.into(),
        Tag::String(breaker.match_type.name().into()),
    );
    entry.insert(MODULE_BREAKER.into(), Tag::Compound(settings));
}

/// A target's fields, as both the module's save and the item's component spell them.
fn target_entry(target: &Target) -> Compound {
    let mut entry = Compound::new();
    entry.insert(TARGET_X.into(), Tag::Int(target.pos[0]));
    entry.insert(TARGET_Y.into(), Tag::Int(target.pos[1]));
    entry.insert(TARGET_Z.into(), Tag::Int(target.pos[2]));
    entry.insert(
        TARGET_FACE.into(),
        Tag::String(FACE_NAMES[target.face].into()),
    );
    entry.insert(
        TARGET_DIMENSION.into(),
        Tag::String(target.dimension.as_str().into()),
    );
    entry
}

/// The target `entry` holds, `None` when it lacks a position.
fn target_from(entry: &Compound) -> Option<Target> {
    let pos = [
        int(entry, TARGET_X)?,
        int(entry, TARGET_Y)?,
        int(entry, TARGET_Z)?,
    ];
    let face = string(entry, TARGET_FACE)
        .and_then(|name| FACE_NAMES.iter().position(|face| *face == name))
        .unwrap_or(0);
    let dimension = string(entry, TARGET_DIMENSION).unwrap_or_default();
    Some(Target::new(pos, face, &dimension))
}

/// A target as the module's save holds it (`Target`: `{x, y, z, face, dim}`).
fn read_target(entry: &Compound) -> Option<Target> {
    let Some(Tag::Compound(target)) = entry.get(&MODULE_TARGET.into()) else {
        return None;
    };
    target_from(target)
}

/// Write a target into the module's saved entry.
fn write_target(entry: &mut Compound, target: &Target) {
    entry.insert(MODULE_TARGET.into(), Tag::Compound(target_entry(target)));
}

/// A distributor's selected blocks as its save holds them (`Targets`): a list
/// of the single target's entry shape. Entries with no position are skipped;
/// the list is cut to the distributor's eight by [`Module::with_targets`].
fn read_targets(entry: &Compound) -> Vec<Target> {
    let Some(Tag::List(entries)) = entry.get(&MODULE_TARGETS.into()) else {
        return Vec::new();
    };
    entries
        .iter()
        .filter_map(|held| match held {
            Tag::Compound(target) => target_from(target),
            _ => None,
        })
        .collect()
}

/// A distributor's settings (`Distributor`), defaulting exactly as
/// `DistributorSettings.DEFAULT` does when a save has neither field: round
/// robin, pushing. An unknown strategy word reads as the default strategy.
fn read_distributor(entry: &Compound) -> Distributor {
    let Some(Tag::Compound(settings)) = entry.get(&MODULE_DISTRIBUTOR.into()) else {
        return Distributor::DEFAULT;
    };
    Distributor::new(
        string(settings, DIST_STRATEGY)
            .and_then(|name| DistributionStrategy::from_name(&name))
            .unwrap_or(DistributionStrategy::DEFAULT),
        matches!(settings.get(&DIST_PULLING.into()), Some(Tag::Byte(1))),
    )
}

/// Write a distributor's settings into the module's saved entry.
fn write_distributor(entry: &mut Compound, distributor: Distributor) {
    let mut settings = Compound::new();
    settings.insert(
        DIST_STRATEGY.into(),
        Tag::String(distributor.strategy.name().into()),
    );
    settings.insert(
        DIST_PULLING.into(),
        Tag::Byte(i8::from(distributor.pulling)),
    );
    entry.insert(MODULE_DISTRIBUTOR.into(), Tag::Compound(settings));
}

/// A player module's settings and bound owner (`Player`), defaulting exactly
/// as `PlayerSettings.DEFAULT` does (pull from the main inventory) with no
/// owner when a save has neither. An owner word that is not a UUID binds
/// nobody, so a corrupt save runs nowhere instead of at the wrong player.
fn read_player(entry: &Compound) -> (PlayerSettings, Option<u128>) {
    let Some(Tag::Compound(settings)) = entry.get(&MODULE_PLAYER.into()) else {
        return (PlayerSettings::DEFAULT, None);
    };
    let parsed = string(settings, PLAYER_DIRECTION)
        .zip(string(settings, PLAYER_SECTION))
        .and_then(|(direction, section)| PlayerSettings::from_names(&direction, &section));
    let owner = string(settings, PLAYER_OWNER).and_then(|text| uuid_from_text(&text));
    (parsed.unwrap_or_default(), owner)
}

/// Write a player module's settings and bound owner into its saved entry.
/// The owner is written only when one is bound.
fn write_player(entry: &mut Compound, settings: PlayerSettings, owner: Option<u128>) {
    let mut player = Compound::new();
    if let Some(owner) = owner {
        let text = uuid_text(owner);
        player.insert(PLAYER_OWNER.into(), Tag::String(text.as_str().into()));
    }
    player.insert(
        PLAYER_DIRECTION.into(),
        Tag::String(settings.direction_name().into()),
    );
    player.insert(
        PLAYER_SECTION.into(),
        Tag::String(settings.section.name().into()),
    );
    entry.insert(MODULE_PLAYER.into(), Tag::Compound(player));
}

/// A fluid module's saved settings (`FluidModuleSettings`): the direction,
/// cap and two screen flags inside its `Fluid` compound. Each field defaults
/// on its own, as upstream's record codec does; an entry with no compound
/// reads as the default (to_router, no cap, neither flag).
fn read_fluid_settings(entry: &Compound) -> FluidSettings {
    let Some(Tag::Compound(settings)) = entry.get(&MODULE_FLUID.into()) else {
        return FluidSettings::DEFAULT;
    };
    let to_router = match string(settings, FLUID_DIRECTION) {
        Some(direction) => match FluidSettings::from_name(&direction) {
            Some(parsed) => parsed.to_router,
            None => return FluidSettings::DEFAULT,
        },
        None => true,
    };
    FluidSettings::new(to_router, count(settings, FLUID_MAX)).with_flags(
        matches!(settings.get(&FLUID_FORCE_EMPTY.into()), Some(Tag::Byte(1))),
        matches!(
            settings.get(&FLUID_REGULATE_ABSOLUTE.into()),
            Some(Tag::Byte(1))
        ),
    )
}

/// Write a fluid module's settings into its saved entry.
fn write_fluid_settings(entry: &mut Compound, settings: FluidSettings) {
    let mut fluid = Compound::new();
    fluid.insert(
        FLUID_DIRECTION.into(),
        Tag::String(settings.direction_name().into()),
    );
    fluid.insert(
        FLUID_MAX.into(),
        Tag::Int(i32::try_from(settings.max_transfer_setting).unwrap_or(i32::MAX)),
    );
    let force_empty = if settings.force_empty { 1 } else { 0 };
    let regulate_absolute = if settings.regulate_absolute { 1 } else { 0 };
    fluid.insert(FLUID_FORCE_EMPTY.into(), Tag::Byte(force_empty));
    fluid.insert(FLUID_REGULATE_ABSOLUTE.into(), Tag::Byte(regulate_absolute));
    entry.insert(MODULE_FLUID.into(), Tag::Compound(fluid));
}

/// The target a module item carries between the player's hand and an install
/// (`ModDataComponents.MODULE_TARGET_LIST`), read from its component patch.
fn item_target(stack: &ItemStack) -> Option<Target> {
    let patch = stack.components()?.as_nbt();
    let Some(Tag::Compound(entry)) = patch.get(&TARGET_COMPONENT.into()) else {
        return None;
    };
    target_from(entry)
}

/// The same stack with `target` written into its component patch; `None` when the
/// patch is refused.
fn with_item_target(stack: &ItemStack, target: &Target) -> Option<ItemStack> {
    let mut patch = stack
        .components()
        .map(|components| components.as_nbt().clone())
        .unwrap_or_default();
    patch.insert(TARGET_COMPONENT.into(), Tag::Compound(target_entry(target)));
    let mut written = stack.clone();
    written.set_components(patch).ok()?;
    Some(written)
}

/// The target list a distributor item carries between sneak-clicks and an
/// install (`ModDataComponents.MODULE_TARGET_LIST`), read from its component
/// patch.
fn item_targets(stack: &ItemStack) -> Vec<Target> {
    let Some(patch) = stack
        .components()
        .map(|components| components.as_nbt().clone())
    else {
        return Vec::new();
    };
    let Some(Tag::List(entries)) = patch.get(&TARGET_LIST_COMPONENT.into()) else {
        return Vec::new();
    };
    entries
        .iter()
        .filter_map(|held| match held {
            Tag::Compound(target) => target_from(target),
            _ => None,
        })
        .collect()
}

/// The same stack with `targets` written into its component patch as the
/// distributor's list; `None` when the patch is refused.
fn with_item_targets(stack: &ItemStack, targets: &[Target]) -> Option<ItemStack> {
    let mut patch = stack
        .components()
        .map(|components| components.as_nbt().clone())
        .unwrap_or_default();
    let entries: Vec<Tag> = targets
        .iter()
        .map(|target| Tag::Compound(target_entry(target)))
        .collect();
    patch.insert(TARGET_LIST_COMPONENT.into(), Tag::List(entries));
    let mut written = stack.clone();
    written.set_components(patch).ok()?;
    Some(written)
}

/// The installed modules, in slot order (`Modules`).
///
/// An entry whose id this port does not implement is kept as
/// [`ModuleKind::Registered`]: a save from a newer build, or a module another mod
/// registered, must survive being read and rewritten. Only an entry with no item
/// id at all is dropped.
fn read_modules(nbt: &Compound) -> Vec<Module> {
    let Some(Tag::List(entries)) = nbt.get(&KEY_MODULES.into()) else {
        return Vec::new();
    };
    entries
        .iter()
        .filter_map(|entry| {
            let Tag::Compound(entry) = entry else {
                return None;
            };
            let kind = ModuleKind::of(&string(entry, MODULE_ITEM)?);
            let direction = string(entry, MODULE_DIR)
                .and_then(|name| Relative::from_name(&name))
                .unwrap_or(Relative::None);
            let whitelist = matches!(entry.get(&MODULE_WHITELIST.into()), Some(Tag::Byte(1)));
            let items = match entry.get(&MODULE_FILTER.into()) {
                Some(Tag::List(items)) => items
                    .iter()
                    .filter_map(|item| match item {
                        // A count-1 entry is the plain id an older save wrote;
                        // a raw stack is `{item, count}` (the Creative Module).
                        Tag::String(item) => Some(FilterEntry::new(&item.to_string_lossy(), 1)),
                        Tag::Compound(stack) => {
                            let item = string(stack, "item")?;
                            match SmartFilter::of(&item) {
                                // A smart filter entry saves its payload under
                                // its own key (`regex`, `mods`).
                                Some(mut smart) => {
                                    if let Some(Tag::List(saved)) =
                                        stack.get(&smart_key(&smart).into())
                                    {
                                        for entry in saved {
                                            if let Tag::String(text) = entry {
                                                smart.add(&text.to_string_lossy());
                                            }
                                        }
                                    }
                                    // The Inspection Filter's join mode rides
                                    // beside its comparison list; every other
                                    // kind ignores it.
                                    if let Some(Tag::Byte(all)) = stack.get(&"match_all".into()) {
                                        smart.set_match_all(*all != 0);
                                    }
                                    Some(FilterEntry::smart(&item, smart))
                                }
                                None => Some(FilterEntry::new(&item, count(stack, "count"))),
                            }
                        }
                        _ => None,
                    })
                    .collect(),
                _ => Vec::new(),
            };
            let (player_settings, player_owner) = read_player(entry);
            let mut module = Module::new(kind, direction, Filter::stacks(whitelist, items))
                .with_player(player_settings, player_owner)
                .with_regulation(count(entry, MODULE_REGULATE))
                .with_redstone(RedstoneBehaviour::of(
                    &string(entry, MODULE_REDSTONE).unwrap_or_default(),
                ))
                .with_flinger(read_flinger(entry))
                .with_breaker(read_breaker(entry))
                .with_detector(read_detector(entry))
                .with_template(read_template(entry))
                .with_targets(read_targets(entry))
                .with_distributor(read_distributor(entry))
                .with_fluid_settings(read_fluid_settings(entry));
            module.set_dist_next(
                usize::try_from(count(entry, MODULE_DIST_NEXT)).unwrap_or(usize::MAX),
            );
            module.set_creative_next(
                usize::try_from(count(entry, MODULE_CREATIVE_NEXT)).unwrap_or(usize::MAX),
            );
            let module = match read_target(entry) {
                Some(target) => module.with_target(target),
                None => module,
            };
            let mut module = module.with_augments(read_augments(entry));
            // The Filter Round Robin cursor, read after the augments so it
            // normalises against the entry list they switch on.
            module.filter.set_rr_counter(
                usize::try_from(count(entry, MODULE_RR_COUNTER)).unwrap_or(usize::MAX),
            );
            module.set_xp_buffer(count(entry, MODULE_XP_BUFFER));
            Some(module)
        })
        .collect()
}

/// Write the modules back (`Modules`), dropping any past the ninth slot.
fn write_modules(nbt: &mut Compound, modules: &[Module]) {
    let entries: Vec<Tag> = modules
        .iter()
        .take(MODULE_SLOTS)
        .map(|module| {
            let mut entry = Compound::new();
            entry.insert(MODULE_ITEM.into(), Tag::String(module.kind.item().into()));
            entry.insert(
                MODULE_DIR.into(),
                Tag::String(module.direction.name().into()),
            );
            entry.insert(
                MODULE_WHITELIST.into(),
                Tag::Byte(i8::from(module.filter.whitelist())),
            );
            let items: Vec<Tag> = module
                .filter
                .entries()
                .iter()
                .map(|stack| {
                    // A smart filter saves its payload beside its id; a plain
                    // count-1 entry keeps the plain id an older save wrote,
                    // and a raw stack is `{item, count}` (the Creative Module).
                    if let Some(smart) = stack.smart_filter() {
                        let mut saved = Compound::new();
                        saved.insert("item".into(), Tag::String(stack.item.as_str().into()));
                        let entries: Vec<Tag> = smart
                            .entries()
                            .iter()
                            .map(|entry| Tag::String(entry.as_str().into()))
                            .collect();
                        saved.insert(smart_key(smart).into(), Tag::List(entries));
                        // An Inspection Filter's join mode is saved beside
                        // its comparisons (upstream's `ComparisonList.matchAll`).
                        if matches!(smart, SmartFilter::Inspection { .. }) {
                            saved
                                .insert("match_all".into(), Tag::Byte(i8::from(smart.match_all())));
                        }
                        return Tag::Compound(saved);
                    }
                    if stack.count == 1 {
                        Tag::String(stack.item.as_str().into())
                    } else {
                        let mut saved = Compound::new();
                        saved.insert("item".into(), Tag::String(stack.item.as_str().into()));
                        saved.insert(
                            "count".into(),
                            Tag::Int(i32::try_from(stack.count).unwrap_or(i32::MAX)),
                        );
                        Tag::Compound(saved)
                    }
                })
                .collect();
            entry.insert(MODULE_FILTER.into(), Tag::List(items));
            if module.regulation() > 0 {
                entry.insert(
                    MODULE_REGULATE.into(),
                    Tag::Int(i32::try_from(module.regulation()).unwrap_or(i32::MAX)),
                );
            }
            if module.redstone() != RedstoneBehaviour::Always {
                entry.insert(
                    MODULE_REDSTONE.into(),
                    Tag::String(module.redstone().name().into()),
                );
            }
            if matches!(module.kind, ModuleKind::Flinger) {
                write_flinger(&mut entry, module.flinger());
            }
            // The Extruder is an `IPickaxeUser` too: its Breaker-derived pickaxe
            // decides what its arm can harvest on the way back in.
            if matches!(module.kind, ModuleKind::Breaker | ModuleKind::Extruder1) {
                write_breaker(&mut entry, module.breaker());
            }
            if matches!(module.kind, ModuleKind::Detector) {
                write_detector(&mut entry, module.detector());
            }
            if matches!(module.kind, ModuleKind::Extruder2) {
                write_template(&mut entry, module.template());
            }
            if let Some(target) = &module.target {
                write_target(&mut entry, target);
            }
            if matches!(
                module.kind,
                ModuleKind::Distributor | ModuleKind::EnergyDistributor
            ) {
                if !module.targets().is_empty() {
                    let targets: Vec<Tag> = module
                        .targets()
                        .iter()
                        .map(|target| Tag::Compound(target_entry(target)))
                        .collect();
                    entry.insert(MODULE_TARGETS.into(), Tag::List(targets));
                }
                write_distributor(&mut entry, module.distributor());
                if module.dist_next() != 0 {
                    entry.insert(
                        MODULE_DIST_NEXT.into(),
                        Tag::Int(i32::try_from(module.dist_next()).unwrap_or(i32::MAX)),
                    );
                }
            }
            if module.creative_next() != 0 {
                entry.insert(
                    MODULE_CREATIVE_NEXT.into(),
                    Tag::Int(i32::try_from(module.creative_next()).unwrap_or(i32::MAX)),
                );
            }
            if module.filter.rr_counter() != 0 {
                entry.insert(
                    MODULE_RR_COUNTER.into(),
                    Tag::Int(i32::try_from(module.filter.rr_counter()).unwrap_or(i32::MAX)),
                );
            }
            if module.xp_buffer() != 0 {
                entry.insert(
                    MODULE_XP_BUFFER.into(),
                    Tag::Int(i32::try_from(module.xp_buffer()).unwrap_or(i32::MAX)),
                );
            }
            if matches!(module.kind, ModuleKind::Player) {
                write_player(&mut entry, module.player_settings(), module.player_owner());
            }
            if matches!(module.kind, ModuleKind::Fluid | ModuleKind::FluidMk2) {
                write_fluid_settings(&mut entry, module.fluid_settings());
            }
            if !module.augments().is_empty() {
                write_augments(&mut entry, module.augments());
            }
            Tag::Compound(entry)
        })
        .collect();
    nbt.insert(KEY_MODULES.into(), Tag::List(entries));
}

/// A module's four augment slots (`Augments`), in slot order.
///
/// An augment this port does not run is kept as [`AugmentKind::Registered`], as a
/// foreign module or upgrade is: a save from a newer build, or an add-on's
/// augment, must survive being read and rewritten. A slot with no id, or with a
/// count of zero or less, is not a slot at all.
fn read_augments(entry: &Compound) -> Augments {
    let Some(Tag::List(entries)) = entry.get(&MODULE_AUGMENTS.into()) else {
        return Augments::default();
    };
    let slots = entries
        .iter()
        .filter_map(|entry| {
            let Tag::Compound(slot) = entry else {
                return None;
            };
            let kind = AugmentKind::of(&string(slot, AUGMENT_ITEM)?);
            // A slot that names an augment but no count holds one of it.
            let held = if slot.contains_key(&AUGMENT_COUNT.into()) {
                count(slot, AUGMENT_COUNT)
            } else {
                1
            };
            Augment::new(kind, held)
        })
        .collect();
    Augments::new(slots)
}

/// Write a module's augment slots back (`Augments`), in the upgrades' list shape.
fn write_augments(entry: &mut Compound, augments: &Augments) {
    let slots: Vec<Tag> = augments
        .slots()
        .iter()
        .map(|slot| {
            let mut written = Compound::new();
            written.insert(AUGMENT_ITEM.into(), Tag::String(slot.kind.item().into()));
            written.insert(
                AUGMENT_COUNT.into(),
                Tag::Int(i32::try_from(slot.count).unwrap_or(i32::MAX)),
            );
            Tag::Compound(written)
        })
        .collect();
    entry.insert(MODULE_AUGMENTS.into(), Tag::List(slots));
}

/// The five upgrade slots (`Upgrades`), in slot order.
///
/// A slot's id this port does not run is kept as [`UpgradeKind::Registered`], as a
/// foreign module is: a save from a newer build, or an add-on's upgrade, must
/// survive being read and rewritten. A slot with no id, or with a count of zero
/// or less, is not a slot at all.
fn read_upgrades(nbt: &Compound) -> Upgrades {
    let Some(Tag::List(entries)) = nbt.get(&KEY_UPGRADES.into()) else {
        return Upgrades::default();
    };
    let slots = entries
        .iter()
        .filter_map(|entry| {
            let Tag::Compound(entry) = entry else {
                return None;
            };
            let kind = UpgradeKind::of(&string(entry, UPGRADE_ITEM)?);
            // A slot that names an upgrade but no count holds one of it.
            let held = if entry.contains_key(&UPGRADE_COUNT.into()) {
                count(entry, UPGRADE_COUNT)
            } else {
                1
            };
            Upgrade::new(kind, held)
        })
        .collect();
    Upgrades::new(slots)
}

/// Write the five upgrade slots back (`Upgrades`), the kind's limit applied.
fn write_upgrades(nbt: &mut Compound, upgrades: &Upgrades) {
    let entries: Vec<Tag> = upgrades
        .slots()
        .iter()
        .map(|slot| {
            let mut entry = Compound::new();
            entry.insert(UPGRADE_ITEM.into(), Tag::String(slot.kind.item().into()));
            entry.insert(
                UPGRADE_COUNT.into(),
                Tag::Int(i32::try_from(slot.count).unwrap_or(i32::MAX)),
            );
            Tag::Compound(entry)
        })
        .collect();
    nbt.insert(KEY_UPGRADES.into(), Tag::List(entries));
}

/// The router's own redstone mode as its save carries it (`Redstone` at the
/// top level): an absent or unknown name is ALWAYS, as `forValue` reads it.
fn read_router_redstone(nbt: &Compound) -> RedstoneBehaviour {
    let Some(name) = string(nbt, KEY_REDSTONE_MODE) else {
        return RedstoneBehaviour::Always;
    };
    RedstoneBehaviour::of(&name)
}

/// The router's FE store as its save carries it (`RouterEnergyBuffer`'s
/// `Energy`/`Excess`), before any capacity is applied. A missing or negative
/// field is zero.
fn read_energy_store(nbt: &Compound) -> EnergyStore {
    EnergyStore::new(count(nbt, KEY_ENERGY), count(nbt, KEY_ENERGY_EXCESS))
}

/// Write the FE store back, both ints always present so the capability handler
/// and the tick read the same save.
fn write_energy_store(nbt: &mut Compound, store: &EnergyStore) {
    nbt.insert(
        KEY_ENERGY.into(),
        Tag::Int(i32::try_from(store.stored).unwrap_or(i32::MAX)),
    );
    nbt.insert(
        KEY_ENERGY_EXCESS.into(),
        Tag::Int(i32::try_from(store.excess).unwrap_or(i32::MAX)),
    );
}

/// The router's fluid tank as its save carries it (the fluid id string and
/// its millibuckets, beside the FE store). A missing or negative field is
/// empty; a save past the capacity clamps on the read.
fn read_fluid_store(nbt: &Compound) -> FluidStore {
    let fluid = string(nbt, KEY_FLUID).unwrap_or_default();
    FluidStore::new(&fluid, count(nbt, KEY_FLUID_AMOUNT)).normalized()
}

/// Write the fluid tank back, both fields always present so the capability
/// handler and the tick read the same save (an empty tank names no fluid).
fn write_fluid_store(nbt: &mut Compound, tank: &FluidStore) {
    let tank = tank.clone().normalized();
    nbt.insert(KEY_FLUID.into(), Tag::String(tank.fluid().into()));
    nbt.insert(
        KEY_FLUID_AMOUNT.into(),
        Tag::Int(i32::try_from(tank.amount()).unwrap_or(i32::MAX)),
    );
}

/// The Mk1 Extruders' current extension, one int per absolute face
/// (`CompiledExtruderModule1.distance`, keyed by `NBT_EXTRUDER_DIST + facing`).
/// A missing or malformed entry is zero: no arm is out.
fn read_extension(nbt: &Compound) -> [i32; FACE_COUNT] {
    let mut out = [0; FACE_COUNT];
    let Some(Tag::Compound(saved)) = nbt.get(&KEY_EXTENSION.into()) else {
        return out;
    };
    for (face, name) in FACE_NAMES.iter().enumerate() {
        out[face] = int(saved, name).unwrap_or(0).max(0);
    }
    out
}

/// Write the extension data back. A zero length is omitted, as upstream never
/// writes one; a save with no extended arm carries no `ExtruderDist` at all.
fn write_extension(nbt: &mut Compound, extension: &[i32; FACE_COUNT]) {
    let mut saved = Compound::new();
    for (face, name) in FACE_NAMES.iter().enumerate() {
        if extension[face] > 0 {
            saved.insert((*name).into(), Tag::Int(extension[face]));
        }
    }
    if saved.is_empty() {
        nbt.remove(&KEY_EXTENSION.into());
    } else {
        nbt.insert(KEY_EXTENSION.into(), Tag::Compound(saved));
    }
}

// ---------------------------------------------------------------------------
// The router's saved contents on its item
// ---------------------------------------------------------------------------

/// Vanilla's component for a block entity's saved data: `BlockItem`'s
/// `updateCustomBlockEntityTag` merges it into the new block entity when the
/// item is placed.
const BLOCK_ENTITY_DATA: &str = "minecraft:block_entity_data";

/// The router block entity type's registry id. A `minecraft:block_entity_data`
/// payload is loaded only when its `id` names the block entity it is placed as
/// (`TypedEntityData.loadInto`), so the carried compound is tagged with it.
const ROUTER_TYPE: &str = "modularrouters:modular_router";

/// The router's item, resolved in [`declare`]: `block_drops` has no game host
/// to resolve it from.
static ROUTER_ITEM: OnceLock<ItemKey> = OnceLock::new();

/// The component patch a broken router's item carries: its whole saved
/// compound under vanilla's `minecraft:block_entity_data`, tagged with the
/// block entity type. Upstream's loot table copies the module, upgrade and
/// redstone components and drops the buffer separately; this port carries the
/// one compound the pin's placement applies, buffer included.
fn router_patch(saved: &Compound) -> Compound {
    let mut payload = saved.clone();
    payload.insert("id".into(), Tag::String(ROUTER_TYPE.into()));
    let mut patch = Compound::new();
    patch.insert(BLOCK_ENTITY_DATA.into(), Tag::Compound(payload));
    patch
}

/// `BlockDropsEvent`: a broken router keeps its saved contents on its item.
pub(crate) fn block_drops(level: &dyn LevelHost, event: &mut BlockDropsEvent<'_>) -> Flow {
    if level.state_block(event.state) != Some(ROUTER) {
        return Flow::Continue;
    }
    let Some(entity) = event.block_entity else {
        return Flow::Continue;
    };
    let Some(saved) = level.block_entity_data(entity) else {
        return Flow::Continue;
    };
    let Some(item) = ROUTER_ITEM.get() else {
        return Flow::Continue;
    };
    let patch = router_patch(&saved);
    for drop in event.drops.iter_mut() {
        if drop.stack.item() == *item {
            let _ = drop.stack.apply_components(&patch);
        }
    }
    Flow::Continue
}

/// Cut a router save carried on an item to this router's capacity and drop the
/// transient redstone baseline a load resets (`lastPower` is not saved
/// upstream). Returns whether anything changed.
fn clamp_router_save(nbt: &mut Compound) -> bool {
    let mut changed = false;
    if let Some(old) = nbt.get(&KEY_MODULES.into()).cloned() {
        let modules = read_modules(nbt);
        write_modules(nbt, &modules);
        changed |= nbt.get(&KEY_MODULES.into()) != Some(&old);
    }
    if let Some(old) = nbt.get(&KEY_UPGRADES.into()).cloned() {
        let upgrades = read_upgrades(nbt);
        write_upgrades(nbt, &upgrades);
        changed |= nbt.get(&KEY_UPGRADES.into()) != Some(&old);
    }
    let upgrades = read_upgrades(nbt);
    let stored = read_energy_store(nbt);
    let energy = stored.normalized(upgrades.energy());
    if energy != stored {
        write_energy_store(nbt, &energy);
        changed = true;
    }
    let tank = read_fluid_store(nbt);
    let fluid = string(nbt, KEY_FLUID).unwrap_or_default();
    if count(nbt, KEY_FLUID_AMOUNT) != tank.amount() || fluid != tank.fluid() {
        write_fluid_store(nbt, &tank);
        changed = true;
    }
    if nbt.remove(&KEY_LAST_POWER.into()).is_some() {
        changed = true;
    }
    changed
}

/// The router item's Part: a placed router takes the compound its item carries
/// (vanilla has already merged it) and clamps it to this router's capacity, as
/// `ModularRouterBlockEntity.loadAdditional` reads each handler through its own
/// limit.
struct RouterItemPart;

#[mod_api::horizon_part]
impl ItemPart for RouterItemPart {
    fn on_block_placed_by(&self, host: &mut dyn ServerHost, event: &mut OnBlockPlacedByEvent<'_>) {
        let Some(player) = event.placer else {
            return;
        };
        let Some(level) = player.level(&*host) else {
            return;
        };
        let Some(entity) = host.block_entity(level, event.pos) else {
            return;
        };
        let Some(mut data) = entity.data(&*host) else {
            return;
        };
        if clamp_router_save(&mut data) {
            let _ = entity.replace_data(host, data);
        }
    }
}

/// The component key that makes two stacks of one item different resources (an
/// empty string for a plain stack): the item's component patch, as its network
/// NBT in hex. The SDK exports neither SNBT writer, so this is the identity the
/// pure layer compares.
fn component_key(stack: &ItemStack) -> String {
    let Some(components) = stack.components() else {
        return String::new();
    };
    let tag = Tag::from(components.as_nbt());
    let Ok(bytes) = Vec::<u8>::try_from(&tag) else {
        return String::new();
    };
    let mut text = String::with_capacity(4 + bytes.len() * 2);
    text.push_str("hex:");
    for byte in bytes {
        use std::fmt::Write as _;
        let _ = write!(text, "{byte:02x}");
    }
    text
}

/// `InspectionSubject.asPercentage`: the fraction of `max` left, in whole
/// percent, and 0 for a zero maximum (upstream's issue-82 guard).
fn percent(value: u32, max: u32) -> i32 {
    if max == 0 {
        return 0;
    }
    i32::try_from(u64::from(value) * 100 / u64::from(max)).unwrap_or(i32::MAX)
}

/// The component-read values an Inspection Filter compares: durability, food
/// and the highest enchantment level, from the stack's own patch and its item's
/// prototype defaults (`InspectionSubject`'s evaluators). The item capabilities
/// (energy, fluid) are host calls and are added by
/// [`with_capability_values`] where the host can open a transaction.
fn inspection_values(host: &dyn Host, stack: &ItemStack) -> InspectionValues {
    let item = stack.item();
    let patch = stack.components().map(|components| components.as_nbt());
    let component = |id: &str| -> Option<Tag> {
        patch
            .as_ref()
            .and_then(|patch| patch.get(&id.into()))
            .cloned()
            .or_else(|| host.item_default_component(item, id))
    };
    // `getDurabilityPercent`: only a damageable item answers, from its
    // effective maximum (a patch override, else the prototype's).
    let max_damage = match component("minecraft:max_damage") {
        Some(Tag::Int(max)) => u32::try_from(max).unwrap_or(0),
        _ => host.max_damage(item).unwrap_or(0),
    };
    let durability =
        (max_damage > 0).then(|| percent(max_damage.saturating_sub(stack.damage()), max_damage));
    // `getFoodValue`: the FOOD component's nutrition points.
    let food = match component("minecraft:food") {
        Some(Tag::Compound(food)) => match food.get(&"nutrition".into()) {
            Some(Tag::Int(nutrition)) => Some(*nutrition),
            _ => None,
        },
        _ => None,
    };
    // `getHighestEnchantLevel`: every enchantment on the stack, a book's
    // `stored_enchantments` included.
    let enchant = ["minecraft:enchantments", "minecraft:stored_enchantments"]
        .iter()
        .filter_map(|id| component(id))
        .filter_map(|tag| match tag {
            Tag::Compound(component) => match component.get(&"levels".into()) {
                Some(Tag::Compound(levels)) => levels
                    .values()
                    .filter_map(|level| match level {
                        Tag::Int(level) => Some(*level),
                        _ => None,
                    })
                    .max(),
                _ => None,
            },
            _ => None,
        })
        .max();
    InspectionValues {
        durability,
        food,
        enchant,
        ..InspectionValues::default()
    }
}

/// Add the gauged item-capability subjects (energy, fluid) to a stack's
/// inspection values: the item's own handlers at a scratch place, read in one
/// transaction that writes nothing back (`InspectionSubject.getEnergyPercent` /
/// `getFluidPercent`, which ask `Capabilities.EnergyStorage.ITEM` and
/// `FluidUtil.getFluidHandler`).
fn with_capability_values(
    host: &mut dyn ServerHost,
    stack: &ItemStack,
    mut values: InspectionValues,
) -> InspectionValues {
    let read = host.transaction(|host, tx| {
        let Some(place) = host.scratch_stack(tx, stack.clone()).ok().flatten() else {
            return Ok::<(), ()>(());
        };
        if let Some(capability) = place.capability(host, &ITEM_ENERGY) {
            let capacity = capability.capacity(host);
            if capacity > 0 {
                values.energy = Some(percent(capability.amount(host), capacity));
            }
        }
        if let Some(capability) = place.capability(host, &ITEM_FLUIDS) {
            let mut total = 0u32;
            let mut max = 0u32;
            for index in 0..capability.size(host) {
                let Some(resource) = capability.resource(host, index) else {
                    continue;
                };
                max += capability.capacity(host, index, &resource);
                total += capability.amount(host, index);
            }
            if max > 0 {
                values.fluid = Some(percent(total, max));
            }
        }
        Ok::<(), ()>(())
    });
    let _ = read;
    values
}

/// A stack as the pure layer reads it: its item id, its count, the component
/// key that tells two stacks of one item apart, and the values an Inspection
/// Filter compares.
fn saved_stack(host: &dyn Host, stack: &ItemStack) -> Stack {
    Stack {
        item: stack.item().id(host),
        count: stack.count(),
        extra: component_key(stack),
        inspection: inspection_values(host, stack),
    }
}

/// [`saved_stack`] with the item-capability subjects filled too: for the
/// buffer stack of a module operation, where the server host can open the
/// transaction an item handler is read in.
fn saved_stack_with_caps(host: &mut dyn ServerHost, stack: &ItemStack) -> Stack {
    let mut saved = saved_stack(&*host, stack);
    saved.inspection = with_capability_values(host, stack, saved.inspection);
    saved
}

// ---------------------------------------------------------------------------
// The router's operation
// ---------------------------------------------------------------------------

/// The level the server is ticking now: the one a block-entity tick runs in.
fn level_in_place(host: &dyn ServerHost) -> Option<LevelRef> {
    host.levels()
        .list_levels()
        .into_iter()
        .find(|&level| level.in_place(host))
}

/// The router's facing, from its `facing` state property.
fn facing_at(host: &dyn Host, level: LevelRef, pos: Pos) -> Facing {
    let name = level.block_property(host, pos, FACING).unwrap_or_default();
    facing_of_state(&name)
}

/// The item handler of the block at `pos`, reached through the side `side`
/// (NeoForge's `Capabilities.ItemHandler.BLOCK` with its `Direction` context), or
/// through any side when `side` is `None`.
fn handler_facing(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    side: Option<Direction>,
) -> Option<Capability<dyn ResourceHandler<ItemResource>>> {
    let handler = level.capability(host, &ITEMS, pos, side)?;
    (handler.size(host) > 0).then_some(handler)
}

/// The item handler of the block opposite `face` from a router: the side of a
/// neighbour that faces the router.
fn handler(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    face: usize,
) -> Option<Capability<dyn ResourceHandler<ItemResource>>> {
    handler_facing(host, level, pos, Some(Direction::ALL[face].opposite()))
}

/// What one handler offers, as the pure layer reads a container: its slots, the
/// item keys they hold, and each item's max stack size.
struct Offered {
    slots: Vec<Slot>,
    keys: BTreeMap<String, (ItemKey, u32)>,
}

/// A container's takeable slots. Every slot a side-filtered handler lists is one
/// the side reaches, so it is takeable through that side; the extract is what
/// the engine has the last word on.
fn read_offered(
    host: &mut dyn ServerHost,
    handler: &Capability<dyn ResourceHandler<ItemResource>>,
) -> Offered {
    let mut slots = Vec::new();
    let mut keys = BTreeMap::new();
    for index in 0..handler.size(host) {
        let Some(resource) = handler.resource(host, index) else {
            continue;
        };
        let item = resource.item();
        let id = item.id(&*host);
        let max = host.max_stack_size(item).unwrap_or(64);
        keys.insert(id.clone(), (item, max));
        let count = handler.amount(host, index);
        slots.push(
            Slot::new(index, &id, count)
                .with_extra(&component_key(resource.as_stack()))
                .with_inspection(inspection_values(&*host, resource.as_stack())),
        );
    }
    Offered { slots, keys }
}

/// One puller operation: take from the container at `source`, reached through
/// `side`, into the buffer (`CompiledPullerModule1.execute` →
/// `CompiledModule.transferToRouter`). A Mk1 reaches the neighbour through the
/// side facing the router; a Mk2 reaches its selected block through the face the
/// player clicked, as `ModuleTarget` keeps it.
fn pull(
    host: &mut dyn ServerHost,
    level: LevelRef,
    source: Pos,
    side: Direction,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> bool {
    let Some(container) = handler_facing(host, level, source, Some(side)) else {
        return false;
    };
    let offered = read_offered(host, &container);
    let buffer = entity.items.get(BUFFER_SLOT).and_then(Option::as_ref);
    let buffer = buffer.map(|stack| saved_stack(&*host, stack));
    let max_for = |item: &str| offered.keys.get(item).map_or(64, |(_, max)| *max);
    let Some((slot, wanted)) = pick_pull(
        &offered.slots,
        &module.filter,
        buffer.as_ref(),
        max_for,
        items,
        module.regulation_amount(),
    ) else {
        return false;
    };
    let Some(resource) = container.resource(host, slot) else {
        return false;
    };
    let taken = host
        .transaction(|host, tx| Ok::<u32, ()>(container.extract(host, tx, slot, &resource, wanted)))
        .unwrap_or(0);
    if taken == 0 {
        return false;
    }
    let Some(mut stack) = resource.to_stack(taken) else {
        return false;
    };
    let pulled = saved_stack(&*host, &stack);
    let after = buffer_after_pull(buffer.as_ref(), &pulled, taken);
    if stack.set_count(after.count).is_err() {
        return false;
    }
    write_buffer(entity, Some(stack));
    true
}

/// The first container a sender reaches along `face`, stopping at a block the
/// scan cannot pass (`CompiledSenderModule1.getEffectiveTarget`).
fn sender_target(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    face: usize,
    range: i32,
) -> Option<Pos> {
    let airs = airs(host)?;
    for candidate in scan_positions(pos, face, range) {
        if handler(host, level, candidate, face).is_some() {
            return Some(candidate);
        }
        let block = level.block(&*host, candidate)?;
        // `CompiledSenderModule1.isPassable` stops only at a block that is
        // solid-render (its other half, `blockHasSolidSide`, has no pin
        // query; a solid-render state is a full opaque cube, so they agree
        // on carried content - recorded as a deviation).
        let solid = level
            .block_state(&*host, candidate)
            .and_then(|state| host.block_states().is_solid_render(state));
        if !scan_passes(solid, airs.contains(&block)) {
            return None;
        }
    }
    None
}

/// The three airs, resolved once per scan.
fn airs(host: &dyn Host) -> Option<Vec<BlockKey>> {
    AIRS.iter().map(|name| host.block_key(name)).collect()
}

/// Whether `block` is one of the three airs (`Level.isEmptyBlock`'s set).
fn is_air(host: &dyn Host, block: BlockKey) -> bool {
    airs(host).is_some_and(|list| list.contains(&block))
}

/// One sender operation into the container at `target`, reached through `face`.
///
/// Both Senders share this insert: the Mk1 finds its target by scanning its
/// direction, the Mk2's is the block the player selected
/// (`CompiledSenderModule2.findTargetInventory` overrides only *which* handler,
/// and `CompiledSenderModule1.execute` is the move either way). An item the
/// target refuses stays in the buffer, as upstream's `insertItem` remainder does.
fn send_to(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target: Pos,
    face: usize,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> bool {
    let Some(stack) = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned()
    else {
        return false;
    };
    let buffer = saved_stack(&*host, &stack);
    let Some((_, items)) = pick_send(Some(&buffer), &module.filter, items) else {
        return false;
    };
    let Some(container) = handler(host, level, target, face) else {
        return false;
    };
    // A Regulator Augment's amount is the target's floor: count what it already
    // holds (`InventoryUtils.countItems`, capped at the amount) and send only the
    // room left, nothing once it holds the amount.
    let amount = module.regulation_amount();
    let wanted = if amount == 0 {
        items
    } else {
        let offered = read_offered(host, &container);
        let existing = offered
            .slots
            .iter()
            .filter(|slot| slot.is(&buffer))
            .map(|slot| slot.count)
            .sum::<u32>()
            .min(amount);
        send_quota(items, amount, existing)
    };
    if wanted == 0 {
        return false;
    }
    let resource = ItemResource::of(&stack);
    let sent = host
        .transaction(|host, tx| Ok::<u32, ()>(container.insert_any(host, tx, &resource, wanted)))
        .unwrap_or(0);
    if sent == 0 {
        return false;
    }
    match buffer_after_send(&buffer, sent) {
        Some(after) => {
            let mut left = stack;
            if left.set_count(after.count).is_err() {
                return false;
            }
            write_buffer(entity, Some(left));
        }
        None => write_buffer(entity, None),
    }
    true
}

/// One Sender Mk1 operation: move from the buffer into the first container in
/// range (`CompiledSenderModule1.execute`).
fn send(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    face: usize,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> bool {
    // The module's own reach (`IRangedModule.getCurrentRange`): the Sender Mk1
    // scans 8 blocks, 16 with Range Up augments, 1 at the least.
    let Some(range) = module.current_range() else {
        return false;
    };
    let Some(target) = sender_target(host, level, pos, face, range) else {
        return false;
    };
    send_to(host, level, target, face, module, entity, items)
}

/// One Sender Mk2 operation: move from the buffer into the block the player
/// selected (`CompiledSenderModule2.findTargetInventory`), reached through the
/// face the player clicked (`ModuleTarget`).
///
/// `CompiledModule.isTargetValid` keeps a target only when it stands in the
/// router's own level and inside the module's reach (`distSqr <= range²`), so an
/// out-of-reach or cross-level target is no operation at all. A Mk2 with **no**
/// selected block does nothing: it never falls back to scanning its direction
/// (upstream `setupTargets` returns an empty list for an unselected targeted
/// module, and the router then skips it).
fn send_target(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    dimension: &str,
) -> bool {
    let Some(target) = &module.target else {
        return false;
    };
    // The reach is the module's own (`getCurrentRange`), so its Range Augments
    // decide whether the selected block is in range at all.
    let Some(range) = module.current_range() else {
        return false;
    };
    if !target.same_world(dimension) || !in_range(pos, target.pos, range) {
        return false;
    }
    send_to(host, level, target.pos, target.face, module, entity, items)
}

/// One Distributor Module operation (`CompiledDistributorModule.execute`): pick
/// this operation's target out of the selected list by the saved strategy, then
/// push into it (or pull from it, `TO_ROUTER`) exactly as a Sender/Puller Mk2
/// would. Returns whether work happened and, when a target was chosen, the
/// round-robin cursor to save — upstream advances its cursor inside the choice,
/// before the move is attempted, so a refused insert still moves it.
///
/// `CompiledModule.isTargetValid` keeps only same-world targets inside the
/// module's reach, and `setupTargets` sorts what is left nearest-first; the
/// strategy scan (and its indices) is over that filtered, sorted list. Whether
/// a target accepts is upstream's probe: a simulate-insert of this operation's
/// peeked stack (`okToInsert`), or a pullable matching slot (`okToExtract`,
/// which is `pick_pull` over the offered slots here).
#[allow(clippy::too_many_arguments)]
fn distributor_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    dimension: &str,
    game_time: u64,
) -> (bool, Option<usize>) {
    let Some(range) = module.current_range() else {
        return (false, None);
    };
    let mut valid: Vec<(i64, &Target)> = module
        .targets()
        .iter()
        .filter(|target| target.same_world(dimension) && in_range(pos, target.pos, range))
        .map(|target| {
            let dist: i64 = [0, 1, 2]
                .iter()
                .map(|&axis| {
                    let delta = i64::from(target.pos[axis]) - i64::from(pos[axis]);
                    delta * delta
                })
                .sum();
            (dist, target)
        })
        .collect();
    valid.sort_by_key(|(dist, _)| *dist);
    if valid.is_empty() {
        return (false, None);
    }
    let settings = module.distributor();
    let buffer = buffer_stack(&*host, entity);
    let accepting: Vec<bool> = valid
        .iter()
        .map(|(_, target)| {
            if settings.pulling {
                let Some(container) =
                    handler_facing(host, level, target.pos, Some(Direction::ALL[target.face]))
                else {
                    return false;
                };
                let offered = read_offered(host, &container);
                let max_for = |item: &str| offered.keys.get(item).map_or(64, |(_, max)| *max);
                pick_pull(
                    &offered.slots,
                    &module.filter,
                    buffer.as_ref(),
                    max_for,
                    items,
                    module.regulation_amount(),
                )
                .is_some()
            } else {
                let (Some(held), Some((_, wanted))) = (
                    entity.items.get(BUFFER_SLOT).and_then(Option::as_ref),
                    pick_send(buffer.as_ref(), &module.filter, items),
                ) else {
                    return false;
                };
                let Some(container) = handler(host, level, target.pos, target.face) else {
                    return false;
                };
                let resource = ItemResource::of(held);
                (0..container.size(host))
                    .map(|slot| container.capacity(host, slot, &resource))
                    .sum::<u32>()
                    >= wanted
            }
        })
        .collect();
    // RANDOM's index: upstream draws from the level's random inside the choice;
    // that source is not handed to a block-entity tick at this pin
    // (`LevelRandomHost` serves other hooks), so the index is mixed from the
    // operation tick and the router's position — uniform over the list across
    // operations, which is all the strategy promises.
    let mixed = game_time
        ^ (i64::from(pos[0]) as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15)
        ^ (i64::from(pos[1]) as u64).wrapping_mul(0xC2B2_AE3D_27D4_EB4F)
        ^ (i64::from(pos[2]) as u64).wrapping_mul(0x1656_67B1_9E37_79F9);
    let random_index = usize::try_from(mixed % 1_000_003).unwrap_or(0);
    let Some((pick, next)) = distributor_choice(
        settings.strategy,
        &accepting,
        module.dist_next(),
        random_index,
    ) else {
        return (false, None);
    };
    let target = valid[pick].1;
    let ran = if settings.pulling {
        pull(
            host,
            level,
            target.pos,
            Direction::ALL[target.face],
            module,
            entity,
            items,
        )
    } else {
        send_to(host, level, target.pos, target.face, module, entity, items)
    };
    (ran, Some(next))
}

/// What a Player Module's section of its owner's inventory currently holds:
/// the pure layer's slot view, each held stack's item key and max stack size,
/// and the stacks themselves by slot number, for the write back.
struct PlayerView {
    slots: Vec<Slot>,
    keys: BTreeMap<String, (ItemKey, u32)>,
    held: BTreeMap<u32, ItemStack>,
}

/// One section of a live player's inventory, as [`PlayerView`]. The ender
/// section reads the ender listing (slots numbered inside that inventory);
/// the others read the inventory listing kept to the section's slots.
fn player_view(
    host: &mut dyn ServerHost,
    player: PlayerRef,
    section: PlayerSection,
) -> Option<PlayerView> {
    let listing = if matches!(section, PlayerSection::Ender) {
        player.ender_chest(&*host)?
    } else {
        player
            .inventory_slots(&*host)?
            .into_iter()
            .filter(|(slot, _)| section.contains(*slot))
            .collect()
    };
    let mut view = PlayerView {
        slots: Vec::new(),
        keys: BTreeMap::new(),
        held: BTreeMap::new(),
    };
    for (slot, stack) in listing {
        let item = stack.item();
        let id = item.id(&*host);
        let max = host.max_stack_size(item).unwrap_or(64);
        view.keys.insert(id.clone(), (item, max));
        view.slots.push(
            Slot::new(slot as usize, &id, stack.count())
                .with_extra(&component_key(&stack))
                .with_inspection(inspection_values(&*host, &stack)),
        );
        view.held.insert(slot, stack);
    }
    Some(view)
}

/// Write one slot of the owner's section, journaled in a transaction so a
/// multi-slot insert that fails part way restores the slots it already
/// wrote. False when the write was refused (stale, dead, a bad stack): the
/// caller then moves nothing.
fn player_write(
    host: &mut dyn ServerHost,
    player: PlayerRef,
    section: PlayerSection,
    writes: &[(u32, Option<ItemStack>)],
) -> bool {
    host.transaction(|host, _tx| {
        for (slot, stack) in writes {
            let written = if matches!(section, PlayerSection::Ender) {
                player.set_ender_chest_slot(host, *slot, stack.clone())
            } else {
                player.set_inventory_slot(host, *slot, stack.clone())
            };
            written.map_err(|_| ())?;
        }
        Ok::<(), ()>(())
    })
    .is_ok()
}

/// Whether `item` is in the tag upstream refuses to move through a player
/// inventory (`player_module_blacklist`, shipped empty by the jar).
fn player_blacklisted(host: &dyn Host, item: &str) -> bool {
    let Some(entry) = host.registry_entry(ITEM_REGISTRY, item) else {
        return false;
    };
    host.registry_entry_in_tag(&entry, PLAYER_BLACKLIST_TAG)
        .unwrap_or(false)
}

/// One Player Module operation (`CompiledPlayerModule.execute`): move items
/// between the buffer and the saved owner's inventory section. The owner is
/// resolved live by UUID every operation — offline, the module does nothing,
/// as upstream's null live player does — and a blacklisted buffer stack
/// stops both directions before anything moves.
fn player_operation(
    host: &mut dyn ServerHost,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> bool {
    let Some(owner) = module.player_owner() else {
        return false;
    };
    let Some(player) = host.player(owner) else {
        return false;
    };
    let buffer = buffer_stack(&*host, entity);
    if let Some(stack) = &buffer
        && player_blacklisted(&*host, &stack.item)
    {
        return false;
    }
    let settings = module.player_settings();
    if settings.to_router {
        player_pull(host, player, module, entity, items, &buffer)
    } else {
        player_send(host, player, module, entity, items, &buffer)
    }
}

/// TO_ROUTER: take from the owner's section into the buffer, exactly as a
/// puller takes from a container (`transferToRouter` over the section's
/// handler). The owner's slot is written first, in its own transaction; the
/// buffer follows only once that write committed.
fn player_pull(
    host: &mut dyn ServerHost,
    player: PlayerRef,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    buffer: &Option<Stack>,
) -> bool {
    let settings = module.player_settings();
    let Some(view) = player_view(host, player, settings.section) else {
        return false;
    };
    let max_for = |item: &str| view.keys.get(item).map_or(64, |(_, max)| *max);
    let Some((slot, wanted)) = pick_pull(
        &view.slots,
        &module.filter,
        buffer.as_ref(),
        max_for,
        items,
        module.regulation_amount(),
    ) else {
        return false;
    };
    let Ok(slot) = u32::try_from(slot) else {
        return false;
    };
    let Some(held) = view.held.get(&slot) else {
        return false;
    };
    let left = held.count().saturating_sub(wanted);
    let remainder = if left == 0 {
        None
    } else {
        let mut rest = held.clone();
        if rest.set_count(left).is_err() {
            return false;
        }
        Some(rest)
    };
    if !player_write(host, player, settings.section, &[(slot, remainder)]) {
        return false;
    }
    let pulled = saved_stack(&*host, held);
    let after = buffer_after_pull(buffer.as_ref(), &pulled, wanted);
    let mut stack = held.clone();
    if stack.set_count(after.count).is_err() {
        return false;
    }
    write_buffer(entity, Some(stack));
    true
}

/// FROM_ROUTER: send from the buffer into the owner's section
/// (`transferItems` over the section's handler, the Regulator Augment's
/// amount the owner's floor). The section's slots are written first, in one
/// transaction planned whole by [`plan_player_insert`]; the buffer follows
/// only once they committed. The ARMOR section's special one-into-its-slot
/// insert has no equip-slot answer at this pin (no equipment-slot helper,
/// no `*_armor` item tags in 26.3), so it stays fail-closed here.
fn player_send(
    host: &mut dyn ServerHost,
    player: PlayerRef,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    buffer: &Option<Stack>,
) -> bool {
    let settings = module.player_settings();
    if matches!(settings.section, PlayerSection::Armor) {
        return false;
    }
    let Some(stack) = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned()
    else {
        return false;
    };
    let held_buffer = saved_stack(&*host, &stack);
    let Some((_, wanted)) = pick_send(buffer.as_ref(), &module.filter, items) else {
        return false;
    };
    let Some(view) = player_view(host, player, settings.section) else {
        return false;
    };
    let amount = module.regulation_amount();
    let existing = if amount == 0 {
        0
    } else {
        view.slots
            .iter()
            .filter(|slot| slot.is(&held_buffer))
            .map(|slot| slot.count)
            .sum::<u32>()
            .min(amount)
    };
    let wanted = send_quota(wanted, amount, existing);
    if wanted == 0 {
        return false;
    }
    let item = stack.item();
    let max = host.max_stack_size(item).unwrap_or(64);
    let Some(plan) = plan_player_insert(
        &view.slots,
        &settings.section.slot_numbers(),
        &held_buffer,
        wanted,
        max,
    ) else {
        return false;
    };
    let mut writes: Vec<(u32, Option<ItemStack>)> = Vec::new();
    for (slot, count) in plan {
        let mut put = match view.held.get(&slot) {
            Some(held) => held.clone(),
            None => match ItemStack::new(item, count) {
                Some(fresh) => fresh,
                None => return false,
            },
        };
        if put.set_count(count).is_err() {
            return false;
        }
        writes.push((slot, Some(put)));
    }
    if !player_write(host, player, settings.section, &writes) {
        return false;
    }
    match buffer_after_send(&held_buffer, wanted) {
        Some(after) => {
            let mut left = stack;
            if left.set_count(after.count).is_err() {
                return false;
            }
            write_buffer(entity, Some(left));
        }
        None => write_buffer(entity, None),
    }
    true
}

/// Save a distributor's round-robin cursor into its `Modules` entry (the tick's
/// write-back, beside the extruder distances it already writes).
fn set_dist_next_in_save(nbt: &mut Compound, slot: usize, next: usize) {
    let Some(Tag::List(entries)) = nbt.get_mut(&KEY_MODULES.into()) else {
        return;
    };
    let Some(Tag::Compound(entry)) = entries.get_mut(slot) else {
        return;
    };
    entry.insert(
        MODULE_DIST_NEXT.into(),
        Tag::Int(i32::try_from(next).unwrap_or(i32::MAX)),
    );
}

/// Save a Creative Module's round-robin cursor into its `Modules` entry (the
/// tick's write-back, beside the distributor's).
fn set_creative_next_in_save(nbt: &mut Compound, slot: usize, next: usize) {
    let Some(Tag::List(entries)) = nbt.get_mut(&KEY_MODULES.into()) else {
        return;
    };
    let Some(Tag::Compound(entry)) = entries.get_mut(slot) else {
        return;
    };
    entry.insert(
        MODULE_CREATIVE_NEXT.into(),
        Tag::Int(i32::try_from(next).unwrap_or(i32::MAX)),
    );
}

/// Save a module's Filter Round Robin cursor into its `Modules` entry (the
/// tick's write-back, beside the two round-robin cursors above).
fn set_rr_counter_in_save(nbt: &mut Compound, slot: usize, next: usize) {
    let Some(Tag::List(entries)) = nbt.get_mut(&KEY_MODULES.into()) else {
        return;
    };
    let Some(Tag::Compound(entry)) = entries.get_mut(slot) else {
        return;
    };
    entry.insert(
        MODULE_RR_COUNTER.into(),
        Tag::Int(i32::try_from(next).unwrap_or(i32::MAX)),
    );
}

/// Save the XP an XP Vacuum has buffered beside its module entry
/// (`MODULE_XP_BUFFER`), as the round-robin cursors are saved.
fn set_xp_buffer_in_save(nbt: &mut Compound, slot: usize, xp: u32) {
    let Some(Tag::List(entries)) = nbt.get_mut(&KEY_MODULES.into()) else {
        return;
    };
    let Some(Tag::Compound(entry)) = entries.get_mut(slot) else {
        return;
    };
    entry.insert(
        MODULE_XP_BUFFER.into(),
        Tag::Int(i32::try_from(xp).unwrap_or(i32::MAX)),
    );
}

/// One Creative Module operation: mint the saved filter stack at the module's
/// cursor into the router's buffer (`CompiledCreativeModule.execute`).
///
/// The module works on the router's own buffer, so it never reads its direction
/// or a selected target (`CreativeModule.isDirectional()` is false). Upstream
/// offers each raw stack `withCount(getItemsPerTick(router))` and stops at the
/// first one `insertBuffer` takes anything of; the cursor it keeps advances past
/// that entry, so a drained buffer alternates between the saved stacks. The
/// returned cursor is written into the module's saved entry by the tick.
fn creative_operation(
    host: &mut dyn ServerHost,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> (bool, Option<usize>) {
    if module.filter.is_empty() {
        return (false, None);
    }
    // Resolve the candidate items and their stack limits first: the closure the
    // pure layer gets must not hold the host across the buffer's own borrow.
    let mut keys = BTreeMap::new();
    for entry in module.filter.entries() {
        let Ok(id) = Identifier::parse(&entry.item) else {
            continue;
        };
        let Some(key) = host.item_key(&id) else {
            continue;
        };
        let max = host.max_stack_size(key).unwrap_or(64);
        keys.insert(entry.item.clone(), (key, max));
    }
    let held = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned();
    let held_saved = held.as_ref().map(|stack| saved_stack(&*host, stack));
    let Some(pick) = pick_creative(
        module.filter.entries(),
        module.creative_next(),
        items,
        held_saved.as_ref(),
        |item| keys.get(item).map_or(64, |(_, max)| *max),
    ) else {
        return (false, None);
    };
    let Some((key, _)) = keys.get(&pick.item) else {
        return (false, None);
    };
    let (mut put, count) = match held {
        Some(stack) => {
            let count = stack.count().saturating_add(pick.count);
            (stack, count)
        }
        None => {
            let count = pick.count;
            match ItemStack::new(*key, count) {
                Some(fresh) => (fresh, count),
                None => return (false, None),
            }
        }
    };
    if put.set_count(count).is_err() {
        return (false, None);
    }
    write_buffer(entity, Some(put));
    (true, Some(pick.next))
}

/// One void operation: destroy the buffered items the filter accepts, leaving the
/// module's saved regulation amount behind (`CompiledVoidModule.execute`).
///
/// The module works on the router's own buffer, so it never reads its direction or
/// a selected target — upstream's `VoidModule.isDirectional()` is false. `items` is
/// `CompiledModule.getItemsPerTick`, which a Stack Augment can raise.
fn void_from_buffer(
    host: &mut dyn ServerHost,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> bool {
    let Some(stack) = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned()
    else {
        return false;
    };
    // The buffer test carries every inspection subject, item capabilities
    // included: the void is where the in-game leg proves them.
    let buffer = saved_stack_with_caps(host, &stack);
    let Some(to_void) = pick_void(
        Some(&buffer),
        &module.filter,
        items,
        module.regulation_amount(),
    ) else {
        return false;
    };
    match buffer_after_send(&buffer, to_void) {
        Some(after) => {
            let mut left = stack;
            if left.set_count(after.count).is_err() {
                return false;
            }
            write_buffer(entity, Some(left));
        }
        None => write_buffer(entity, None),
    }
    true
}

/// One thrown stack's geometry: the direction it is thrown through (where it
/// spawns) and the velocity it leaves with. A dropper's velocity is zero; a
/// flinger's is [`fling_velocity`].
#[derive(Debug, Clone, Copy)]
struct Throw {
    face: Face,
    velocity: [f64; 3],
}

/// One Dropper operation: throw the filtered buffer stack into the block the
/// module's direction names (`CompiledDropperModule.execute`).
///
/// The count is the Void Module's rule (`pick_drop`), so the module's saved
/// regulation amount is the buffer's floor. The stack is spawned just inside the
/// adjacent block with the throw's velocity — a dropper's is zero, a flinger's is
/// [`fling_velocity`] (`setupItemVelocity`, the one thing the subclass changes) —
/// and with the module's pickup delay (`item.setPickUpDelay`: ten ticks per
/// Pickup Delay Augment, zero without one, which the Flinger inherits). The items
/// leave the buffer only once the drop exists in the world, as upstream
/// `peekBuffer`s and then `extractBuffer`s.
fn drop_from_buffer(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    throw: Throw,
) -> bool {
    let Some(stack) = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned()
    else {
        return false;
    };
    let buffer = saved_stack(&*host, &stack);
    let Some(to_drop) = pick_drop(
        Some(&buffer),
        &module.filter,
        items,
        module.regulation_amount(),
    ) else {
        return false;
    };
    let mut dropped = stack.clone();
    if dropped.set_count(to_drop).is_err() {
        return false;
    }
    let [x, y, z] = drop_point(pos, throw.face);
    // `LevelRef::spawn_item_with_motion` is the pin's handle for upstream's
    // `new ItemEntity(level, x, y, z, stack)` + `addFreshEntity`: the one public
    // route from a tick to a dropped item. A refused spawn (an unknown item, a
    // level not in place) is no operation and the buffer keeps its stack.
    if level
        .spawn_item_with_motion(
            &mut *host,
            x,
            y,
            z,
            dropped,
            throw.velocity,
            module.pickup_delay(),
        )
        .ok()
        .flatten()
        .is_none()
    {
        return false;
    }
    match buffer_after_send(&buffer, to_drop) {
        Some(after) => {
            let mut left = stack;
            if left.set_count(after.count).is_err() {
                return false;
            }
            write_buffer(entity, Some(left));
        }
        None => write_buffer(entity, None),
    }
    true
}

/// One Placer operation: put **one** buffered item back into the world as a block
/// (`CompiledPlacerModule.execute` + `BlockUtil.tryPlaceAsBlock`).
///
/// The rules are [`pick_place`]'s — one item, the filter's test, the buffer's
/// regulation floor — and the world half is upstream's: only an item with a block
/// form can be placed (`toPlace.getItem() instanceof BlockItem`), only into a
/// state that is replaceable (`canBeReplaced(BlockPlaceContext)`), and the item
/// leaves the buffer only once the write reports the block changed. This port has
/// no fake player to run the item's `useOn` with, so the block goes in at its
/// default state (`LevelRef::set_block`, `NEIGHBORS | CLIENTS` — vanilla's
/// `UPDATE_ALL`): stone and dirt are exact, while a block whose placement
/// orientation comes from the click (stairs, slabs, logs) is placed unrotated.
fn place_from_buffer(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
) -> bool {
    let Some(stack) = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned()
    else {
        return false;
    };
    let buffer = saved_stack(&*host, &stack);
    let Some(count) = pick_place(Some(&buffer), &module.filter, module.regulation_amount()) else {
        return false;
    };
    // `BlockUtil.tryPlaceAsBlock`: the item's block form, the destination's
    // replaceability, and a write that reports the change. Each refusal is no
    // operation at all — the buffer keeps its stack, as upstream's `return false`
    // does before `extractBuffer`.
    let Ok(id) = Identifier::parse(&buffer.item) else {
        return false;
    };
    let Some(item) = host.item_key(&id) else {
        return false;
    };
    let Some(block) = host.item_block(item) else {
        return false;
    };
    let Some(state) = host.block_state_default(block) else {
        return false;
    };
    let Some(current) = level.block_state(&*host, target) else {
        return false;
    };
    if host.block_states().replaceable(current) != Some(true) {
        return false;
    }
    let flags = BlockUpdateFlags::NEIGHBORS | BlockUpdateFlags::CLIENTS;
    if !matches!(level.set_block(&mut *host, target, state, flags), Ok(true)) {
        return false;
    }
    match buffer_after_send(&buffer, count) {
        Some(after) => {
            let mut left = stack;
            if left.set_count(after.count).is_err() {
                return false;
            }
            write_buffer(entity, Some(left));
        }
        None => write_buffer(entity, None),
    }
    true
}

/// One Activator operation (`CompiledActivatorModule`, default settings
/// ITEM_OR_BLOCK/LEVEL): the buffer stack goes into a fake player's main
/// hand just outside the router's face, is used on the first solid block
/// along the direction within reach (`useItemOn`, then `useItem` in the air
/// when nothing took it — upstream's `a || b`), and the hand stack after
/// the use becomes the buffer again; anything else the use put in the fake's
/// inventory is dropped in front of the router (`dropExtraItems`).
///
/// The pin's callable surface is `ServerHost::fake_player` +
/// `player_perform_action_scoped` (a survival actor holding only the given
/// stack, its body restored afterwards, the remaining stacks handed back) —
/// the same path a player's packet takes, reach and protection included.
/// The gate is [`activator_accepts`] plus the jar's `activator_blacklist`
/// tag; the aim is [`activator_target`] over "the block there is not air"
/// (upstream's shape test, approximated by the block-id airs). The entity
/// action types (use-on-entity, attack) are not run by this slice.
fn activator_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    face: Face,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
) -> bool {
    let Some(range) = module.current_range() else {
        return false;
    };
    let held = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned();
    let buffer_stack = held.as_ref().map(|stack| saved_stack(&*host, stack));
    let buffer_item = held.as_ref().map(|stack| stack.item().id(&*host));
    let blacklisted = buffer_item.as_deref().is_some_and(|item| {
        host.registry_entry(ITEM_REGISTRY, item)
            .and_then(|entry| host.registry_entry_in_tag(&entry, ACTIVATOR_BLACKLIST_TAG))
            .unwrap_or(false)
    });
    if !activator_accepts(&module.filter, buffer_stack.as_ref(), blacklisted) {
        return false;
    }
    // Upstream skips a position whose `getShape` is empty before clipping
    // (`shape.isEmpty()`), which is what lets its ray pass through water and
    // lava: their outline shape is empty although they are not air. An
    // `!air` test treats a placed water block as a hit instead, so the empty
    // bucket that placed it aims at the water and picks it back up: the
    // buffer alternates bucket <-> water bucket and no water settles
    // (run 49765437411 AH, where water also flowed into the neighbouring
    // rigs' measured positions).
    let solid = |target: Pos| -> bool {
        let Some(state) = level.block_state(&*host, target) else {
            return false;
        };
        level
            .block_shape(&*host, state, target, BlockShapeKind::Outline)
            .is_some_and(|boxes| !boxes.is_empty())
    };
    let hit_pos = activator_target(pos, face, range, &solid);
    let Some(fake) = host.fake_player(level, ACTIVATOR_UUID, ACTIVATOR_ACTOR) else {
        return false;
    };
    let normal = crate::runtime::face_normal(face);
    // Eye at the aim's own height (the block centre, as the pin's level-use
    // actor uses), not a standing 1.62: at 1.62 a horizontal ray passes over
    // a same-level target block (its top is at +1.0), so the air use misses
    // it entirely (run 49716001693 AH: snowballs threw, the bucket did not).
    let eye = [
        f64::from(pos[0]) + 0.5 + f64::from(normal[0]) * 0.501,
        f64::from(pos[1]) + 0.5 + f64::from(normal[1]) * 0.501,
        f64::from(pos[2]) + 0.5 + f64::from(normal[2]) * 0.501,
    ];
    // Vanilla yaw looks along `-z` at 0: the yaw for look direction
    // `normal` is `atan2(-dx, dz)` (the native level-use actor's formula,
    // with the clicked face's normal pointing back at the actor).
    let yaw = f64::from(-normal[0])
        .atan2(f64::from(normal[2]))
        .to_degrees() as f32;
    let pitch = match normal[1] {
        1 => -90.0,
        -1 => 90.0,
        _ => 0.0,
    };
    let setup =
        |stack: &Option<ItemStack>| PlayerActionSetup::new(stack.clone(), eye, yaw, pitch, false);
    let first = match hit_pos {
        Some(target) => {
            let clicked = [-normal[0], -normal[1], -normal[2]];
            let point = [
                f64::from(target[0]) + 0.5 + f64::from(clicked[0]) * 0.5,
                f64::from(target[1]) + 0.5 + f64::from(clicked[1]) * 0.5,
                f64::from(target[2]) + 0.5 + f64::from(clicked[2]) * 0.5,
            ];
            PlayerAction::UseOn {
                hand: Hand::Main,
                pos: target,
                hit: BlockHit::new(point, clicked, false),
            }
        }
        None => PlayerAction::UseItem { hand: Hand::Main },
    };
    let was_use_on = hit_pos.is_some();
    let mut result = fake.perform_action_scoped(&mut *host, first, setup(&held));
    if was_use_on
        && !matches!(
            &result,
            Ok(outcome) if outcome.outcome == ActionOutcome::Consumed
        )
    {
        // `useItemOn` passed or refused: upstream falls through to the
        // air use (`fakePlayer.gameMode.useItem`).
        result = fake.perform_action_scoped(
            &mut *host,
            PlayerAction::UseItem { hand: Hand::Main },
            setup(&held),
        );
    }
    fake.remove_fake(&mut *host);
    let Ok(outcome) = result else {
        return false;
    };
    if outcome.outcome != ActionOutcome::Consumed {
        return false;
    }
    // Anything the use left in the fake's other slots goes back into the
    // world in front of the router, as upstream's `dropExtraItems` does.
    let [dx, dy, dz] = drop_point(pos, face);
    for extra in outcome.other {
        let _ = level.spawn_item_with_motion(&mut *host, dx, dy, dz, extra, [0.0, 0.0, 0.0], 0);
    }
    write_buffer(entity, outcome.held);
    true
}

/// `BlockUtil.tryBreakBlock`'s harvest-level limit ("respect the harvest level of
/// the pickaxe used to craft them"), which is enabled by default upstream: the
/// block's `incorrect_for_<tier>_tool` tag refuses a tool below its tier. The
/// tier comes from [`tool_tier`], with upstream's stone fallback for a non-tool.
fn tool_refuses_block(host: &dyn Host, pickaxe: &str, block_id: &str) -> bool {
    let tier = tool_tier(pickaxe);
    let Some(entry) = host.registry_entry("minecraft:block", block_id) else {
        return false;
    };
    host.registry_entry_in_tag(&entry, &format!("minecraft:incorrect_for_{tier}_tool"))
        .unwrap_or(false)
}

/// One Breaker operation: break the block its direction names with the module's
/// saved pickaxe and route the loot into the router's buffer.
///
/// Upstream's `CompiledBreakerModule.execute` checks the inbound regulation floor
/// and calls `BlockUtil.tryBreakBlock`; that helper prepares the drops with the
/// pickaxe, applies `MatchType` and the filter, and only then destroys the block.
/// At this pin `LevelRef::block_drops` is the prospective `Block.getDrops` (no
/// break, no event) and `LevelRef::destroy_block` is the level loot path. The
/// collected stacks go into the one-slot buffer, merging with its own item; a
/// stack the buffer cannot hold is popped back into the level.
fn break_from_buffer(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
) -> bool {
    // `isRegulationOK(router, true)`: an amount above the buffer count is
    // required, so a buffer already at the amount does nothing.
    let held = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned();
    let buffer_count = held.as_ref().map_or(0, ItemStack::count);
    if !break_allowed(buffer_count, module.regulation_amount()) {
        return false;
    }
    // The pickaxe is the module's saved slot (`IPickaxeUser`), defaulting to a
    // stone one. A non-tool in that slot is still a valid tool stack — the loot
    // table simply yields no drops for a block that needs a pickaxe.
    let Ok(id) = Identifier::parse(&module.breaker().pickaxe) else {
        return false;
    };
    let Some(item) = host.item_key(&id) else {
        return false;
    };
    let Some(tool) = ItemStack::new(item, 1) else {
        return false;
    };
    let Some(block) = level.block(&*host, target) else {
        return false;
    };
    // Upstream's harvest-level limit: a stone-tier fallback (a stick) may not
    // break a block tagged `incorrect_for_stone_tool`, while an iron pickaxe may.
    if tool_refuses_block(&*host, &module.breaker().pickaxe, &block.id(&*host)) {
        return false;
    }
    // In `MatchType::BLOCK` mode the filter tests the block, not its drops.
    let block_item = host.block_item(block).map(|item| item.id(&*host));
    // The prospective drops decide whether the break happens at all, exactly as
    // `BlockUtil.tryBreakBlock` does with `Block.getDrops`.
    let Ok(Some(prospective)) = level.block_drops(&mut *host, target, Some(&tool), None) else {
        return false;
    };
    let drops: Vec<Stack> = prospective
        .iter()
        .map(|stack| saved_stack(&*host, stack))
        .collect();
    if break_decision(
        &drops,
        &module.filter,
        module.breaker().match_type,
        block_item.as_deref().unwrap_or(""),
    )
    .is_none()
    {
        return false;
    }
    // The level loot path, with `collect`: the returned stacks are ours to put
    // in the buffer instead of spawning as item entities on the ground.
    let Ok(Some(collected)) = level.destroy_block(&mut *host, target, true, Some(&tool), true)
    else {
        return false;
    };
    let mut current = held;
    for stack in collected {
        let resource = saved_stack(&*host, &stack);
        let take = match module.breaker().match_type {
            MatchType::ByItem => module.filter.accepts(&resource.item),
            MatchType::ByBlock => true,
        };
        if !take {
            continue;
        }
        match current.take() {
            None => current = Some(stack),
            Some(mut held_stack) => {
                if saved_stack(&*host, &held_stack).same_resource(&resource) {
                    let _ = held_stack.set_count(held_stack.count() + stack.count());
                    current = Some(held_stack);
                } else {
                    let _ = level.pop_resource(&mut *host, target, stack);
                    current = Some(held_stack);
                }
            }
        }
    }
    write_buffer(entity, current);
    true
}

/// `pos` moved `n` blocks through `face` (`relative(dir, n)`). `n` is non-negative
/// for an extruder arm: `distance + 1` on extend, `distance` on retract.
fn step_by(pos: Pos, face: Face, n: i32) -> Pos {
    let mut out = pos;
    for _ in 0..n {
        out = step(out, face);
    }
    out
}

/// The strongest signal reaching the router, as `getRedstonePower` reads it.
/// Upstream walks the six faces with `getSignal(pos.relative(facing), facing)` and
/// skips a face the arm is currently extended into, so a block the arm placed
/// cannot lock the router on. `LevelRef::signal` is that getter at the pin. Both
/// the extruders and every module's redstone gate read this one number
/// (`calculateIncomingRedstonePower`).
fn router_power(host: &dyn Host, level: LevelRef, pos: Pos, extension: &[i32; FACE_COUNT]) -> i32 {
    let mut power = 0;
    for (face, &distance) in extension.iter().enumerate() {
        if distance > 0 {
            continue;
        }
        let p = level
            .signal(host, step(pos, face), Direction::ALL[face])
            .unwrap_or(0);
        if p >= 15 {
            return 15;
        }
        power = power.max(p);
    }
    power
}

/// `world.isEmptyBlock(breakPos) || oldBlock instanceof LiquidBlock`: a gap in
/// the extended line (or a liquid in it) still retracts the arm, just without a
/// block break. The ids cover 26.3's air variants and the two liquids.
fn extruder_retract_gap(id: &str) -> bool {
    id == "minecraft:air"
        || id.ends_with("_air")
        || id == "minecraft:water"
        || id == "minecraft:lava"
}

/// The one arm's mutable state for an operation: how far it is out, the
/// signal the router reads and the module's saved redstone mode.
struct ExtruderState<'a> {
    distance: &'a mut i32,
    power: i32,
    behaviour: RedstoneBehaviour,
}

/// `CompiledExtruderModule1.tryPushEntities`: after an Extruder places a block,
/// every entity whose box intersects that cell is shoved along the arm's facing
/// at `BASE_PUSH_STRENGTH + PUSH_PER_AUGMENT per Pushing Augment`.
///
/// The pin exposes the entity query (`level.entities_in`) and the velocity
/// write (`entity_set_velocity`). Upstream's other per-tick hints - clearing the
/// collision flags, `setOnGround(false)` and `setJumping(true)` for a living
/// entity - have no setters at the pin, and neither does its
/// `getPistonPushReaction() != IGNORE` filter have a read, so every entity in
/// the cell is pushed and the engine recomputes the rest (a deviation recorded
/// in `notes.md`).
fn push_entities(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target: Pos,
    face: Face,
    module: &Module,
) {
    let [x, y, z] = target;
    let min = [f64::from(x), f64::from(y), f64::from(z)];
    let max = [min[0] + 1.0, min[1] + 1.0, min[2] + 1.0];
    let Some(entities) = level.entities_in(&*host, min, max) else {
        return;
    };
    let velocity = push_velocity(face, module.pushing_augments());
    for entity in entities {
        let _ = entity.set_velocity(&mut *host, velocity);
    }
}

/// One Extruder Mk1 operation: `CompiledExtruderModule1.execute`.
///
/// Unlike the brief's "pass-through", the artefact is a piston-like arm with a
/// persistent distance per face. Powered (`shouldExtend`, default ALWAYS) it puts
/// one buffered block at `distance + 1` and grows; unpowered it breaks the block
/// at `distance` with the module's pickaxe and shrinks. Both halves reuse the
/// Placer's and Breaker's proven operations; only the target position and the
/// distance bookkeeping are the extruder's own.
fn extruder1_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    face: Face,
    state: &mut ExtruderState<'_>,
) -> bool {
    let range = module.current_range().unwrap_or(EXTRUDER1_BASE_RANGE);
    if extruder_should_extend(state.power, state.behaviour) {
        if *state.distance >= range {
            return false;
        }
        let target = step_by(pos, face, extruder_place_offset(*state.distance));
        if !place_from_buffer(host, level, target, module, entity) {
            return false;
        }
        *state.distance += 1;
        push_entities(host, level, target, face, module);
        true
    } else {
        if *state.distance <= 0 {
            return false;
        }
        let target = step_by(pos, face, extruder_break_offset(*state.distance));
        if let Some(block) = level.block(&*host, target)
            && extruder_retract_gap(&block.id(&*host))
        {
            *state.distance -= 1;
            return false;
        }
        if !break_from_buffer(host, level, target, module, entity) {
            return false;
        }
        *state.distance -= 1;
        true
    }
}

/// `CompiledExtruderModule2.okToBreak`: what an unpowered Mk2 arm may take
/// back — air (already gone), its own template frame, or a liquid. Anything
/// else stays, and the distance still shrinks (upstream decrements before
/// asking).
fn extruder2_ok_to_break(id: &str) -> bool {
    extruder_retract_gap(id) || id == TEMPLATE_FRAME
}

/// Write the camouflage onto a just-placed template frame
/// (`TemplateFrameBlockEntity.setCamouflage` + `setExtendedMimic(mimic)`):
/// upstream saves the template block's default state as a blockstate tag
/// under `CamouflageName`, and the Mimic Augment's flag under `Mimic`. The
/// orientation adjustment upstream makes (AXIS/FACING of the camouflage) is
/// the Placer's default-state deviation: the tag names the default state.
///
/// A mimicked frame changes what its cell answers (light, redstone, blast
/// resistance), so the write also re-checks the cell's light and, as upstream
/// does for a redstone emitter, updates its neighbours.
fn camouflage_frame(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target: Pos,
    block_id: &str,
    mimic: bool,
) {
    let Some(entity) = host.block_entity(level, target) else {
        return;
    };
    let mut camouflage = Compound::new();
    camouflage.insert(CAMO_NAME.into(), Tag::String(block_id.into()));
    let mut patch = Compound::new();
    patch.insert(FRAME_CAMOUFLAGE.into(), Tag::Compound(camouflage));
    patch.insert(FRAME_MIMIC.into(), Tag::Byte(if mimic { 1 } else { 0 }));
    if entity.merge_data(host, patch).unwrap_or(false) && mimic {
        let _ = level.check_light(&mut *host, target);
        if let Some(state) = level.block_state(&*host, target) {
            let _ = level.update_neighbors(&mut *host, target, state, NeighbourUpdate::Neighbours);
        }
    }
}

/// One Extruder Mk2 operation: `CompiledExtruderModule2.execute`.
///
/// The Mk1's arm (power, distance per face, range) with the template buffer
/// in the router buffer's place: powered, the next template entry goes out
/// as a camouflaged template frame — a non-block item is a spacer that only
/// lengthens the arm — and unpowered the distance shrinks whatever stands
/// at its end, removing the block only when it is one of the arm's own
/// frames (or already air or a liquid). The buffer, the filter and any
/// container are never touched: that is the module's whole point.
fn extruder2_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    face: Face,
    state: &mut ExtruderState<'_>,
) -> bool {
    let range = module.current_range().unwrap_or(EXTRUDER2_BASE_RANGE);
    let template = extruder2_template(module.template(), range);
    let flags = BlockUpdateFlags::NEIGHBORS | BlockUpdateFlags::CLIENTS;
    if extruder_should_extend(state.power, state.behaviour) {
        let Some(item_id) = template.get(usize::try_from(*state.distance).unwrap_or(usize::MAX))
        else {
            return false;
        };
        // The entry's block form, if it has one: a non-block item (or an id
        // this game does not know) is a spacer — the arm steps over it.
        let block_id = (|| {
            let id = Identifier::parse(item_id).ok()?;
            let item = host.item_key(&id)?;
            let block = host.item_block(item)?;
            Some(block.id(&*host))
        })();
        let Some(block_id) = block_id else {
            *state.distance += 1;
            return false;
        };
        let Some(frame) = host.block_key(TEMPLATE_FRAME) else {
            return false;
        };
        let Some(frame_state) = host.block_state_default(frame) else {
            return false;
        };
        let target = step_by(pos, face, extruder_place_offset(*state.distance));
        let Some(current) = level.block_state(&*host, target) else {
            return false;
        };
        if host.block_states().replaceable(current) != Some(true) {
            return false;
        }
        if !matches!(
            level.set_block(&mut *host, target, frame_state, flags),
            Ok(true)
        ) {
            return false;
        }
        camouflage_frame(host, level, target, &block_id, module.mimics());
        *state.distance += 1;
        push_entities(host, level, target, face, module);
        true
    } else {
        if *state.distance <= 0 {
            return false;
        }
        let target = step_by(pos, face, extruder_break_offset(*state.distance));
        *state.distance -= 1;
        let Some(block) = level.block(&*host, target) else {
            return false;
        };
        let id = block.id(&*host);
        if !extruder2_ok_to_break(&id) {
            return false;
        }
        if id == TEMPLATE_FRAME {
            let Some(air_state) = host
                .block_key("minecraft:air")
                .and_then(|block| host.block_state_default(block))
            else {
                return false;
            };
            if !matches!(
                level.set_block(&mut *host, target, air_state, flags),
                Ok(true)
            ) {
                return false;
            }
        }
        true
    }
}

/// Put a stack in the buffer slot, growing the list when the entity has none.
fn write_buffer(entity: &mut mod_api::ModBlockEntityView<'_>, stack: Option<ItemStack>) {
    if entity.items.len() == BUFFER_SLOT {
        entity.items.resize(BUFFER_SLOT + 1, None);
    }
    entity.items[BUFFER_SLOT] = stack;
}

/// One Vacuum Module operation: fill the router's buffer from the dropped items
/// in the box the module sweeps (`CompiledVacuumModule.handleItemMode`).
///
/// The module works on the **world**, not on a neighbour: `dir=none` sweeps a box
/// `range` blocks in every direction around the router's own block ("operates in
/// all directions by default"), a direction sweeps a box centred `range + 1`
/// blocks out, so a directed vacuum collects in front of it only. Every dropped
/// item in that box whose pickup delay is spent (or is ignored by the module's
/// Fast Pickup Augment), that is the buffer's own resource (or any item while the
/// buffer is empty) and that passes the filter is fair game, one operation taking
/// `items` of them in the order the world lists them.
///
/// **The buffer is read first, and an operation with no room reads no entities at
/// all.** Review (NikitaMGrimm, 2026-11-23) found the earlier version resolving
/// and saving every nearby drop before asking whether the buffer had room; the
/// pin's SDK resolves a dropped item by searching the level's list, so a full
/// buffer beside a crowded pile burned a server tick. [`VacuumOp`] now answers
/// whether there is anything to do before `entities_in` is called, hands out one
/// candidate at a time while the pickup budget lasts, and stops after
/// [`VACUUM_CANDIDATE_LIMIT`] inspections.
///
/// The writes are the tick's: the buffer is the block entity's own data, and the
/// ground stacks go through `ItemEntityRef::set_stack` / `EntityRef::discard`,
/// which the SDK stages with the tick's snapshot — so a rejected tick puts an item
/// back on the ground instead of losing it. Nothing is taken when the operation
/// moved nothing.
fn vacuum_from_ground(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    facing: Facing,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
) -> bool {
    let Some(range) = module.current_range() else {
        return false;
    };
    // The buffer is the block entity's own data (no world lookup), and its room is
    // the operation's first question: a full buffer, one at the module's amount,
    // or one holding an item its filter refuses has nothing to collect, so the
    // level is never queried.
    let held = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned();
    let buffer = held.as_ref().map(|stack| saved_stack(&*host, stack));
    // Only a non-empty buffer's own item can be collected, so its max stack is the
    // one that decides `isBufferFull` — a registry read, not a world search.
    let held_max = held
        .as_ref()
        .map(|stack| host.max_stack_size(stack.item()).unwrap_or(64))
        .unwrap_or(0);
    let Some(mut op) = VacuumOp::start(
        buffer.as_ref(),
        &module.filter,
        module.regulation_amount(),
        items,
        held_max,
        if module.fast_pickup() {
            PickupDelayRule::Ignore
        } else {
            PickupDelayRule::Enforce
        },
    ) else {
        return false;
    };
    let centre = vacuum_centre(pos, module.direction.resolve(facing), range);
    let (min, max) = vacuum_box(centre, range);
    // The ticking level is the one in place, so its entity list resolves (a parked
    // level's does not, which is why this is a tick and not a scheduled task).
    let Some(seen) = level.entities_in(&*host, min, max) else {
        return false;
    };
    // Resolve a candidate only when the operation asks for its index: the pickup
    // budget and the inspection cap both end this loop, not the list's length.
    let mut first_taken = None;
    while let Some(index) = op.next_candidate(seen.len()) {
        let entity_ref = seen[index];
        let Some(item) = host.item_entity(entity_ref) else {
            continue;
        };
        let Some(stack) = item.stack(&*host) else {
            continue;
        };
        let delayed = item.pickup_delay(&*host).is_some_and(|delay| delay > 0);
        let dropped = Dropped {
            stack: saved_stack(&*host, &stack),
            delayed,
        };
        let item_max = host.max_stack_size(stack.item()).unwrap_or(64);
        let Some(taken) = op.offer(index, &dropped, &module.filter, item_max) else {
            continue;
        };
        // The ground first: a stack that ran out leaves the world, one that kept
        // items is written back short, and a refused write is no operation (the
        // buffer is not credited for an item the world did not give up).
        let left = dropped.stack.count.saturating_sub(taken);
        if left == 0 {
            if !entity_ref.discard(&mut *host) {
                return false;
            }
        } else {
            let mut shorter = stack.clone();
            if shorter.set_count(left).is_err() {
                return false;
            }
            if !item
                .set_stack(&mut *host, shorter)
                .is_ok_and(|written| written)
            {
                return false;
            }
        }
        if first_taken.is_none() {
            first_taken = Some(stack);
        }
    }
    let plan = op.finish();
    if !plan.worked() {
        return false;
    }
    let Some(after) = plan.buffer else {
        return false;
    };
    // The buffer keeps the stack object it already held (its components travel with
    // it); when it was empty, the item it now holds is the one that was taken.
    let Some(mut kept) = held.or(first_taken) else {
        return false;
    };
    if kept.set_count(after.count).is_err() {
        return false;
    }
    write_buffer(entity, Some(kept));
    true
}

/// One XP Vacuum operation: a Vacuum Module carrying an XP Vacuum Augment
/// absorbs **experience orbs** instead of items and turns their points into
/// Bottles o' Enchanting (`CompiledVacuumModule.handleXpMode`).
///
/// The orbs come from the pin's own experience query
/// (`LevelRef::experience_orbs`), which is the box the module sweeps and
/// reports each orb's `value` and merged `count` - no item-entity search is
/// made. A taken orb leaves the world (`EntityRef::discard`) or loses the
/// counts taken (`set_experience_orb`). The buffer and the saved XP remainder
/// are the block entity's own data; the remainder rides back to the caller so
/// the tick saves it beside the module (upstream keeps it in the compiled
/// module and loses it on recompile).
#[expect(
    clippy::too_many_arguments,
    reason = "the operation's eight facts travel together from the tick, as the vacuum's do"
)]
fn xp_vacuum_from_ground(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    facing: Facing,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    dimension: &str,
) -> (bool, Option<u32>) {
    use crate::runtime::{EXPERIENCE_BOTTLE, XP_PER_BOTTLE, XpOrb, XpVacuumOp};
    let Some(range) = module.current_range() else {
        return (false, None);
    };
    let Ok(bottle_id) = Identifier::parse(EXPERIENCE_BOTTLE) else {
        return (false, None);
    };
    let Some(bottle) = host.item_key(&bottle_id) else {
        return (false, None);
    };
    let held = entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .cloned();
    let buffer = held.as_ref().map(|stack| saved_stack(&*host, stack));
    // `spaceForXp` is measured against the stack the buffer holds (the bottle)
    // or the collected form's own limit when it is empty.
    let held_max = held.as_ref().map_or_else(
        || host.max_stack_size(bottle).unwrap_or(64),
        |stack| host.max_stack_size(stack.item()).unwrap_or(64),
    );
    let buffered = module.xp_buffer();
    let started = XpVacuumOp::start(buffer.as_ref(), items, buffered, XP_PER_BOTTLE, held_max);
    let Some(mut op) = started else {
        return (false, None);
    };
    let centre = vacuum_centre(pos, module.direction.resolve(facing), range);
    let (min, max) = vacuum_box(centre, range);
    let orbs = host.experience_orbs(dimension, min, max);
    // `(entity id, counts it stands for, counts taken)` per orb the op takes.
    let mut removed: Vec<(u32, u32, u32)> = Vec::new();
    for (index, orb) in orbs.iter().enumerate() {
        let candidate = XpOrb {
            value: orb.value,
            count: orb.count,
        };
        if let Some(taken) = op.offer(index, &candidate) {
            removed.push((orb.id, orb.count, taken));
        }
    }
    let plan = op.finish();
    // The buffer first, as upstream inserts it inside its orb loop: the
    // block entity's own stack is always writable, so this cannot half-apply.
    if let Some(after) = &plan.buffer {
        if let Some(mut stack) = held {
            if stack.set_count(after.count).is_err() {
                return (false, None);
            }
            write_buffer(entity, Some(stack));
        } else if let Some(stack) = ItemStack::new(bottle, after.count) {
            write_buffer(entity, Some(stack));
        } else {
            return (false, None);
        }
    }
    // What the buffer could not hold is dropped at the router, as upstream's
    // `InventoryUtils.dropItems` does.
    if plan.dropped > 0
        && let Some(stack) = ItemStack::new(bottle, plan.dropped)
    {
        let [x, y, z] = pos.map(|value| f64::from(value) + 0.5);
        let _ = level.spawn_item_with_motion(&mut *host, x, y, z, stack, [0.0; 3], 10);
    }
    for (id, count, taken) in removed {
        let Some(orb) = host.entity(id) else {
            continue;
        };
        if taken >= count {
            orb.discard(&mut *host);
        } else {
            host.set_experience_orb(dimension, id, None, Some(count - taken), None);
        }
    }
    let saved = (plan.buffered != buffered).then_some(plan.buffered);
    (plan.worked(), saved)
}

/// Mirror the router's `active` state: true while a module did work in the
/// latest operation, as upstream's `setActive(newActive)` does.
fn show_active(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, active: bool) {
    let want = if active { "true" } else { "false" };
    if level.block_property(&*host, pos, ACTIVE).as_deref() == Some(want) {
        return;
    }
    host.set_block_property_with(pos, ACTIVE, want, BlockUpdateFlags::CLIENTS.bits());
}

/// One Puller Mk2 operation: pull from the block the player selected.
///
/// `CompiledModule.isTargetValid` keeps a target only when it stands in the
/// router's own level and inside the module's reach (`distSqr <= range²`), so an
/// out-of-reach or cross-level target is no operation at all. An Mk2 with **no**
/// selected block does nothing: it never falls back to scanning its direction
/// (upstream `setupTargets` returns an empty list for an unselected targeted
/// module, and the router then skips it).
fn pull_target(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    entity: &mut mod_api::ModBlockEntityView<'_>,
    items: u32,
    dimension: &str,
) -> bool {
    let Some(target) = &module.target else {
        return false;
    };
    // The reach is the module's own (`getCurrentRange`), so its Range Augments
    // decide whether the selected block is in range at all.
    let Some(range) = module.current_range() else {
        return false;
    };
    if !target.same_world(dimension) || !in_range(pos, target.pos, range) {
        return false;
    }
    let side = Direction::ALL[target.face];
    pull(host, level, target.pos, side, module, entity, items)
}

/// One Energy Output operation (`CompiledEnergyOutputModule.execute`): offer
/// the neighbour in `face` a simulate-extract's worth — the stored charge
/// capped by the transfer rate — insert what it accepts through its energy
/// capability, and deduct exactly that from this router's store. No neighbour
/// handler, no charge moved, no energy created or lost.
fn energy_output_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    face: usize,
    store: &mut EnergyStore,
    upgrades: u32,
) -> bool {
    let offer = store.output_offer(upgrades);
    if offer == 0 {
        return false;
    }
    let Some(handler) = level.capability(
        host,
        &ENERGY,
        step(pos, face),
        Some(Direction::ALL[face].opposite()),
    ) else {
        return false;
    };
    let inserted = host
        .transaction(|host, tx| Ok::<u32, ()>(handler.insert(host, tx, offer)))
        .unwrap_or(0);
    if inserted == 0 {
        return false;
    }
    store.extract(upgrades, inserted);
    true
}

/// One Energy Distributor operation (`CompiledEnergyDistributorModule.execute`):
/// every selected receiver is offered the same share — the visible charge
/// divided once by the target count when pushing, or the room divided once
/// when pulling — capped again by each side's transfer rate, and only what a
/// target accepts (or gives) moves. The compiled class reads only the
/// settings' direction, so no distribution strategy is applied and the module
/// filter is not tested, as upstream does not test it. Targets outside the
/// module's reach (or in another level) are not offered anything
/// (`CompiledModule.isTargetValid`), and with none left the share is not
/// computed at all.
fn energy_distributor_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    store: &mut EnergyStore,
    upgrades: u32,
    dimension: &str,
) -> bool {
    let Some(range) = module.current_range() else {
        return false;
    };
    let valid: Vec<&Target> = module
        .targets()
        .iter()
        .filter(|target| target.same_world(dimension) && in_range(pos, target.pos, range))
        .collect();
    if valid.is_empty() {
        return false;
    }
    let mut worked = false;
    if module.distributor().pulling {
        let share = store.distributor_pull_offer(upgrades, valid.len());
        if share == 0 {
            return false;
        }
        for target in &valid {
            // What this buffer would receive of the share (rate and room), so
            // nothing is extracted from a source that cannot be taken in.
            let receivable = {
                let mut sim = *store;
                sim.insert(upgrades, share)
            };
            if receivable == 0 {
                continue;
            }
            let Some(handler) =
                level.capability(host, &ENERGY, target.pos, Some(Direction::ALL[target.face]))
            else {
                continue;
            };
            let want = receivable.min(handler.amount(host));
            if want == 0 {
                continue;
            }
            let extracted = host
                .transaction(|host, tx| Ok::<u32, ()>(handler.extract(host, tx, want)))
                .unwrap_or(0);
            if extracted == 0 {
                continue;
            }
            worked |= store.insert(upgrades, extracted) > 0;
        }
    } else {
        let share = store.distributor_send_offer(upgrades, valid.len());
        if share == 0 {
            return false;
        }
        for target in &valid {
            let to_extract = store.simulate_extract(upgrades, share);
            if to_extract == 0 {
                continue;
            }
            let Some(handler) =
                level.capability(host, &ENERGY, target.pos, Some(Direction::ALL[target.face]))
            else {
                continue;
            };
            let inserted = host
                .transaction(|host, tx| Ok::<u32, ()>(handler.insert(host, tx, to_extract)))
                .unwrap_or(0);
            if inserted > 0 {
                store.extract(upgrades, inserted);
                worked = true;
            }
        }
    }
    worked
}

/// One Fluid Module Mk2 operation (`CompiledFluidModule.execute` at its one
/// selected block): the Mk1's move at the block the player selected, reached
/// through the face they clicked (`ModuleTarget`), inside the module's reach
/// (`CompiledModule.isTargetValid`: same world, `distSqr <= range²` at the
/// current 12–24 range). With no selected block it does nothing — upstream's
/// `getTarget()` is null and the module is skipped; it never falls back to
/// the block beside the router.
#[expect(
    clippy::too_many_arguments,
    reason = "the operation's eight facts travel together from the tick, as the readout's do"
)]
fn fluid_target_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    module: &Module,
    tank: &mut FluidStore,
    fluid_upgrades: u32,
    rate: u32,
    dimension: &str,
) -> bool {
    let Some(target) = &module.target else {
        return false;
    };
    let Some(range) = module.current_range() else {
        return false;
    };
    if !target.same_world(dimension) || !in_range(pos, target.pos, range) {
        return false;
    }
    fluid_operation(
        host,
        level,
        target.pos,
        target.face,
        module,
        tank,
        fluid_upgrades,
        rate,
    )
}

/// One Fluid Module operation (`CompiledFluidModule.execute` against a
/// fluid handler): pull into the tank (`to_router`, the default)
/// or push the tank out (`from_router`), at most the module cap against the
/// router's rate allowance for this operation, at `target_pos` reached
/// through `target_face` (the Mk1 passes the adjacent block and the face
/// toward the router; the Mk2 passes its selected block and clicked face).
/// The filter tests the fluid
/// id (upstream's `FluidMatcher` tests the contained fluid; this port's
/// filter lists ids, so a whitelist naming the fluid id is its stand-in).
/// A target with no fluid handler goes to [`fluid_world_operation`], as
/// upstream interacts with the fluid block in the world there.
#[expect(
    clippy::too_many_arguments,
    reason = "the operation's eight facts travel together from the tick, as the readout's do"
)]
fn fluid_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target_pos: Pos,
    target_face: usize,
    module: &Module,
    tank: &mut FluidStore,
    fluid_upgrades: u32,
    rate: u32,
) -> bool {
    let settings = module.fluid_settings();
    let Some(handler) =
        level.capability(host, &FLUIDS, target_pos, Some(Direction::ALL[target_face]))
    else {
        // No fluid handler there: upstream interacts with the fluid block itself.
        return fluid_world_operation(host, level, target_pos, module, tank);
    };
    // `doTransfer`'s regulation gate, before any move: the handler here is
    // the pull's SOURCE and the push's DESTINATION, the one upstream measures.
    let regulation = module.regulation_amount();
    if regulation > 0 {
        let measure = fluid_measure(host, &handler, settings.regulate_absolute);
        if !regulation_allows(regulation, measure, settings.to_router) {
            return false;
        }
    }
    let offer = tank.transfer_offer(fluid_upgrades, rate, settings.max_transfer_setting);
    if offer == 0 {
        return false;
    }
    if settings.to_router {
        for index in 0..handler.size(host) {
            let Some(resource) = handler.resource(host, index) else {
                continue;
            };
            let Some(id) = fluid_id_of(&*host, &resource) else {
                continue;
            };
            if !module.filter.accepts(&id) {
                continue;
            }
            let want = offer.min(tank.room(&id)).min(handler.amount(host, index));
            if want == 0 {
                continue;
            }
            let extracted = host
                .transaction(|host, tx| {
                    Ok::<u32, ()>(handler.extract(host, tx, index, &resource, want))
                })
                .unwrap_or(0);
            if extracted == 0 {
                continue;
            }
            return tank.insert(&id, extracted) > 0;
        }
        false
    } else {
        if tank.is_empty() || !module.filter.accepts(tank.fluid()) {
            return false;
        }
        let id = tank.fluid().to_string();
        let Some(key) = host.fluid_key(&id) else {
            return false;
        };
        let resource = FluidResource::of(&FluidStack::new(key, 1));
        let want = offer.min(tank.amount());
        let inserted = host
            .transaction(|host, tx| Ok::<u32, ()>(handler.insert_any(host, tx, &resource, want)))
            .unwrap_or(0);
        if inserted == 0 {
            return false;
        }
        tank.extract(inserted);
        true
    }
}

/// The measure a Regulator Augment compares in `handler`
/// (`CompiledFluidModule.checkFluidInTank`): the summed amounts, and for the
/// default percentage mode the summed capacities of the tanks that hold
/// something. Upstream sums every tank's capacity, empty ones included; the
/// pin asks a capacity per resource, so an empty tank contributes none
/// (recorded as a deviation - a handler whose empty tanks carry capacity
/// would read a smaller percentage here).
fn fluid_measure(
    host: &mut dyn ServerHost,
    handler: &Capability<dyn ResourceHandler<FluidResource>>,
    absolute: bool,
) -> u32 {
    let mut total = 0u32;
    let mut capacity = 0u32;
    for index in 0..handler.size(host) {
        total = total.saturating_add(handler.amount(host, index));
        if !absolute && let Some(resource) = handler.resource(host, index) {
            capacity = capacity.saturating_add(handler.capacity(host, index, &resource));
        }
    }
    regulated_measure(total, capacity, absolute)
}

/// One Fluid Module operation at a target with no fluid handler
/// (`CompiledFluidModule.execute`'s world branch): the source fluid block there
/// goes into the tank as a bucket (`tryPickupFluid`), or the tank's bucket goes
/// back into the world (`tryPourOutFluid`). The pin's `LevelRef::pickup_fluid`
/// and `place_fluid` are the bucket's own `BucketPickup.pickupBlock` and
/// `BucketItem.emptyContents`, each kept by one transaction, so a refused write
/// leaves the world as it was. The rules are [`world_pickup`]/[`world_pour`]'s;
/// the world decides whether a block can be taken or replaced.
fn fluid_world_operation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    target_pos: Pos,
    module: &Module,
    tank: &mut FluidStore,
) -> bool {
    use crate::runtime::{BUCKET_VOLUME_MB, world_pickup, world_pour};
    if module.fluid_settings().to_router {
        let Some(fluid) = level.fluid_state(&*host, target_pos) else {
            return false;
        };
        if fluid.is_empty() {
            return false;
        }
        let fluid_id = fluid.fluid.id(&*host);
        let source = fluid.is_source();
        let taken = world_pickup(Some((fluid_id.as_str(), source)), tank, &module.filter);
        if taken.is_none() {
            return false;
        }
        let picked = host.transaction(|host, tx| {
            let Some(stack) = level.pickup_fluid(host, target_pos, None, tx) else {
                return Err(());
            };
            let Some(key) = stack.key() else {
                return Err(());
            };
            let id = key.id(&*host);
            if tank.insert(&id, stack.amount) == 0 {
                return Err(());
            }
            Ok(())
        });
        picked.is_ok()
    } else {
        let Some(id) = world_pour(tank, &module.filter) else {
            return false;
        };
        // `tryPourOutFluid`'s first check: without `forceEmpty` the target must
        // be air or already hold fluid; the pin's bucket `place_fluid` below
        // still decides what the world accepts, and the tank only drains when
        // it placed (upstream drains it unconditionally - a fixed defect).
        let target_is_air = level
            .block(&*host, target_pos)
            .is_some_and(|block| is_air(&*host, block));
        let target_holds_fluid = level
            .fluid_state(&*host, target_pos)
            .is_some_and(|fluid| !fluid.is_empty());
        if !world_pour_target(
            module.fluid_settings().force_empty,
            target_is_air,
            target_holds_fluid,
        ) {
            return false;
        }
        let Some(key) = host.fluid_key(&id) else {
            return false;
        };
        let placed = host.transaction(|host, tx| {
            Ok::<bool, ()>(level.place_fluid(host, target_pos, key, None, false, tx))
        });
        if !placed.unwrap_or(false) {
            return false;
        }
        tank.extract(BUCKET_VOLUME_MB);
        true
    }
}

/// Resolve every Tag Filter entry's tag list to the member item ids the game's
/// merged tags hold, before a module runs. `Tags::items` is the read; an
/// unknown tag or an unparsable id contributes no members (upstream's
/// `TagMatcher` then simply never matches it).
fn resolve_tag_filters(host: &dyn Host, modules: &mut [Module]) {
    let tags = host.tags();
    for module in modules {
        for entry in module.filter.entries_mut() {
            let Some(smart) = entry.smart_filter_mut() else {
                continue;
            };
            let Some(names) = smart.tag_names() else {
                continue;
            };
            let mut members = Vec::new();
            for name in names {
                let Ok(id) = Identifier::parse(name) else {
                    continue;
                };
                let Some(tag) = tags.key(&id) else {
                    continue;
                };
                let Some(items) = tags.items(tag) else {
                    continue;
                };
                members.extend(items.into_iter().map(|item| item.id(host)));
            }
            smart.set_tag_members(members);
        }
    }
}

/// One server tick of one router: on the router's own operation tick, run every
/// installed module in slot order.
fn run_tick(host: &mut dyn ServerHost, event: &mut BlockEntityTickEvent<'_>) {
    let pos = event.pos;
    let Some(level) = level_in_place(&*host) else {
        return;
    };
    if event.entity.items.len() == BUFFER_SLOT {
        event.entity.items.resize(BUFFER_SLOT + 1, None);
    }
    let upgrades = read_upgrades(&event.entity.nbt);
    let rate = tick_rate(upgrades.speed());
    let Some(game_time) = level.game_time(&*host) else {
        return;
    };
    let game_time = u64::try_from(game_time).unwrap_or(0);
    if !is_operation_tick(game_time, phase_of(pos, rate), rate) {
        return;
    }
    let mut modules = read_modules(&event.entity.nbt);
    // A Tag Filter matches through the game's tag service (`TagMatcher`:
    // `tagList.stream().anyMatch(stack::is)`), which is a host read: resolve
    // each tag entry to its member item ids before any module runs, so the
    // pure matcher stays pure.
    resolve_tag_filters(&*host, &mut modules);
    // The router's FE store for this cycle, normalized against the capacity
    // its Energy Upgrades give it and written back below: every energy module
    // in the cycle spends from the same numbers, in slot order.
    let mut energy = read_energy_store(&event.entity.nbt).normalized(upgrades.energy());
    // The fluid tank for this cycle, kept normalized and written back below
    // with the FE store: every fluid module in the cycle works the same tank.
    let mut fluid_tank = read_fluid_store(&event.entity.nbt);
    let mut extension = read_extension(&event.entity.nbt);
    // The router's incoming signal this operation (`getRedstonePower`), and the
    // rising edge a PULSE module runs on: `powered = pulsed || power > 0` and
    // the edge measured against the previous operation's power
    // (`ModularRouterBlockEntity.java:407`, `:707`). Upstream detects the edge
    // from `neighborChanged`; this port has only the operation tick, so it
    // samples there and a pulse shorter than one interval is missed.
    let signal = router_power(&*host, level, pos, &extension);
    let last_power = i32::try_from(count(&event.entity.nbt, KEY_LAST_POWER)).unwrap_or(0);
    let pulsed = signal > 0 && signal > last_power;
    let powered = pulsed || signal > 0;
    // The power this operation read is the next edge's baseline (upstream's
    // transient `lastPower`). It is saved before the router's own gate, so a
    // held signal cannot re-read as an edge on every operation.
    if signal != last_power {
        event
            .entity
            .nbt
            .insert(KEY_LAST_POWER.into(), Tag::Int(signal));
    }
    // The router's own redstone mode gates the whole operation before any
    // module runs (`executeModules`: `redstoneBehaviour.shouldRun(powered,
    // pulsed)`), separate from each module's saved mode. Upstream's gated path
    // still clears the active state and leaves the detector emission alone;
    // nothing else of the tick runs, and no store can have changed.
    let router_mode = read_router_redstone(&event.entity.nbt);
    if !router_should_run(router_mode, signal, last_power) {
        show_active(host, level, pos, false);
        return;
    }
    let facing = facing_at(&*host, level, pos);
    let router_items = items_per_operation(upgrades.stack());
    let dimension = level.dimension().id(&*host).unwrap_or_default();
    let mut worked = false;
    // What the installed Detector Modules emit this cycle, filled in slot
    // order as each one runs (`CompiledDetectorModule.execute` reads the
    // buffer as it stands at its own slot).
    let mut emissions = [None; FACE_COUNT];
    let mut can_emit = false;
    // Distributor round-robin cursors chosen this cycle, saved after the loop.
    let mut dist_updates: Vec<(usize, usize)> = Vec::new();
    // Creative Module round-robin cursors chosen this cycle, saved after the loop.
    let mut creative_updates: Vec<(usize, usize)> = Vec::new();
    // Filter Round Robin cursors advanced this cycle, saved after the loop.
    let mut rr_updates: Vec<(usize, usize)> = Vec::new();
    // XP Vacuum remainders left by this cycle, saved beside their modules.
    let mut xp_updates: Vec<(usize, u32)> = Vec::new();
    for (slot_index, module) in modules.iter().enumerate() {
        // `CompiledModule.checkRedstone` gates every module: a saved mode the
        // router's signal does not satisfy skips it whole (no operation, no
        // round-robin advance). The Extruders are exempt inside the method.
        if !module.check_redstone(powered, pulsed) {
            continue;
        }
        // A module's Stack Augments override the router's count
        // (`CompiledModule.getItemsPerTick`); without one the router's is used.
        let items = module.items_per_operation(router_items);
        let ran = match &module.kind {
            // A targeted module acts on its selected block, wherever its direction
            // points (upstream's `isDirectional` is false for it).
            ModuleKind::PullerMk2 => pull_target(
                host,
                level,
                pos,
                module,
                &mut event.entity,
                items,
                &dimension,
            ),
            // A targeted sender inserts into the block the player selected, wherever
            // its direction points (`isDirectional` is false for it too).
            ModuleKind::SenderMk2 => send_target(
                host,
                level,
                pos,
                module,
                &mut event.entity,
                items,
                &dimension,
            ),
            // A distributor is a targeted sender/puller over its selected
            // list (`isDirectional` false like the Mk2s): the strategy picks
            // one target, and the cursor it chose is saved for the next cycle.
            ModuleKind::Distributor => {
                let (ran, next) = distributor_operation(
                    host,
                    level,
                    pos,
                    module,
                    &mut event.entity,
                    items,
                    &dimension,
                    game_time,
                );
                if let Some(next) = next {
                    dist_updates.push((slot_index, next));
                }
                ran
            }
            // A fluid Mk2 is the Mk1 at its one selected block
            // (`ITargetedModule`, so its direction names nothing): the same
            // saved tank and offer, at up to twelve blocks.
            ModuleKind::FluidMk2 => fluid_target_operation(
                host,
                level,
                pos,
                module,
                &mut fluid_tank,
                upgrades.fluid(),
                u32::try_from(rate).unwrap_or(u32::MAX),
                &dimension,
            ),
            // An energy distributor pushes/pulls FE over its selected blocks
            // (`ITargetedModule`, so its direction names nothing), splitting
            // one share over every valid target from the cycle's FE store.
            ModuleKind::EnergyDistributor => energy_distributor_operation(
                host,
                level,
                pos,
                module,
                &mut energy,
                upgrades.energy(),
                &dimension,
            ),
            // A void module acts on the router's own buffer wherever it is told to
            // point (`isDirectional` is false upstream), so the direction is not
            // resolved and no neighbour is read.
            ModuleKind::Void => void_from_buffer(&mut *host, module, &mut event.entity, items),
            // A player module works on its owner's inventory wherever the
            // owner stands (`isDirectional` is false upstream), so it runs
            // before any direction is resolved, like the void.
            ModuleKind::Player => player_operation(host, module, &mut event.entity, items),
            // A creative module mints its saved filter stacks into the
            // router's own buffer (`isDirectional` false upstream), so it
            // runs before any direction is resolved too.
            ModuleKind::Creative => {
                let (ran, next) = creative_operation(host, module, &mut event.entity, items);
                if let Some(next) = next {
                    creative_updates.push((slot_index, next));
                }
                ran
            }
            // A vacuum sweeps the dropped items in a box around the router; with no
            // direction that box is centred on the router itself, so it runs before
            // the direction is resolved (`isOmniDirectional`, and its own
            // `setupTargets` never returns an empty list).
            ModuleKind::Vacuum => {
                if module.xp_vacuum() {
                    let (ran, xp_next) = xp_vacuum_from_ground(
                        host,
                        level,
                        pos,
                        facing,
                        module,
                        &mut event.entity,
                        items,
                        &dimension,
                    );
                    if let Some(next) = xp_next {
                        xp_updates.push((slot_index, next));
                    }
                    ran
                } else {
                    vacuum_from_ground(host, level, pos, facing, module, &mut event.entity, items)
                }
            }
            // A detector reads the buffer as it stands at its slot and emits
            // from the router block; like the vacuum it is omni-directional
            // (`isOmniDirectional`, and `dir=none` fills every face), so it
            // runs before the direction is resolved. Installing one is also
            // what lets the block emit at all (`canEmit`, upstream's
            // `onCompiled`).
            ModuleKind::Detector => {
                can_emit = true;
                let buffer = buffer_stack(&*host, &event.entity);
                let mine =
                    detector_emissions(std::slice::from_ref(module), buffer.as_ref(), facing);
                let ran = mine.iter().any(Option::is_some);
                for (face, out) in emissions.iter_mut().zip(mine) {
                    if out.is_some() {
                        *face = out;
                    }
                }
                ran
            }
            // A module this port does not implement: its operation belongs to the
            // mod that owns it. This port keeps it installed and leaves it alone.
            ModuleKind::Registered(_) => false,
            _ => {
                let Some(face) = module.direction.resolve(facing) else {
                    continue;
                };
                match &module.kind {
                    ModuleKind::PullerMk1 => pull(
                        host,
                        level,
                        step(pos, face),
                        Direction::ALL[face].opposite(),
                        module,
                        &mut event.entity,
                        items,
                    ),
                    ModuleKind::SenderMk1 => {
                        send(host, level, pos, face, module, &mut event.entity, items)
                    }
                    // A dropper throws its buffer into the block its direction
                    // names, so unlike a void it has no target without one; a
                    // flinger is the same throw with the module's own velocity.
                    ModuleKind::Dropper => drop_from_buffer(
                        host,
                        level,
                        pos,
                        module,
                        &mut event.entity,
                        items,
                        Throw {
                            face,
                            velocity: [0.0, 0.0, 0.0],
                        },
                    ),
                    ModuleKind::Flinger => {
                        let fling = module.flinger();
                        drop_from_buffer(
                            host,
                            level,
                            pos,
                            module,
                            &mut event.entity,
                            items,
                            Throw {
                                face,
                                velocity: fling_velocity(
                                    face,
                                    facing,
                                    fling.yaw,
                                    fling.pitch,
                                    fling.speed,
                                ),
                            },
                        )
                    }
                    // A placer takes the adjacent block its direction names and
                    // writes one buffered item into it as a block.
                    ModuleKind::Placer => {
                        place_from_buffer(host, level, step(pos, face), module, &mut event.entity)
                    }
                    // An activator uses its buffer stack as a player would
                    // on the first solid block its direction names within
                    // reach (or in the air); with no direction it has no aim.
                    ModuleKind::Activator => {
                        activator_operation(host, level, pos, face, module, &mut event.entity)
                    }
                    // An energy output pushes FE into the adjacent block its
                    // direction names (`CompiledEnergyOutputModule`); with no
                    // direction it has no target, like every directional module.
                    ModuleKind::EnergyOutput => energy_output_operation(
                        host,
                        level,
                        pos,
                        face,
                        &mut energy,
                        upgrades.energy(),
                    ),
                    // A fluid module moves fluid between the adjacent block
                    // its direction names and the router's tank
                    // (`CompiledFluidModule`); with no direction it has no
                    // target, like every directional module.
                    ModuleKind::Fluid => fluid_operation(
                        host,
                        level,
                        step(pos, face),
                        opposite_face(face),
                        module,
                        &mut fluid_tank,
                        upgrades.fluid(),
                        u32::try_from(rate).unwrap_or(u32::MAX),
                    ),
                    // A breaker acts on the block its direction names, with its
                    // saved pickaxe; a `dir=none` module has no target and skips.
                    ModuleKind::Breaker => {
                        break_from_buffer(host, level, step(pos, face), module, &mut event.entity)
                    }
                    // The Mk1 extruder is the breaker + placer pair joined by a
                    // distance: powered it places one further out, unpowered it
                    // breaks the last one it placed. Its distance is per face.
                    ModuleKind::Extruder1 => extruder1_operation(
                        host,
                        level,
                        pos,
                        module,
                        &mut event.entity,
                        face,
                        &mut ExtruderState {
                            distance: &mut extension[face],
                            power: signal,
                            behaviour: module.redstone(),
                        },
                    ),
                    // The Mk2 extruder is the same arm fed from its ghost
                    // template instead of the buffer: powered it puts out a
                    // camouflaged frame per entry, unpowered it takes its
                    // frames back. Its distance is per face, as the Mk1's.
                    ModuleKind::Extruder2 => extruder2_operation(
                        host,
                        level,
                        pos,
                        module,
                        face,
                        &mut ExtruderState {
                            distance: &mut extension[face],
                            power: signal,
                            behaviour: module.redstone(),
                        },
                    ),
                    _ => false,
                }
            }
        };
        worked |= ran;
        // `Filter.cycleRoundRobin` runs on a successful operation only
        // (`ModularRouterBlockEntity.java:452-457`): the next entry is saved
        // into the module's entry, and a failed operation leaves it where it is.
        if ran && let Some(next) = module.filter.next_round_robin() {
            rr_updates.push((slot_index, next));
        }
    }
    // The arm lengths are part of the router's save (upstream's extension data):
    // write them back whatever happened this tick, so an extended bridge survives
    // a relaunch and a withdrawn one leaves no stale distance behind.
    write_extension(&mut event.entity.nbt, &extension);
    // The FE store rides back with the rest of the save, normalized: a
    // neighbour's fill since the last operation tick is re-read next cycle,
    // and a full tick where nothing moved still stows any excess.
    write_energy_store(&mut event.entity.nbt, &energy);
    // The tank rides back with the rest of the save, as the FE store does.
    write_fluid_store(&mut event.entity.nbt, &fluid_tank);
    // The distributors' round-robin cursors ride in their saved entries.
    for (slot, next) in dist_updates {
        set_dist_next_in_save(&mut event.entity.nbt, slot, next);
    }
    // The creative modules' cursors ride in theirs the same way.
    for (slot, next) in creative_updates {
        set_creative_next_in_save(&mut event.entity.nbt, slot, next);
    }
    // The filter round robin cursors ride in theirs too.
    for (slot, next) in rr_updates {
        set_rr_counter_in_save(&mut event.entity.nbt, slot, next);
    }
    // The XP Vacuum remainders ride beside their modules the same way.
    for (slot, xp) in xp_updates {
        set_xp_buffer_in_save(&mut event.entity.nbt, slot, xp);
    }
    publish_detector(host, level, pos, &dimension, emissions, can_emit);
    show_active(host, level, pos, worked);
}

/// The buffer's stack as the pure layer reads it (`Slot`'s saved shape), or
/// `None` for an empty buffer slot.
fn buffer_stack(host: &dyn Host, entity: &mod_api::ModBlockEntityView<'_>) -> Option<Stack> {
    entity
        .items
        .get(BUFFER_SLOT)
        .and_then(Option::as_ref)
        .map(|stack| saved_stack(host, stack))
}

/// Show this cycle's detector emission: cache it for `block_signal`, mirror
/// `can_emit` into the block state (what `is_signal_source` answers), and
/// when the answer changed tell the neighbours to read it again — upstream's
/// `handleRedstoneEmission`, which updates this block's neighbours and, for a
/// strong face, the block beyond the one it powers.
fn publish_detector(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    dimension: &str,
    emissions: [Option<Emission>; FACE_COUNT],
    can_emit: bool,
) {
    let key = (dimension.to_string(), pos);
    let changed_faces: Vec<Face> = {
        let mut cache = detector_out()
            .lock()
            .expect("the detector emission cache is never held across a panic");
        let previous = cache.get(&key).copied().unwrap_or([None; FACE_COUNT]);
        let changed: Vec<Face> = (0..FACE_COUNT)
            .filter(|&face| previous[face] != emissions[face])
            .collect();
        if emissions.iter().all(Option::is_none) {
            cache.remove(&key);
        } else {
            cache.insert(key, emissions);
        }
        changed
    };
    let want = if can_emit { "true" } else { "false" };
    if level.block_property(&*host, pos, CAN_EMIT).as_deref() != Some(want) {
        host.set_block_property_with(pos, CAN_EMIT, want, BlockUpdateFlags::CLIENTS.bits());
    }
    if changed_faces.is_empty() {
        return;
    }
    let Some(state) = level.block_state(&*host, pos) else {
        return;
    };
    let _ = level.update_neighbors(&mut *host, pos, state, NeighbourUpdate::Neighbours);
    // A strong emission also powers the block past the one it touches, so
    // that block re-reads its strong neighbour too.
    for face in changed_faces {
        if emissions[face].is_some_and(|out| out.strong) {
            let beyond = step(pos, face);
            if let Some(state) = level.block_state(&*host, beyond) {
                let _ =
                    level.update_neighbors(&mut *host, beyond, state, NeighbourUpdate::Neighbours);
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Installing and configuring modules (upstream's router GUI)
// ---------------------------------------------------------------------------

/// The player's own level, where a click or a command acts.
fn acting_level(host: &dyn ServerHost) -> Option<LevelRef> {
    let player = host.players().acting_player()?;
    player.level(host)
}

/// Whether the router stands at `pos`.
fn is_router(host: &dyn Host, level: LevelRef, pos: Pos) -> bool {
    host.block_key(ROUTER)
        .is_some_and(|router| level.block(host, pos) == Some(router))
}

/// A player right-clicking a block: with a targeted module in hand and sneak held
/// it selects that block as the module's target (upstream's
/// `TargetedModuleAdapter.useOn`); with a module or an upgrade in hand on a router
/// it is installed (upstream's GUI insert, which this slice replaces with a click);
/// otherwise nothing here claims the click.
pub(crate) fn right_click(host: HostSide<'_>, event: &mut RightClickBlockEvent<'_>) -> Flow {
    if event.cancelled || event.click.hand != Hand::Main {
        return Flow::Continue;
    }
    let click = event.click;
    let Some(held) = click.stack else {
        return Flow::Continue;
    };
    let HostSide::Server(host) = host else {
        return Flow::Continue;
    };
    let Some(level) = acting_level(&*host) else {
        return Flow::Continue;
    };
    let item = held.item().id(&*host);
    // Sneak + right-click a container with a targeted module: the block becomes the
    // module's target, on the item, as upstream stores it in `MODULE_TARGET_LIST`.
    let sneaking = host
        .player(click.player)
        .and_then(|player| player.is_secondary_use_active(&*host))
        .unwrap_or(false);
    if ModuleKind::of(&item).is_targeted()
        && sneaking
        && let Some(target) = select_any_target(&item, host, level, click.pos, click.hit.face)
    {
        // A distributor toggles the block in its list (sneak-click again to
        // remove it, up to eight); an Mk2 simply selects its one target.
        let written = if matches!(
            ModuleKind::of(&item),
            ModuleKind::Distributor | ModuleKind::EnergyDistributor
        ) {
            let mut list = item_targets(held);
            if list.contains(&target) {
                list.retain(|held_target| held_target != &target);
            } else if list.len() < DISTRIBUTOR_MAX_TARGETS {
                list.push(target.clone());
            } else {
                if let Some(player) = host.player(click.player) {
                    tell(
                        host,
                        player,
                        &format!(
                            "Modular Router: the distributor already targets {DISTRIBUTOR_MAX_TARGETS} inventories"
                        ),
                    );
                }
                return Flow::Cancel;
            }
            with_item_targets(held, &list)
        } else {
            with_item_target(held, &target)
        };
        let Some(written) = written else {
            return Flow::Continue;
        };
        let Some(player) = host.player(click.player) else {
            return Flow::Continue;
        };
        let Some(slot) = held_slot(&*host, player) else {
            return Flow::Continue;
        };
        if player
            .set_inventory_slot(host, slot, Some(written))
            .is_err()
        {
            return Flow::Continue;
        }
        if matches!(
            ModuleKind::of(&item),
            ModuleKind::Distributor | ModuleKind::EnergyDistributor
        ) {
            tell(
                host,
                player,
                "Modular Router: distributor targets updated (sneak-click a selected inventory again to remove it)",
            );
        } else {
            tell(
                host,
                player,
                &format!(
                    "Modular Router: target set: block at {} in {}",
                    target.at_text(),
                    target.dimension
                ),
            );
        }
        // The click is the module's, not the chest's: upstream's adapter answers
        // SUCCESS, so the container does not open.
        return Flow::Cancel;
    }
    if !is_router(&*host, level, click.pos) {
        return Flow::Continue;
    }
    if registered_module(&*host, &item) {
        return if install_from_hand(host, level, click.pos, held, click.player) {
            Flow::Cancel
        } else {
            Flow::Continue
        };
    }
    // An augment is inserted into a *module* (upstream's module screen has the
    // four slots, and it only accepts augments while one module is held): the
    // click stand-in is sneak + right-click on the router, which takes the first
    // module in slot order that accepts it. A plain click is not claimed.
    if registered_augment(&*host, &item) {
        if !sneaking {
            return Flow::Continue;
        }
        return if install_augment_from_hand(host, level, click.pos, &item, click.player) {
            Flow::Cancel
        } else {
            Flow::Continue
        };
    }
    if !registered_upgrade(&*host, &item) {
        return Flow::Continue;
    }
    let kind = UpgradeKind::of(&item);
    if !kind.is_known() {
        // The tag names an upgrade whose behaviour is another mod's: say so
        // rather than count it as one of the two formulas this port runs.
        if let Some(player) = host.player(click.player) {
            tell(
                host,
                player,
                &format!("Modular Router: {item} is an upgrade this build does not install"),
            );
        }
        return Flow::Continue;
    }
    if install_upgrade_from_hand(host, level, click.pos, &kind, click.player) {
        Flow::Cancel
    } else {
        Flow::Continue
    }
}

/// The target a click selects, when the clicked block holds an inventory:
/// `ITargetedModule.isValidTarget` asks `InventoryUtils.getInventory`, and the
/// clicked face is the side the container is reached through (`ModuleTarget`).
fn select_target(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    normal: [i32; 3],
) -> Option<Target> {
    let face = face_of_normal(normal)?;
    handler_facing(host, level, pos, Some(Direction::ALL[face]))?;
    let dimension = level.dimension().id(&*host)?;
    Some(Target::new(pos, face, &dimension))
}

/// The target a sneak-click selects for `item`: the Energy Distributor's
/// valid target holds an energy capability through the clicked face
/// (`EnergyDistributorModule.isValidTarget`) and the Fluid Mk2's a fluid
/// capability through the clicked face (upstream's `FluidModule2.isValidTarget`
/// is merely "not an empty block", which also admits the world-fluid blocks
/// this port's stated gap does not serve — the narrower fluid test is the
/// deviation recorded with slice 26), where every other targeted module's
/// holds an inventory (`ITargetedModule.isValidTarget` default).
fn select_any_target(
    item: &str,
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    normal: [i32; 3],
) -> Option<Target> {
    if matches!(ModuleKind::of(item), ModuleKind::EnergyDistributor) {
        let face = face_of_normal(normal)?;
        level.capability(host, &ENERGY, pos, Some(Direction::ALL[face]))?;
        let dimension = level.dimension().id(&*host)?;
        return Some(Target::new(pos, face, &dimension));
    }
    if matches!(ModuleKind::of(item), ModuleKind::FluidMk2) {
        let face = face_of_normal(normal)?;
        level.capability(host, &FLUIDS, pos, Some(Direction::ALL[face]))?;
        let dimension = level.dimension().id(&*host)?;
        return Some(Target::new(pos, face, &dimension));
    }
    select_target(host, level, pos, normal)
}

/// Whether `item` is a module: one this port runs, or one the [`MODULE_TAG`] item
/// tag lists. The tag is the registry — the jar ships it, and a data pack (or the
/// same game's content) adds a module item to it — so this port keeps no id list
/// of its own to fall behind anyone else's mod.
fn registered_module(host: &dyn Host, item: &str) -> bool {
    if ModuleKind::of(item).is_known() {
        return true;
    }
    if Identifier::parse(item).is_err() {
        return false;
    }
    let Some(entry) = host.registry_entry(ITEM_REGISTRY, item) else {
        return false;
    };
    host.registry_entry_in_tag(&entry, MODULE_TAG)
        .unwrap_or(false)
}

/// Whether `item` is an upgrade: one this port runs, or one the [`UPGRADE_TAG`]
/// item tag lists. As for modules, the tag is the registry — the jar ships it, and
/// a data pack adds to it — so this port keeps no id list of its own.
fn registered_upgrade(host: &dyn Host, item: &str) -> bool {
    if UpgradeKind::of(item).is_known() {
        return true;
    }
    if Identifier::parse(item).is_err() {
        return false;
    }
    let Some(entry) = host.registry_entry(ITEM_REGISTRY, item) else {
        return false;
    };
    host.registry_entry_in_tag(&entry, UPGRADE_TAG)
        .unwrap_or(false)
}

/// Whether `item` is a module augment: one this port runs, or one the
/// [`AUGMENT_TAG`] item tag lists. As for modules and upgrades, the tag is the
/// registry: an add-on's augment is carried and stays inert.
fn registered_augment(host: &dyn Host, item: &str) -> bool {
    if AugmentKind::of(item).is_known() {
        return true;
    }
    if Identifier::parse(item).is_err() {
        return false;
    }
    let Some(entry) = host.registry_entry(ITEM_REGISTRY, item) else {
        return false;
    };
    host.registry_entry_in_tag(&entry, AUGMENT_TAG)
        .unwrap_or(false)
}

/// Install the held augment into the first module that accepts it, as dropping it
/// onto one of a module's four augment slots in the module screen does upstream.
/// False (and the item stays in the hand) when no module takes it.
fn install_augment_from_hand(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    item: &str,
    player: u128,
) -> bool {
    let kind = AugmentKind::of(item);
    let mut installed: Option<(usize, u32, usize)> = None;
    let applied = edit_router(host, level, pos, |nbt| {
        let mut modules = read_modules(nbt);
        for (slot, module) in modules.iter_mut().enumerate() {
            if module.augment_limit(&kind) == 0 || !module.add_augment(kind.clone()) {
                continue;
            }
            installed = Some((
                slot,
                module.augments().count(&kind),
                module.augments().used(),
            ));
            break;
        }
        if installed.is_none() {
            return false;
        }
        write_modules(nbt, &modules);
        true
    });
    let Some(player) = host.player(player) else {
        return applied;
    };
    if !applied {
        tell(
            host,
            player,
            &format!(
                "Modular Router: no module here takes a {} augment",
                kind.name()
            ),
        );
        return false;
    }
    // Creative players keep their item, as upstream's module screen does not take it.
    consume_one(host, player);
    if let Some((slot, count, used)) = installed {
        tell(
            host,
            player,
            &format!(
                "Modular Router: installed {} into module {slot} ({count} augment(s), {used} of {AUGMENT_SLOTS} slots used)",
                kind.item()
            ),
        );
    }
    true
}

/// Install the held module into the router's first free slot, as dragging it
/// into the router GUI does upstream (the GUI is this slice's gap). A registered
/// module is installed inert: its behaviour is its own mod's.
fn install_from_hand(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    stack: &ItemStack,
    player: u128,
) -> bool {
    let item = stack.item().id(&*host);
    if !registered_module(&*host, &item) {
        return false;
    }
    // A targeted module carries the block the player selected on the item; the
    // install moves it into the router's saved entry, which is the port's
    // stand-in for the ItemStack upstream keeps in the module slot.
    let selected = item_target(stack);
    let selected_list = item_targets(stack);
    let installed = edit_router(host, level, pos, |nbt| {
        let mut modules = read_modules(nbt);
        if modules.len() >= MODULE_SLOTS {
            return false;
        }
        let mut module = Module::new(ModuleKind::of(&item), Relative::None, Filter::any());
        // A player module's owner is bound at install to the installer:
        // upstream binds it by sneak-using the item, which this port has no
        // item-use path for, so the click that installs it is the binding.
        if matches!(module.kind, ModuleKind::Player) {
            module = module.with_player(PlayerSettings::DEFAULT, Some(player));
        }
        if let Some(target) = selected {
            module = module.with_target(target);
        }
        if !selected_list.is_empty() {
            module = module.with_targets(selected_list);
        }
        modules.push(module);
        write_modules(nbt, &modules);
        true
    });
    let Some(player) = host.player(player) else {
        return true;
    };
    if installed {
        // Creative players keep their item, as upstream's GUI insert does not take it.
        consume_one(host, player);
        tell(
            host,
            player,
            &format!(
                "Modular Router: installed {item} (set its direction with /modularrouters direction)"
            ),
        );
    } else {
        tell(
            host,
            player,
            &format!("Modular Router: all {MODULE_SLOTS} module slots are full"),
        );
    }
    installed
}

/// Take one of the held items (a creative player keeps them).
fn consume_one(host: &mut dyn ServerHost, player: PlayerRef) {
    if player.game_mode(host) == Some(GameMode::Creative) {
        return;
    }
    let Some((slot, stack)) = held(host, player) else {
        return;
    };
    match stack.shrink(1) {
        Some(rest) => {
            let _ = player.set_inventory_slot(host, slot, Some(rest));
        }
        None => {
            let _ = player.set_inventory_slot(host, slot, None);
        }
    }
}

/// The stack in the player's selected slot, with that slot.
fn held(host: &dyn ServerHost, player: PlayerRef) -> Option<(u32, ItemStack)> {
    let slot = held_slot(host, player)?;
    player
        .inventory_slots(host)?
        .into_iter()
        .find(|(at, _)| *at == slot)
        .map(|(_, stack)| (slot, stack))
}

/// The slot number the player has selected.
fn held_slot(host: &dyn ServerHost, player: PlayerRef) -> Option<u32> {
    u32::try_from(player.selected_slot(host)?).ok()
}

fn tell(host: &mut dyn ServerHost, player: PlayerRef, line: &str) {
    let _ = player.tell(host, Text::literal(line));
}

/// The router's message when no upgrade slot is free.
fn upgrade_slots_full() -> String {
    format!("Modular Router: all {UPGRADE_SLOTS} upgrade slots are full")
}

/// Install the held upgrade into the router's five slots, as dragging it into the
/// router GUI does upstream. False (and the item stays in the hand) when they are
/// full.
fn install_upgrade_from_hand(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    kind: &UpgradeKind,
    player: u128,
) -> bool {
    let mut used = 0;
    let installed = edit_router(host, level, pos, |nbt| {
        let mut upgrades = read_upgrades(nbt);
        if !upgrades.add(kind.clone()) {
            return false;
        }
        used = upgrades.used();
        write_upgrades(nbt, &upgrades);
        true
    });
    let Some(player) = host.player(player) else {
        return installed;
    };
    if installed {
        // Creative players keep their item, as upstream's GUI insert does not take it.
        consume_one(host, player);
        tell(
            host,
            player,
            &format!(
                "Modular Router: installed {} ({used} of {UPGRADE_SLOTS} upgrade slots used)",
                kind.item()
            ),
        );
    } else {
        let line = upgrade_slots_full();
        tell(host, player, &line);
    }
    installed
}

/// Add one upgrade through `/modularrouters upgrade` (a gamemaster tool, so it
/// costs no item), and say what the slots hold now.
fn add_upgrade(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, kind: &UpgradeKind) -> String {
    let mut used = 0;
    let added = edit_router(host, level, pos, |nbt| {
        let mut upgrades = read_upgrades(nbt);
        if !upgrades.add(kind.clone()) {
            return false;
        }
        used = upgrades.used();
        write_upgrades(nbt, &upgrades);
        true
    });
    if added {
        format!(
            "Modular Router: installed {} ({used} of {UPGRADE_SLOTS} upgrade slots used)",
            kind.item()
        )
    } else {
        upgrade_slots_full()
    }
}

/// Take one upgrade out through `/modularrouters upgrade` and hand it back, as
/// the router GUI does when an upgrade is pulled out of its slot.
fn remove_upgrade(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    kind: &UpgradeKind,
) -> String {
    let mut removed = false;
    edit_router(host, level, pos, |nbt| {
        let mut upgrades = read_upgrades(nbt);
        if !upgrades.remove_one(kind) {
            return false;
        }
        removed = true;
        write_upgrades(nbt, &upgrades);
        true
    });
    if !removed {
        return format!("Modular Router: no {} installed", kind.item());
    }
    if hand_back(host, kind.item()) {
        format!("Modular Router: removed {}", kind.item())
    } else {
        format!(
            "Modular Router: removed {} (the inventory refused it)",
            kind.item()
        )
    }
}

/// Give one `item` to the player running the command, as `/give` does.
fn hand_back(host: &mut dyn ServerHost, item: &str) -> bool {
    let Ok(id) = Identifier::parse(item) else {
        return false;
    };
    let Some(item) = host.item_key(&id) else {
        return false;
    };
    let Some(stack) = ItemStack::new(item, 1) else {
        return false;
    };
    let Some(player) = host.players().acting_player() else {
        return false;
    };
    player.give_stack(host, stack).is_ok()
}

/// Run `edit` on the router's saved compound at `pos`; false when no router is
/// there or the edit reported no change. Only the module list and the upgrade
/// slots are written, so anything else another mod (or a newer save) keeps beside
/// them stays as it is.
fn edit_router(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    edit: impl FnOnce(&mut Compound) -> bool,
) -> bool {
    // The write path merges a `Modules` list: it must only ever touch one of this
    // mod's own routers, never a foreign block entity that happens to sit there.
    if !is_router(&*host, level, pos) {
        return false;
    }
    let Some(entity) = host.block_entity(level, pos) else {
        return false;
    };
    let Some(mut data) = entity.data(&*host) else {
        return false;
    };
    if !edit(&mut data) {
        return false;
    }
    let mut patch = Compound::new();
    for key in [KEY_MODULES, KEY_UPGRADES, KEY_REDSTONE_MODE] {
        if let Some(value) = data.get(&key.into()) {
            patch.insert(key.into(), value.clone());
        }
    }
    entity.merge_data(host, patch).unwrap_or(false)
}

/// The module slot a command names, if one is installed there.
fn edit_module(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: usize,
    edit: impl FnOnce(&mut Module) -> bool,
) -> bool {
    edit_router(host, level, pos, |nbt| {
        let mut modules = read_modules(nbt);
        let Some(module) = modules.get_mut(slot) else {
            return false;
        };
        if !edit(module) {
            return false;
        }
        write_modules(nbt, &modules);
        true
    })
}

// ---------------------------------------------------------------------------
// The readout (upstream's router screen)
// ---------------------------------------------------------------------------

/// The router's state as chat lines: the summary, then one line per module.
#[expect(
    clippy::too_many_arguments,
    reason = "the readout's nine facts travel together from one save read; a struct would sprawl across every readout test"
)]
fn describe(
    pos: Pos,
    facing: Facing,
    active: bool,
    modules: &[Module],
    buffer: Option<&Stack>,
    speed: u32,
    stacks: u32,
    energy_stored: u32,
    energy_capacity: u32,
) -> Vec<String> {
    let router_items = items_per_operation(stacks);
    let mut lines = vec![format!(
        "Modular Router at {},{},{}: facing {}, active {active}, {} of {MODULE_SLOTS} module(s), buffer {}, {} item(s) every {} ticks, {speed} speed / {stacks} stack upgrade(s) of {UPGRADE_SLOTS}, energy {energy_stored}/{energy_capacity} FE",
        pos[0],
        pos[1],
        pos[2],
        facing.name(),
        modules.len(),
        buffer_text(buffer),
        router_items,
        tick_rate(speed)
    )];
    for (index, module) in modules.iter().enumerate() {
        lines.push(module_line(pos, index, module, facing, router_items));
    }
    lines
}

/// The buffer as the summary line names it.
fn buffer_text(buffer: Option<&Stack>) -> String {
    match buffer {
        Some(stack) => format!("{} x{}", stack.item, stack.count),
        None => "empty".to_string(),
    }
}

/// One module's line: what it is, where it points and what it takes.
fn module_line(
    pos: Pos,
    index: usize,
    module: &Module,
    facing: Facing,
    router_items: u32,
) -> String {
    let mode = if module.filter.whitelist() {
        "whitelist"
    } else {
        "blacklist"
    };
    let list = if module.filter.is_empty() {
        "none".to_string()
    } else {
        module
            .filter
            .entries()
            .iter()
            .map(|stack| match stack.smart_filter() {
                Some(smart) => format!(
                    "{}[{}]{}",
                    stack.item,
                    smart.entries().join(","),
                    if smart.match_all() { " match-all" } else { "" }
                ),
                None if stack.count == 1 => stack.item.clone(),
                None => format!("{} x{}", stack.item, stack.count),
            })
            .collect::<Vec<_>>()
            .join(",")
    };
    let target = match module.direction.resolve(facing) {
        Some(face) => FACE_NAMES[face],
        None => "none",
    };
    // A targeted module's block is the one the player selected, not the one its
    // direction names, so say where it is; a ranged module also says how far it
    // reaches now (`IRangedModule.getCurrentRange`) and what moved it there.
    let at = match &module.target {
        Some(target) => format!(" at={}", target.at_text()),
        None => String::new(),
    };
    let range = match module.current_range() {
        Some(range) => format!(" range={range}"),
        None => String::new(),
    };
    // A flinger's flight settings decide where its item goes, so the line names
    // them the way the module screen's three fields would.
    let fling = match module.kind {
        ModuleKind::Flinger => {
            let fling = module.flinger();
            format!(
                " fling=speed={} pitch={} yaw={}",
                fling.speed, fling.pitch, fling.yaw
            )
        }
        _ => String::new(),
    };
    // A breaker's pickaxe and match type are the module screen's two fields,
    // which this port replaces with commands; the readout is their stand-in.
    let breaker = match module.kind {
        ModuleKind::Breaker => {
            let settings = module.breaker();
            format!(
                " pickaxe={} match={}",
                settings.pickaxe,
                settings.match_type.name()
            )
        }
        ModuleKind::Extruder1 => format!(" pickaxe={}", module.breaker().pickaxe),
        _ => String::new(),
    };
    // A detector's level and strength are the module screen's two fields,
    // which this port replaces with a command; the readout is their stand-in.
    let detect = match module.kind {
        ModuleKind::Detector => {
            let settings = module.detector();
            format!(
                " detect={} {}",
                settings.level,
                if settings.strong { "strong" } else { "weak" }
            )
        }
        _ => String::new(),
    };
    // An Extruder Mk2's ghost-template buffer is the module screen's nine
    // slots, which this port replaces with a command; the readout names what
    // each filled slot holds, so a player can see what the arm will put out.
    let template = match module.kind {
        ModuleKind::Extruder2 => {
            let held: Vec<String> = module
                .template()
                .iter()
                .flatten()
                .map(|slot| format!("{} x{}", slot.item, slot.count))
                .collect();
            if held.is_empty() {
                " template=none".to_string()
            } else {
                format!(" template={}", held.join(","))
            }
        }
        _ => String::new(),
    };
    // An energy distributor's target list and direction are its module
    // screen's too, but its compiled class reads no strategy, so its line
    // names the list and push/pull only.
    let energy_distributor = match module.kind {
        ModuleKind::EnergyDistributor => {
            let held: Vec<String> = module.targets().iter().map(Target::at_text).collect();
            format!(
                " targets={} {}",
                if held.is_empty() {
                    "none".to_string()
                } else {
                    held.join("|")
                },
                if module.distributor().pulling {
                    "pull"
                } else {
                    "push"
                }
            )
        }
        _ => String::new(),
    };
    // A distributor's target list and its two settings fields are the module
    // screen's; the readout names them, push or pull included.
    let distributor = match module.kind {
        ModuleKind::Distributor => {
            let held: Vec<String> = module.targets().iter().map(Target::at_text).collect();
            let settings = module.distributor();
            format!(
                " targets={} strategy={} {}",
                if held.is_empty() {
                    "none".to_string()
                } else {
                    held.join("|")
                },
                settings.strategy.name(),
                if settings.pulling { "pull" } else { "push" }
            )
        }
        _ => String::new(),
    };
    // A player module's owner profile and its two settings fields are the
    // module screen's; the readout names them, bound owner included.
    let player = match module.kind {
        ModuleKind::Player => {
            let settings = module.player_settings();
            let owner = module
                .player_owner()
                .map_or_else(|| "none".to_string(), uuid_text);
            format!(
                " player={}/{} owner={owner}",
                settings.direction_name(),
                settings.section.name()
            )
        }
        _ => String::new(),
    };
    // A fluid module's direction and two screen flags are the module
    // screen's; the readout names them the way the player module's is named,
    // each flag only when it is set (the defaults keep the line it had).
    let fluid = match module.kind {
        ModuleKind::Fluid | ModuleKind::FluidMk2 => {
            let settings = module.fluid_settings();
            let mut text = format!(" fluid={}", settings.direction_name());
            if settings.force_empty {
                text.push_str(" force_empty=true");
            }
            if settings.regulate_absolute {
                text.push_str(" regulate_absolute=true");
            }
            text
        }
        _ => String::new(),
    };
    // An activator's action type is its module screen's first field; this
    // port runs the default (ITEM_OR_BLOCK), so the line names it.
    let activator = match module.kind {
        ModuleKind::Activator => " action=item_or_block".to_string(),
        _ => String::new(),
    };
    // `CompiledModule.getItemsPerTick`: a module holding Stack Augments moves a
    // count of its own, so say how many — beside the slots that decided it. A
    // module without one moves the router's count, which the summary line names.
    let items = match module.augments().count(&AugmentKind::Stack) {
        0 => String::new(),
        _ => format!(" items={}", module.items_per_operation(router_items)),
    };
    // `getRegulationAmount`: the amount is in effect only with a Regulator
    // Augment, which is also when the module screen shows its text field, so say
    // both — a module without the augment keeps the line it always had.
    let regulate = match module.augments().count(&AugmentKind::Regulator) {
        0 => String::new(),
        _ => format!(" regulate={}", module.regulation()),
    };
    // `getRedstoneBehaviour`: the module screen's redstone button, shown only
    // with a Redstone Augment. A module still in the default ALWAYS keeps the
    // line it always had.
    let redstone = match module.redstone() {
        RedstoneBehaviour::Always => String::new(),
        mode => format!(" redstone={}", mode.name()),
    };
    let augments = if module.augments().is_empty() {
        String::new()
    } else {
        let list: Vec<String> = module
            .augments()
            .slots()
            .iter()
            .map(|slot| match slot.count {
                1 => slot.kind.name().to_string(),
                count => format!("{} x{count}", slot.kind.name()),
            })
            .collect();
        format!(" augments {}", list.join(","))
    };
    format!(
        "module {index} at {},{},{}: {} dir={} target={target}{at}{range}{fling}{breaker}{detect}{template}{distributor}{energy_distributor}{player}{fluid}{activator}{items}{regulate}{redstone}{augments} filter {mode} {list}",
        pos[0],
        pos[1],
        pos[2],
        module.kind.item(),
        module.direction.name()
    )
}

/// The summary line with its fluid segment appended: the tank's fluid and
/// millibuckets over its capacity, as the FE segment names the buffer.
fn summary_with_fluid(mut lines: Vec<String>, tank: &FluidStore) -> Vec<String> {
    if let Some(first) = lines.first_mut() {
        let held = if tank.is_empty() {
            "none".to_string()
        } else {
            tank.fluid().to_string()
        };
        first.push_str(&format!(
            ", fluid {held} {}/{} mB",
            tank.amount(),
            tank.capacity()
        ));
    }
    lines
}

/// The summary line with the router's own redstone mode appended: the mode
/// that gates the whole operation tick (the router screen's redstone button).
fn summary_with_redstone(mut lines: Vec<String>, mode: RedstoneBehaviour) -> Vec<String> {
    if let Some(first) = lines.first_mut() {
        first.push_str(&format!(", redstone={}", mode.name()));
    }
    lines
}

/// The router's state at `pos`, read from the world.
fn readout(host: &mut dyn ServerHost, level: LevelRef, pos: Pos) -> Vec<String> {
    if !is_router(&*host, level, pos) {
        return vec![format!(
            "No Modular Router at {},{},{}",
            pos[0], pos[1], pos[2]
        )];
    }
    let facing = facing_at(&*host, level, pos);
    let active = level.block_property(&*host, pos, ACTIVE).as_deref() == Some("true");
    let Some(entity) = host.block_entity(level, pos) else {
        return vec![format!(
            "Modular Router at {},{},{}: no block entity",
            pos[0], pos[1], pos[2]
        )];
    };
    let Some(data) = entity.data(&*host) else {
        return vec![format!(
            "Modular Router at {},{},{}: no block entity",
            pos[0], pos[1], pos[2]
        )];
    };
    let modules = read_modules(&data);
    let upgrades = read_upgrades(&data);
    // The visible FE charge and what sizes it: excess above a shrunken
    // capacity is stowed upstream rather than shown, and so here.
    let store = read_energy_store(&data);
    let buffer = host
        .block_entity(level, pos)
        .and_then(|entity| entity.item_slot(&*host, BUFFER_SLOT as u32).ok().flatten())
        .map(|stack| saved_stack(&*host, &stack));
    summary_with_redstone(
        summary_with_fluid(
            describe(
                pos,
                facing,
                active,
                &modules,
                buffer.as_ref(),
                upgrades.speed(),
                upgrades.stack(),
                store.amount(upgrades.energy()),
                energy_capacity(upgrades.energy()),
            ),
            &read_fluid_store(&data),
        ),
        read_router_redstone(&data),
    )
}

// ---------------------------------------------------------------------------
// The commands
// ---------------------------------------------------------------------------

/// `/modularrouters info|install|remove|direction|filter|upgrade|target`.
pub(crate) fn declare_commands(commands: &mut Vec<Command>) {
    for (usage, level) in usages() {
        commands.push(Command::op(usage, level));
    }
}

/// The usages and the level each is registered at. `install`, `remove`,
/// `direction`, `filter`, `upgrade`, `augment` and `target` rewrite a router at
/// player-chosen coordinates — and `install`/`upgrade`/`augment` add to it with no
/// item cost — so they are gamemaster tools (level 2), as `/data` is; `info` is a
/// readout.
pub(crate) fn usages() -> [(&'static str, u8); 21] {
    [
        ("modularrouters info <pos:block_pos>", 0),
        (
            "modularrouters install <pos:block_pos> <slot:integer> <module:text>",
            2,
        ),
        ("modularrouters remove <pos:block_pos> <slot:integer>", 2),
        (
            "modularrouters direction <pos:block_pos> <slot:integer> <dir:word>",
            2,
        ),
        (
            "modularrouters filter <pos:block_pos> <slot:integer> <mode:word> <item:text>",
            2,
        ),
        (
            "modularrouters smart <pos:block_pos> <slot:integer> <entry:integer> <mode:word> <text:text>",
            2,
        ),
        (
            "modularrouters upgrade <pos:block_pos> <mode:word> <kind:word>",
            2,
        ),
        (
            "modularrouters augment <pos:block_pos> <slot:integer> add <augment:word>",
            2,
        ),
        (
            "modularrouters augment <pos:block_pos> <slot:integer> remove <augment:word>",
            2,
        ),
        (
            "modularrouters regulate <pos:block_pos> <slot:integer> <amount:integer>",
            2,
        ),
        (
            "modularrouters redstone <pos:block_pos> <slot:integer> <mode:word>",
            2,
        ),
        ("modularrouters redstone <pos:block_pos> <mode:word>", 2),
        (
            "modularrouters fling <pos:block_pos> <slot:integer> <speed:number> <pitch:number> <yaw:number>",
            2,
        ),
        (
            "modularrouters target <pos:block_pos> <slot:integer> <at:text>",
            2,
        ),
        (
            "modularrouters pickaxe <pos:block_pos> <slot:integer> <pickaxe:text>",
            2,
        ),
        (
            "modularrouters match <pos:block_pos> <slot:integer> <mode:word>",
            2,
        ),
        (
            "modularrouters detector <pos:block_pos> <slot:integer> <level:integer> <mode:word>",
            2,
        ),
        (
            "modularrouters template <pos:block_pos> <slot:integer> <index:integer> <count:integer> <item:text>",
            2,
        ),
        (
            "modularrouters distributor <pos:block_pos> <slot:integer> <strategy:word> <direction:word>",
            2,
        ),
        (
            "modularrouters player <pos:block_pos> <slot:integer> <direction:word> <section:word>",
            2,
        ),
        (
            "modularrouters fluid <pos:block_pos> <slot:integer> <direction:word> [on:word]",
            2,
        ),
    ]
}

/// The `pos` block-position argument.
fn block_pos(invocation: &mod_api::CommandInvocation, name: &str) -> Option<Pos> {
    match invocation.argument(name)? {
        CommandArgumentValue::BlockPos(pos) => Some(*pos),
        _ => None,
    }
}

/// A `word` argument.
fn word<'a>(invocation: &'a mod_api::CommandInvocation, name: &str) -> Option<&'a str> {
    match invocation.argument(name)? {
        CommandArgumentValue::String(word) => Some(word.as_str()),
        _ => None,
    }
}

/// An `integer` argument.
fn integer(invocation: &mod_api::CommandInvocation, name: &str) -> Option<i32> {
    match invocation.argument(name)? {
        CommandArgumentValue::Integer(value) => Some(*value),
        _ => None,
    }
}

/// A `number` argument (`brigadier:double`), as the pin parses it.
fn number(invocation: &mod_api::CommandInvocation, name: &str) -> Option<f64> {
    match invocation.argument(name)? {
        CommandArgumentValue::Number(value) => Some(*value),
        _ => None,
    }
}

/// One feedback line to the command's source.
fn say(host: &mut dyn ServerHost, line: &str) {
    let _ = host.commands().feedback(Text::literal(line));
}

const USAGE: &str = "Usage: /modularrouters info|install|remove|direction|filter|upgrade|augment|regulate|redstone <x> <y> <z> …";

/// Run `/modularrouters info|install|remove|direction|filter`: the GUI's
/// controls, as the harness and a player without the screen use them.
pub(crate) fn run_command(host: &mut dyn ServerHost, event: &mut RunModCommandEvent<'_>) -> Flow {
    let invocation = event.command;
    let literals: Vec<&str> = invocation.literals.iter().map(String::as_str).collect();
    let sub: &[&str] = match literals.as_slice() {
        ["modularrouters", sub @ ..] => sub,
        _ => return Flow::Continue,
    };
    let Some(pos) = block_pos(invocation, "pos") else {
        say(host, USAGE);
        return Flow::Cancel;
    };
    let Some(level) = acting_level(&*host) else {
        say(host, USAGE);
        return Flow::Cancel;
    };
    match sub {
        ["info"] => {
            for line in readout(host, level, pos) {
                say(host, &line);
            }
        }
        ["install"] => {
            let (Some(slot), Some(module)) =
                (integer(invocation, "slot"), word(invocation, "module"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = install(host, level, pos, slot, module);
            say(host, &line);
        }
        ["remove"] => {
            let Some(slot) = integer(invocation, "slot") else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = remove(host, level, pos, slot);
            say(host, &line);
        }
        ["direction"] => {
            let (Some(slot), Some(dir)) = (integer(invocation, "slot"), word(invocation, "dir"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_direction(host, level, pos, slot, dir);
            say(host, &line);
        }
        ["filter"] => {
            let (Some(slot), Some(mode), Some(item)) = (
                integer(invocation, "slot"),
                word(invocation, "mode"),
                word(invocation, "item"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_filter(host, level, pos, slot, mode, item);
            say(host, &line);
        }
        ["smart"] => {
            let (Some(slot), Some(entry), Some(mode), Some(text)) = (
                integer(invocation, "slot"),
                integer(invocation, "entry"),
                word(invocation, "mode"),
                word(invocation, "text"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_smart(host, level, pos, slot, entry, mode, text);
            say(host, &line);
        }
        ["upgrade"] => {
            let (Some(mode), Some(kind)) = (word(invocation, "mode"), word(invocation, "kind"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_upgrade(host, level, pos, mode, kind);
            say(host, &line);
        }
        ["augment", mode @ ("add" | "remove")] => {
            let (Some(slot), Some(augment)) =
                (integer(invocation, "slot"), word(invocation, "augment"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_augment(host, level, pos, slot, mode, augment);
            say(host, &line);
        }
        ["regulate"] => {
            let (Some(slot), Some(amount)) =
                (integer(invocation, "slot"), integer(invocation, "amount"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_regulation(host, level, pos, slot, amount);
            say(host, &line);
        }
        ["redstone"] => {
            let mode = word(invocation, "mode");
            let line = match (integer(invocation, "slot"), mode) {
                (Some(slot), Some(mode)) => set_redstone(host, level, pos, slot, mode),
                (None, Some(mode)) => set_router_redstone(host, level, pos, mode),
                _ => USAGE.to_string(),
            };
            say(host, &line);
        }
        ["fling"] => {
            let (Some(slot), Some(speed), Some(pitch), Some(yaw)) = (
                integer(invocation, "slot"),
                number(invocation, "speed"),
                number(invocation, "pitch"),
                number(invocation, "yaw"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_fling(host, level, pos, slot, speed, pitch, yaw);
            say(host, &line);
        }
        ["target"] => {
            let (Some(slot), Some(at)) = (integer(invocation, "slot"), word(invocation, "at"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_target(host, level, pos, slot, at);
            say(host, &line);
        }
        ["pickaxe"] => {
            let (Some(slot), Some(pickaxe)) =
                (integer(invocation, "slot"), word(invocation, "pickaxe"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_pickaxe(host, level, pos, slot, pickaxe);
            say(host, &line);
        }
        ["match"] => {
            let (Some(slot), Some(mode)) = (integer(invocation, "slot"), word(invocation, "mode"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_match(host, level, pos, slot, mode);
            say(host, &line);
        }
        ["detector"] => {
            let (Some(slot), Some(signal), Some(mode)) = (
                integer(invocation, "slot"),
                integer(invocation, "level"),
                word(invocation, "mode"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_detector(host, level, pos, slot, signal, mode);
            say(host, &line);
        }
        ["template"] => {
            let (Some(slot), Some(index), Some(item), Some(count)) = (
                integer(invocation, "slot"),
                integer(invocation, "index"),
                word(invocation, "item"),
                integer(invocation, "count"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_template(host, level, pos, slot, index, item, count);
            say(host, &line);
        }
        ["distributor"] => {
            let (Some(slot), Some(strategy), Some(direction)) = (
                integer(invocation, "slot"),
                word(invocation, "strategy"),
                word(invocation, "direction"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_distributor(host, level, pos, slot, strategy, direction);
            say(host, &line);
        }
        ["fluid"] => {
            let (Some(slot), Some(direction)) =
                (integer(invocation, "slot"), word(invocation, "direction"))
            else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_fluid(host, level, pos, slot, direction, word(invocation, "on"));
            say(host, &line);
        }
        ["player"] => {
            let (Some(slot), Some(direction), Some(section)) = (
                integer(invocation, "slot"),
                word(invocation, "direction"),
                word(invocation, "section"),
            ) else {
                say(host, USAGE);
                return Flow::Cancel;
            };
            let line = set_player(host, level, pos, slot, direction, section);
            say(host, &line);
        }
        _ => say(host, USAGE),
    }
    Flow::Cancel
}

fn install(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    module: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters install <x> <y> <z> <slot> <module id>".to_string();
    };
    let item = namespaced(module);
    if !registered_module(&*host, &item) {
        return format!(
            "Unknown module '{module}': {}, {} or an item in #{MODULE_TAG}",
            ModuleKind::PULLER,
            ModuleKind::SENDER
        );
    }
    // As in the click install: a player module installed by command binds
    // the command's player as its owner.
    let acting_owner = host.players().acting_player().map(|player| player.uuid());
    let installed = edit_router(host, level, pos, |nbt| {
        let mut modules = read_modules(nbt);
        if slot >= MODULE_SLOTS || slot > modules.len() {
            return false;
        }
        let module = Module::new(ModuleKind::of(&item), Relative::None, Filter::any());
        let module = if matches!(module.kind, ModuleKind::Player) {
            module.with_player(PlayerSettings::DEFAULT, acting_owner)
        } else {
            module
        };
        if slot == modules.len() {
            modules.push(module);
        } else {
            modules[slot] = module;
        }
        write_modules(nbt, &modules);
        true
    });
    if installed {
        format!("Modular Router: {item} in slot {slot}")
    } else {
        format!("Modular Router: no free slot {slot} (max {MODULE_SLOTS})")
    }
}

fn remove(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, slot: i32) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters remove <x> <y> <z> <slot>".to_string();
    };
    let mut removed = None;
    edit_router(host, level, pos, |nbt| {
        let mut modules = read_modules(nbt);
        if slot >= modules.len() {
            return false;
        }
        removed = Some(modules.remove(slot));
        write_modules(nbt, &modules);
        true
    });
    match removed {
        Some(module) => format!("Modular Router: removed {}", module.kind.item()),
        None => "Modular Router: no module in that slot".to_string(),
    }
}

fn set_direction(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    dir: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters direction <x> <y> <z> <slot> <dir>".to_string();
    };
    let Some(direction) = Relative::from_name(dir) else {
        return "Unknown direction: front, back, left, right, up, down or none".to_string();
    };
    let set = edit_module(host, level, pos, slot, |module| {
        module.direction = direction;
        true
    });
    if set {
        format!("Modular Router: slot {slot} points {}", direction.name())
    } else {
        "Modular Router: no module in that slot".to_string()
    }
}

fn set_filter(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    mode: &str,
    item: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters filter <x> <y> <z> <slot> <add|remove|whitelist|blacklist|clear> [item]"
            .to_string();
    };
    // The item text is `id` or `id x<count>`: the count is the raw stack a
    // Creative Module mints (its ghost slot's number without a GUI). Every
    // other module tests only the id, so the count is inert there.
    let (item, count) = split_count(item);
    let item = namespaced(item);
    // An id the item registry does not know cannot match anything, and the saved
    // list is rebuilt on every edit: validate before it is stored.
    let Ok(id) = Identifier::parse(&item) else {
        return format!("Modular Router: '{item}' is not an item id");
    };
    if host.item_key(&id).is_none() {
        return format!("Modular Router: no item '{item}' in this game");
    }
    let mut full = false;
    let smart = SmartFilter::of(&item);
    let applied = edit_module(host, level, pos, slot, |module| {
        let mut entries = module.filter.entries().to_vec();
        let whitelist = module.filter.whitelist();
        let mut push = |entries: &mut Vec<FilterEntry>| {
            // One entry per id: naming it again replaces its saved count, or
            // keeps a smart filter's saved entries.
            if let Some(existing) = entries.iter_mut().find(|entry| entry.item == item) {
                if existing.smart_filter().is_none() {
                    existing.count = count;
                }
                return;
            }
            if entries.len() >= MAX_FILTER_ITEMS {
                full = true;
                return;
            }
            entries.push(match &smart {
                Some(kind) => FilterEntry::smart(&item, kind.clone()),
                None => FilterEntry::new(&item, count),
            });
        };
        match mode {
            "add" => push(&mut entries),
            "remove" => entries.retain(|entry| entry.item != item),
            // A mode word also takes the item, as the GUI's list does.
            "whitelist" => {
                push(&mut entries);
                module.set_filter(Filter::stacks(true, entries));
                return true;
            }
            "blacklist" => {
                push(&mut entries);
                module.set_filter(Filter::stacks(false, entries));
                return true;
            }
            "clear" => {
                module.set_filter(Filter::any());
                return true;
            }
            _ => return false,
        }
        module.set_filter(Filter::stacks(whitelist, entries));
        true
    });
    if applied {
        format!("Modular Router: slot {slot} filter updated")
    } else if full {
        format!("Modular Router: the filter list is full ({MAX_FILTER_ITEMS} items)")
    } else {
        "Modular Router: no module in that slot (or unknown filter mode)".to_string()
    }
}

/// `/modularrouters smart <pos> <slot> <entry> <add|remove|clear> <text>`: the
/// smart filter's own GUI (its list of regexes, mods, ...), for a player without
/// the screen. `entry` is the filter entry's index in the module's filter list,
/// as `/modularrouters info` numbers it.
fn set_smart(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    entry: i32,
    mode: &str,
    text: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters smart <x> <y> <z> <slot> <entry> <add|remove|clear> <text>"
            .to_string();
    };
    let Ok(index) = usize::try_from(entry) else {
        return format!("Modular Router: '{entry}' is not a filter entry index");
    };
    let mut refusal: Option<String> = None;
    let applied = edit_module(host, level, pos, slot, |module| {
        let Some(held) = module.filter.entry_mut(index) else {
            refusal = Some(format!(
                "Modular Router: no filter entry {index} in that module"
            ));
            return false;
        };
        let Some(smart) = held.smart_filter_mut() else {
            refusal = Some(format!(
                "Modular Router: entry {index} ({}) is not a smart filter",
                held.item
            ));
            return false;
        };
        let changed = match mode {
            "add" => smart.add(text),
            "remove" => smart.remove(text),
            "clear" => {
                smart.clear();
                true
            }
            // The Inspection Filter's join mode (`ComparisonList.matchAll`,
            // the filter GUI's toggle): `match all` or `match any`.
            "match" => {
                if !matches!(smart, SmartFilter::Inspection { .. }) {
                    refusal = Some(format!(
                        "Modular Router: entry {index} ({}) has no match mode",
                        held.item
                    ));
                    return false;
                }
                match text.trim() {
                    "all" => {
                        let changed = !smart.match_all();
                        smart.set_match_all(true);
                        changed
                    }
                    "any" => {
                        let changed = smart.match_all();
                        smart.set_match_all(false);
                        changed
                    }
                    _ => {
                        refusal = Some(format!(
                            "Modular Router: unknown match mode '{text}' (all or any)"
                        ));
                        return false;
                    }
                }
            }
            _ => {
                refusal = Some(format!(
                    "Modular Router: unknown mode '{mode}' (add, remove, clear or match)"
                ));
                return false;
            }
        };
        if !changed {
            refusal = Some(match mode {
                "add" => format!(
                    "Modular Router: '{text}' is already in that filter (or its list is full, {})",
                    smart.limit()
                ),
                "remove" => format!("Modular Router: '{text}' is not in that filter"),
                "match" => format!("Modular Router: the match mode is already '{text}'"),
                _ => format!("Modular Router: nothing changed in entry {index}"),
            });
            return false;
        }
        true
    });
    if applied {
        format!("Modular Router: slot {slot} filter entry {index} updated")
    } else {
        refusal.unwrap_or_else(|| {
            "Modular Router: no module in that slot (or unknown filter mode)".to_string()
        })
    }
}

/// `/modularrouters target <pos> <slot> <x,y,z|none>`: the module screen's target
/// selector, for a player without the screen (upstream's sneak-right-click is the
/// other half, in [`right_click`]). A target in another level is refused, as
/// `isSameWorld` refuses one.
fn set_target(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, slot: i32, at: &str) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters target <x> <y> <z> <slot> <x,y,z|none>".to_string();
    };
    let cleared = matches!(at, "none" | "clear");
    let target = if cleared {
        None
    } else {
        let Some(target_pos) = parse_pos(at) else {
            return format!("Modular Router: '{at}' is not a block position (x,y,z or none)");
        };
        let Some(dimension) = level.dimension().id(&*host) else {
            return "Modular Router: this level has no dimension id".to_string();
        };
        // The command is told where the block is, not which face was clicked: it
        // uses the side of it that faces the router, as a player standing at the
        // router would have clicked.
        let Some(face) = side_towards(target_pos, pos) else {
            return format!("Modular Router: {} is not beside the router", at);
        };
        Some(Target::new(target_pos, face, &dimension))
    };
    let mut refused = false;
    let mut was_distributor = false;
    let mut distributor_count = 0usize;
    let mut list_full = false;
    let mut already_selected = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        if !module.uses_target() {
            refused = true;
            return false;
        }
        was_distributor = matches!(
            module.kind,
            ModuleKind::Distributor | ModuleKind::EnergyDistributor
        );
        if was_distributor {
            // The command adds to the distributor's list (or clears it with
            // `none`); changing the list recompiles upstream, which resets
            // the round-robin cursor, so the saved one goes with it.
            if cleared {
                module.set_targets(Vec::new());
            } else if let Some(held) = &target {
                if module.targets().contains(held) {
                    already_selected = true;
                    distributor_count = module.targets().len();
                    return true;
                }
                if !module.add_target(held.clone()) {
                    list_full = true;
                    return false;
                }
            }
            module.set_dist_next(0);
            distributor_count = module.targets().len();
            return true;
        }
        module.target = target.clone();
        true
    });
    if applied && was_distributor {
        if cleared {
            format!("Modular Router: slot {slot} targets no inventories")
        } else {
            format!(
                "Modular Router: slot {slot} targets {distributor_count} inventories (added {})",
                target
                    .as_ref()
                    .map_or_else(|| "none".to_string(), Target::at_text)
            )
        }
    } else if applied {
        match &target {
            Some(target) => format!(
                "Modular Router: slot {slot} targets the inventory at {}",
                target.at_text()
            ),
            None => format!("Modular Router: slot {slot} has no target"),
        }
    } else if already_selected {
        format!(
            "Modular Router: slot {slot} already targets that inventory ({distributor_count} selected)"
        )
    } else if list_full {
        format!(
            "Modular Router: slot {slot} already targets {DISTRIBUTOR_MAX_TARGETS} inventories (its limit)"
        )
    } else if refused {
        format!("Modular Router: the module in slot {slot} does not use a target")
    } else {
        "Modular Router: no module in that slot".to_string()
    }
}

/// `/modularrouters distributor <pos> <slot> <strategy> <push|pull>`: the
/// module screen's strategy and direction buttons for a Distributor Module.
/// Changing the settings recompiles upstream, resetting the round-robin
/// cursor; the saved one goes with them here.
fn set_distributor(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    strategy: &str,
    direction: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters distributor <x> <y> <z> <slot> <strategy> <push|pull>"
            .to_string();
    };
    let Some(strategy) = DistributionStrategy::from_name(strategy) else {
        return "Unknown distribution strategy: round_robin, random, nearest_first or furthest_first"
            .to_string();
    };
    let pulling = match direction {
        "push" => false,
        "pull" => true,
        _ => return "Unknown direction: push or pull".to_string(),
    };
    let mut refused = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        if !matches!(
            module.kind,
            ModuleKind::Distributor | ModuleKind::EnergyDistributor
        ) {
            refused = true;
            return false;
        }
        module.set_distributor(Distributor::new(strategy, pulling));
        module.set_dist_next(0);
        true
    });
    if applied {
        format!(
            "Modular Router: slot {slot} distributes {} {}",
            strategy.name(),
            if pulling { "pull" } else { "push" }
        )
    } else if refused {
        format!("Modular Router: the module in slot {slot} is not a distributor")
    } else {
        "Modular Router: no module in that slot".to_string()
    }
}

/// The two words a settings toggle takes.
fn switch(word: &str) -> Option<bool> {
    match word {
        "on" => Some(true),
        "off" => Some(false),
        _ => None,
    }
}

/// `/modularrouters fluid <pos> <slot> <to_router|from_router>` and
/// `/modularrouters fluid <pos> <slot> <force_empty|regulate_absolute> <on|off>`:
/// the Fluid Module screen's direction field and its two toggles, keeping
/// every other saved field.
fn set_fluid(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    direction: &str,
    on: Option<&str>,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters fluid <x> <y> <z> <slot> <to_router|from_router|force_empty on|off|regulate_absolute on|off>"
            .to_string();
    };
    // A flag toggle: the module screen's Force Empty and mB/% buttons.
    if matches!(direction, "force_empty" | "regulate_absolute") {
        let Some(on) = on.and_then(switch) else {
            return "Modular Router: use on or off".to_string();
        };
        let mut refused = false;
        let mut no_augment = false;
        let applied = edit_module(host, level, pos, slot, |module| {
            if !matches!(module.kind, ModuleKind::Fluid | ModuleKind::FluidMk2) {
                refused = true;
                return false;
            }
            // The mB/% button is shown only while the regulator field is,
            // i.e. with a Regulator Augment (the screen's own gate).
            if direction == "regulate_absolute"
                && module.augments().count(&AugmentKind::Regulator) == 0
            {
                no_augment = true;
                return false;
            }
            let mut settings = module.fluid_settings();
            if direction == "force_empty" {
                settings.force_empty = on;
            } else {
                settings.regulate_absolute = on;
            }
            module.set_fluid_settings(settings);
            true
        });
        return if applied {
            format!(
                "Modular Router: slot {slot} fluid {direction} {}",
                if on { "on" } else { "off" }
            )
        } else if refused {
            format!("Modular Router: the module in slot {slot} is not a fluid module")
        } else if no_augment {
            format!("Modular Router: module {slot} has no regulator augment")
        } else {
            "Modular Router: no module in that slot".to_string()
        };
    }
    if on.is_some() {
        return "Modular Router: on or off follows force_empty or regulate_absolute".to_string();
    }
    let Some(parsed) = FluidSettings::from_name(direction) else {
        return "Unknown fluid direction: to_router or from_router".to_string();
    };
    let mut refused = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        if !matches!(module.kind, ModuleKind::Fluid | ModuleKind::FluidMk2) {
            refused = true;
            return false;
        }
        let mut settings = module.fluid_settings();
        settings.to_router = parsed.to_router;
        module.set_fluid_settings(settings);
        true
    });
    if applied {
        format!(
            "Modular Router: slot {slot} fluid {}",
            parsed.direction_name()
        )
    } else if refused {
        format!("Modular Router: the module in slot {slot} is not a fluid module")
    } else {
        "Modular Router: no module in that slot".to_string()
    }
}
/// `/modularrouters player <pos> <slot> <to_router|from_router> <section>`:
/// the module screen's direction and section fields for a Player Module.
/// The owner stays the one bound at install (upstream binds it by
/// sneak-using the item; this port binds the installer, see `install`).
fn set_player(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    direction: &str,
    section: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters player <x> <y> <z> <slot> <to_router|from_router> <section>"
            .to_string();
    };
    let Some(settings) = PlayerSettings::from_names(direction, section) else {
        return "Unknown player settings: to_router or from_router, and main, main_no_hotbar, armor, offhand or ender"
            .to_string();
    };
    let mut refused = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        if !matches!(module.kind, ModuleKind::Player) {
            refused = true;
            return false;
        }
        module.set_player_settings(settings);
        true
    });
    if applied {
        format!(
            "Modular Router: slot {slot} player {} {}",
            settings.direction_name(),
            settings.section.name()
        )
    } else if refused {
        format!("Modular Router: the module in slot {slot} is not a player module")
    } else {
        "Modular Router: no module in that slot".to_string()
    }
}

/// `/modularrouters target <pos> <add|remove> <speed|stack>`: the router
/// screen's five upgrade slots, for a player without the screen.
fn set_upgrade(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    mode: &str,
    kind: &str,
) -> String {
    let Some(kind) = UpgradeKind::from_name(kind) else {
        return "Unknown upgrade: speed, stack, energy or fluid".to_string();
    };
    match mode {
        "add" => add_upgrade(host, level, pos, &kind),
        "remove" => remove_upgrade(host, level, pos, &kind),
        _ => "Unknown mode: add or remove".to_string(),
    }
}

/// `/modularrouters augment <pos> <slot> <add|remove> <range_up|range_down|stack|regulator|filter_round_robin|redstone|mimic|pickup_delay|fast_pickup|xp_vacuum|pushing>`:
/// the module screen's four augment slots, for a player without the screen (the
/// sneak-right-click path is the other half, in [`right_click`]).
fn set_augment(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    mode: &str,
    augment: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters augment <x> <y> <z> <slot> <add|remove> <augment>"
            .to_string();
    };
    let Some(kind) = AugmentKind::from_name(augment) else {
        return "Unknown augment: range_up, range_down, stack, regulator, filter_round_robin, redstone, mimic, pickup_delay, fast_pickup, xp_vacuum or pushing"
            .to_string();
    };
    match mode {
        "add" => add_augment(host, level, pos, slot, &kind),
        "remove" => remove_augment(host, level, pos, slot, &kind),
        _ => "Unknown mode: add or remove".to_string(),
    }
}

/// Add one augment to a module through `/modularrouters augment` (a gamemaster
/// tool, so it costs no item), and say what its slots hold now.
fn add_augment(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: usize,
    kind: &AugmentKind,
) -> String {
    let mut refusal = None;
    let mut held = 0;
    let mut used = 0;
    let applied = edit_module(host, level, pos, slot, |module| {
        let limit = module.augment_limit(kind);
        if limit == 0 {
            refusal = Some(format!(
                "Modular Router: module {slot} does not take a {} augment",
                kind.name()
            ));
            return false;
        }
        if !module.add_augment(kind.clone()) {
            refusal = Some(format!(
                "Modular Router: module {slot} already holds {limit} {} augment(s), its limit",
                kind.name()
            ));
            return false;
        }
        held = module.augments().count(kind);
        used = module.augments().used();
        true
    });
    if !applied {
        return refusal.unwrap_or_else(|| "Modular Router: no module in that slot".to_string());
    }
    format!(
        "Modular Router: installed {} ({held} in module {slot}, {used} of {AUGMENT_SLOTS} augment slot(s) used)",
        kind.item()
    )
}

/// Take one augment out of a module through `/modularrouters augment` and hand it
/// back, as pulling it out of the module screen's slot does.
fn remove_augment(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: usize,
    kind: &AugmentKind,
) -> String {
    let mut removed = false;
    let mut held = 0;
    edit_module(host, level, pos, slot, |module| {
        if !module.remove_augment(kind) {
            return false;
        }
        removed = true;
        held = module.augments().count(kind);
        true
    });
    if !removed {
        return format!(
            "Modular Router: no {} augment in module {slot}",
            kind.name()
        );
    }
    if hand_back(host, kind.item()) {
        format!(
            "Modular Router: removed {} ({held} left in module {slot})",
            kind.item()
        )
    } else {
        format!(
            "Modular Router: removed {} (the inventory refused it)",
            kind.item()
        )
    }
}

/// What a module's saved regulation amount means, for the reply `/modularrouters
/// regulate` gives: the same number is a **floor** in a source, a **floor** in a
/// target and a **cap** on a buffer (`CompiledVacuumModule.handleItemMode`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Regulates {
    Source,
    Target,
    Buffer,
}

impl Regulates {
    /// The reply's verb and its "already set" form, both naming the amount.
    fn sentences(self, amount: u32) -> (String, String) {
        match self {
            Regulates::Source => (
                format!("leaves {amount} item(s) in the source"),
                format!("already leaves {amount} item(s) in the source"),
            ),
            Regulates::Target => (
                format!("leaves {amount} item(s) in the target"),
                format!("already leaves {amount} item(s) in the target"),
            ),
            Regulates::Buffer => (
                format!("caps the buffer at {amount} item(s)"),
                format!("already caps the buffer at {amount} item(s)"),
            ),
        }
    }
}

/// `/modularrouters regulate <pos> <slot> <amount>`: the module screen's regulator
/// text field. Upstream shows and honours the amount only while a Regulator
/// Augment is installed (`CompiledModule.getRegulationAmount`), so the command
/// refuses a module without one rather than saving a number nothing reads.
fn set_regulation(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    amount: i32,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters regulate <x> <y> <z> <slot> <amount>".to_string();
    };
    let Ok(amount) = u32::try_from(amount) else {
        return "Modular Router: the regulation amount cannot be negative".to_string();
    };
    let mut found = false;
    let mut what = Regulates::Source;
    let mut had_augment = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        found = true;
        what = if (module.kind.is_sender()
            && !(matches!(module.kind, ModuleKind::Distributor) && module.distributor().pulling))
            || (matches!(module.kind, ModuleKind::Player) && !module.player_settings().to_router)
        {
            // A sender's amount is the floor it tops its target up to… (a
            // distributor pulling is a puller here: its amount is what it
            // leaves in the source, `transferToRouter`'s regulation check)
            Regulates::Target
        } else if matches!(&module.kind, ModuleKind::Vacuum) {
            // …a vacuum's is the **cap** on the buffer it fills…
            Regulates::Buffer
        } else {
            // …and a puller's or a void's is what they leave in the source.
            Regulates::Source
        };
        if module.augments().count(&AugmentKind::Regulator) == 0 {
            return false;
        }
        had_augment = true;
        module.set_regulation(amount);
        true
    });
    // Setting the amount a module already has changes no data, so the write answers
    // false: that is "already set", not "no augment" (found in game 2026-11-23 —
    // re-entering the same amount answered *has no regulator augment*).
    let (verb, already) = what.sentences(amount);
    if applied {
        format!("Modular Router: module {slot} {verb}")
    } else if !found {
        format!("Modular Router: no module in slot {slot}")
    } else if had_augment {
        format!("Modular Router: module {slot} {already}")
    } else {
        format!("Modular Router: module {slot} has no regulator augment")
    }
}

/// `/modularrouters redstone`: save a module's redstone mode, the module
/// screen's redstone button. That button is shown only with a Redstone Augment
/// installed, so the command refuses without one, as the regulate command does
/// without a Regulator.
fn set_redstone(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    mode: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters redstone <x> <y> <z> <slot> <always|low|high|never|pulse>"
            .to_string();
    };
    let Some(mode) = RedstoneBehaviour::from_name(mode) else {
        return "Unknown redstone mode: always, low, high, never or pulse".to_string();
    };
    let mut found = false;
    let mut had_augment = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        found = true;
        if module.augments().count(&AugmentKind::Redstone) == 0 {
            return false;
        }
        had_augment = true;
        module.set_redstone(mode);
        true
    });
    if applied {
        format!(
            "Modular Router: module {slot} redstone mode {}",
            mode.name()
        )
    } else if !found {
        format!("Modular Router: no module in slot {slot}")
    } else if had_augment {
        format!(
            "Modular Router: module {slot} is already in {} mode",
            mode.name()
        )
    } else {
        format!("Modular Router: module {slot} has no redstone augment")
    }
}

/// `/modularrouters redstone <pos> <mode>`: save the router's own redstone mode,
/// the router screen's redstone button, which gates the whole operation tick.
/// The module form `<pos> <slot> <mode>` above is unchanged and keeps its own
/// saved entry; this one writes the router compound's top-level `Redstone` key.
fn set_router_redstone(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, mode: &str) -> String {
    let Some(mode) = RedstoneBehaviour::from_name(mode) else {
        return "Unknown redstone mode: always, low, high, never or pulse".to_string();
    };
    let mut found = false;
    let applied = edit_router(host, level, pos, |nbt| {
        found = true;
        if read_router_redstone(nbt) == mode {
            return false;
        }
        nbt.insert(KEY_REDSTONE_MODE.into(), Tag::String(mode.name().into()));
        true
    });
    if applied {
        format!("Modular Router: redstone mode {}", mode.name())
    } else if !found {
        format!("No Modular Router at {},{},{}", pos[0], pos[1], pos[2])
    } else {
        format!("Modular Router: already in {} mode", mode.name())
    }
}

/// `/modularrouters fling`: save a Flinger Module's speed, pitch and yaw — the
/// module screen's three fields, which this port replaces with a command and the
/// readout.
///
/// A number outside the module's own ranges is `FlingerSettings.validate`: the
/// whole triple falls back to the default (0, 0, 0), never keeping the fields that
/// fit, and the reply says which ranges were asked for.
fn set_fling(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    speed: f64,
    pitch: f64,
    yaw: f64,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters fling <x> <y> <z> <slot> <speed> <pitch> <yaw>".to_string();
    };
    // The component stores `f32`s; the command's `number` is a double.
    let asked = Flinger::new(speed as f32, pitch as f32, yaw as f32);
    let saved = asked.validated();
    let mut found = false;
    let mut is_flinger = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        found = true;
        if !matches!(module.kind, ModuleKind::Flinger) {
            return false;
        }
        is_flinger = true;
        module.set_flinger(saved);
        true
    });
    if applied {
        format!(
            "Modular Router: module {slot} flings at speed={} pitch={} yaw={}",
            saved.speed, saved.pitch, saved.yaw
        )
    } else if !found {
        format!("Modular Router: no module in slot {slot}")
    } else if is_flinger {
        // The write answered false although the module is a flinger: the only way
        // that happens is the settings were already exactly these.
        format!("Modular Router: module {slot} already flings at those settings")
    } else {
        format!("Modular Router: slot {slot} is not a flinger module")
    }
}

/// `/modularrouters pickaxe`: save the item in a Breaker Module's or Extruder
/// Mk1's pickaxe slot — both are `IPickaxeUser`, and the module screen's field
/// this port replaces with a command.
fn set_pickaxe(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    pickaxe: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters pickaxe <x> <y> <z> <slot> <item>".to_string();
    };
    let id = namespaced(pickaxe);
    let mut found = false;
    let mut is_breaker = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        found = true;
        if !matches!(module.kind, ModuleKind::Breaker | ModuleKind::Extruder1) {
            return false;
        }
        is_breaker = true;
        let mut saved = module.breaker().clone();
        saved.pickaxe = id.clone();
        module.set_breaker(saved);
        true
    });
    if applied {
        format!("Modular Router: module {slot} breaks with {id}")
    } else if !found {
        format!("Modular Router: no module in slot {slot}")
    } else if is_breaker {
        format!("Modular Router: module {slot} already breaks with {id}")
    } else {
        format!("Modular Router: slot {slot} is not a breaker module")
    }
}

/// `/modularrouters match`: save a Breaker Module's `MatchType` — the other
/// field of `BreakerSettings`, whose serialized names are `item` and `block`.
fn set_match(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    mode: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters match <x> <y> <z> <slot> <item|block>".to_string();
    };
    let Some(match_type) = MatchType::from_name(mode) else {
        return format!("Modular Router: match must be item or block, not {mode}");
    };
    let mut found = false;
    let mut is_breaker = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        found = true;
        if !matches!(module.kind, ModuleKind::Breaker) {
            return false;
        }
        is_breaker = true;
        let mut saved = module.breaker().clone();
        saved.match_type = match_type;
        module.set_breaker(saved);
        true
    });
    if applied {
        format!(
            "Modular Router: module {slot} matches {}",
            match_type.name()
        )
    } else if !found {
        format!("Modular Router: no module in slot {slot}")
    } else if is_breaker {
        format!(
            "Modular Router: module {slot} already matches {}",
            match_type.name()
        )
    } else {
        format!("Modular Router: slot {slot} is not a breaker module")
    }
}

/// `/modularrouters detector <pos> <slot> <level> <weak|strong>`: the module
/// screen's two fields. An out-of-range level reads as the default whole
/// setting (`DetectorSettings.validate`), exactly as a component would.
fn set_detector(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    signal: i32,
    mode: &str,
) -> String {
    let Ok(slot) = usize::try_from(slot) else {
        return "Usage: /modularrouters detector <x> <y> <z> <slot> <level> <weak|strong>"
            .to_string();
    };
    let strong = match mode {
        "weak" => false,
        "strong" => true,
        other => {
            return format!("Modular Router: detector mode must be weak or strong, not {other}");
        }
    };
    let saved = Detector {
        level: signal,
        strong,
    }
    .validated();
    let mut found = false;
    let mut is_detector = false;
    let applied = edit_module(host, level, pos, slot, |module| {
        found = true;
        if !matches!(module.kind, ModuleKind::Detector) {
            return false;
        }
        is_detector = true;
        module.set_detector(saved);
        true
    });
    if applied {
        format!(
            "Modular Router: module {slot} emits {} {}",
            saved.level,
            if saved.strong { "strong" } else { "weak" }
        )
    } else if !found {
        format!("Modular Router: no module in slot {slot}")
    } else if is_detector {
        format!("Modular Router: module {slot} already emits at those settings")
    } else {
        format!("Modular Router: slot {slot} is not a detector module")
    }
}

/// `/modularrouters template <pos> <slot> <index> <count> <item|none>`: one
/// ghost-template slot of an Extruder Mk2 — the module screen's nine fields
/// upstream, where the count is how many copies the arm puts out and `none`
/// empties the slot. The count is a stack count, clamped as
/// [`TemplateSlot::new`] clamps it. The item comes last because the pin's
/// `text` argument reads to the end of the line (`install`'s usage ends the
/// same way): an integer after it is never parsed.
fn set_template(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: Pos,
    slot: i32,
    index: i32,
    item: &str,
    count: i32,
) -> String {
    const USAGE: &str =
        "Usage: /modularrouters template <x> <y> <z> <slot> <index> <count> <item|none>";
    let Ok(slot_no) = usize::try_from(slot) else {
        return USAGE.to_string();
    };
    let Ok(index) = usize::try_from(index) else {
        return USAGE.to_string();
    };
    if index >= EXTRUDER2_TEMPLATE_SLOTS {
        return format!(
            "Modular Router: template slot {index} is out of range (0 to {})",
            EXTRUDER2_TEMPLATE_SLOTS - 1
        );
    }
    let held = (item != "none")
        .then(|| TemplateSlot::new(namespaced(item), u32::try_from(count).unwrap_or(0)));
    let mut found = false;
    let mut is_extruder = false;
    let applied = edit_module(host, level, pos, slot_no, |module| {
        found = true;
        if !matches!(module.kind, ModuleKind::Extruder2) {
            return false;
        }
        is_extruder = true;
        module.set_template_slot(index, held.clone())
    });
    match (applied, &held) {
        (true, Some(ghost)) => format!(
            "Modular Router: module {slot_no} template slot {index} holds {} x{}",
            ghost.item, ghost.count
        ),
        (true, None) => format!("Modular Router: module {slot_no} template slot {index} cleared"),
        (false, _) if !found => format!("Modular Router: no module in slot {slot_no}"),
        (false, _) if is_extruder => match &held {
            Some(ghost) => format!(
                "Modular Router: module {slot_no} template slot {index} already holds {} x{}",
                ghost.item, ghost.count
            ),
            None => {
                format!("Modular Router: module {slot_no} template slot {index} is already empty")
            }
        },
        (false, _) => format!("Modular Router: slot {slot_no} is not an extruder module 2"),
    }
}

/// An item argument without a namespace is a vanilla item, as the GUI's list is.
fn namespaced(item: &str) -> String {
    if item.contains(':') {
        item.to_string()
    } else {
        format!("minecraft:{item}")
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use crate::runtime::FLUID_TANK_CAPACITY;

    fn puller(direction: Relative, filter: Filter) -> Module {
        Module::new(ModuleKind::PullerMk1, direction, filter)
    }

    fn sender(direction: Relative, filter: Filter) -> Module {
        Module::new(ModuleKind::SenderMk1, direction, filter)
    }

    #[test]
    fn the_readout_is_open_and_every_mutation_is_operator_gated() {
        let usages = usages();
        assert_eq!(usages.len(), 21);
        for (usage, level) in usages {
            let expected = if usage.contains(" info ") { 0 } else { 2 };
            assert_eq!(level, expected, "{usage}");
        }
    }

    /// The pin's own grammar, mirrored from `usage_nodes` in
    /// `horizon-client/src/game/native_server.rs`: a usage word is either a
    /// literal (`[a-z0-9_-]+`) or `<name:kind>` (`[name:kind]` when optional),
    /// and a usage holding anything else is **dropped whole** — the command then
    /// does not exist in the game at all, which no `check`/`fits`/unit test sees.
    /// `<add|remove>` is not a token that parser knows; two usages with the
    /// literals spelled out are (`eco give …` / `eco take …` in the SDK's own
    /// doc). This test is why `/modularrouters augment` failed in game with
    /// `Incorrect argument for command`.
    #[test]
    fn every_command_usage_is_a_string_the_pins_parser_accepts() {
        const KINDS: [&str; 14] = [
            "word",
            "text",
            "integer",
            "number",
            "boolean",
            "player",
            "players",
            "entity",
            "entities",
            "item",
            "block_pos",
            "vec3",
            "id",
            "mod_id",
        ];
        for (usage, _) in usages() {
            for word in usage.split_whitespace() {
                let inner = if let Some(w) = word.strip_prefix('<') {
                    w.strip_suffix('>')
                } else if let Some(w) = word.strip_prefix('[') {
                    w.strip_suffix(']')
                } else {
                    let literal = !word.is_empty()
                        && word.chars().all(|c| {
                            c.is_ascii_lowercase() || c.is_ascii_digit() || "_-".contains(c)
                        });
                    assert!(
                        literal,
                        "{usage}: `{word}` is neither a command word nor an argument"
                    );
                    continue;
                };
                let parsed = inner
                    .and_then(|w| w.split_once(':'))
                    .is_some_and(|(name, kind)| {
                        !name.is_empty()
                            && !name.contains(['|', '<', '>', ' '])
                            && (KINDS.contains(&kind) || kind.starts_with("resource:"))
                    });
                assert!(parsed, "{usage}: `{word}` is not `<name:kind>`");
            }
        }
    }

    #[test]
    fn the_installed_modules_round_trip_through_the_saved_compound() {
        let modules = vec![
            puller(Relative::Front, Filter::any()),
            sender(
                Relative::Back,
                Filter::new(true, vec!["minecraft:dirt".to_string()]),
            ),
            Module::new(
                ModuleKind::of("mekanisticrouters:chemical_puller_module"),
                Relative::Left,
                Filter::any(),
            ),
        ];
        let mut nbt = Compound::new();
        write_modules(&mut nbt, &modules);
        assert_eq!(
            read_modules(&nbt),
            modules,
            "the registered id, its direction and its filter all round-trip"
        );
    }

    #[test]
    fn a_module_the_port_does_not_implement_is_carried_not_dropped() {
        // A save from a newer build, or a module another mod registered in
        // `modularrouters:modules`: the id is kept verbatim, so
        // `/modularrouters info` can show it and `remove` can take it.
        let mut entry = Compound::new();
        entry.insert(
            MODULE_ITEM.into(),
            Tag::String("example:foreign_module".into()),
        );
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let modules = read_modules(&nbt);
        assert_eq!(modules.len(), 1, "a foreign module must survive the read");
        assert_eq!(modules[0].kind.item(), "example:foreign_module");
    }

    #[test]
    fn a_foreign_module_survives_the_rewrite_an_install_performs() {
        // Installing a module rewrites the whole `Modules` list from what
        // `read_modules` returned. A foreign entry must come back out of that
        // rewrite unchanged, not be dropped the way 0.2.2 dropped it.
        let mut foreign = Compound::new();
        foreign.insert(
            MODULE_ITEM.into(),
            Tag::String("example:foreign_module".into()),
        );
        foreign.insert(MODULE_DIR.into(), Tag::String("left".into()));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(foreign)]));
        let mut modules = read_modules(&nbt);
        modules.push(puller(Relative::Front, Filter::any()));
        write_modules(&mut nbt, &modules);
        let rewritten = read_modules(&nbt);
        assert_eq!(
            rewritten.len(),
            2,
            "the install must not erase the foreign entry"
        );
        assert_eq!(rewritten[0].kind.item(), "example:foreign_module");
        assert_eq!(rewritten[0].direction, Relative::Left);
    }

    #[test]
    fn a_router_with_no_modules_key_has_no_modules() {
        assert!(read_modules(&Compound::new()).is_empty());
    }

    #[test]
    fn a_saved_target_round_trips_through_the_module_list() {
        let target = Target::new([0, 100, -10], crate::runtime::NORTH, "minecraft:the_end");
        let modules = vec![
            Module::new(ModuleKind::PullerMk2, Relative::Front, Filter::any())
                .with_target(target.clone()),
            puller(Relative::Front, Filter::any()),
        ];
        let mut nbt = Compound::new();
        write_modules(&mut nbt, &modules);
        let read = read_modules(&nbt);
        assert_eq!(read, modules, "the target is part of the module's save");
        assert_eq!(read[0].target, Some(target));
        assert_eq!(read[1].target, None, "a Mk1 has no selected block");
    }

    #[test]
    fn a_targeted_modules_readout_names_its_target_and_its_range() {
        let target = Target::new([0, 100, -10], crate::runtime::NORTH, "minecraft:the_end");
        let modules = vec![
            Module::new(ModuleKind::PullerMk2, Relative::Front, Filter::any()).with_target(target),
        ];
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            &modules,
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_2 dir=front target=north \
             at=0,100,-10 range=12 filter blacklist none",
            "the readout says which block it pulls from and how far it reaches"
        );
        // An unselected Mk2 still reports its reach, so a player can see why it does
        // nothing; a Mk1's line keeps its 0.1.0 text exactly.
        let bare = vec![Module::new(
            ModuleKind::PullerMk2,
            Relative::None,
            Filter::any(),
        )];
        let lines = describe([0, 100, 0], Facing::North, false, &bare, None, 0, 0, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_2 dir=none target=none \
             range=12 filter blacklist none"
        );
        let mk1 = vec![puller(Relative::Front, Filter::any())];
        let lines = describe([0, 100, 0], Facing::North, false, &mk1, None, 0, 0, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_1 dir=front target=north \
             filter blacklist none"
        );
    }

    #[test]
    fn a_sender_mk2s_readout_names_its_target_and_its_twenty_four_blocks() {
        // The jar's `SenderModule2` is an `ITargetedModule` with `sender2BaseRange`
        // 24: the module line says where it inserts and how far it reaches, exactly
        // as the Puller Mk2's does, and the selected block is part of the save the
        // install rewrites (`CompiledSenderModule2.findTargetInventory`).
        let target = Target::new([80, 100, -10], crate::runtime::NORTH, "minecraft:the_end");
        let modules = vec![
            Module::new(ModuleKind::SenderMk2, Relative::None, Filter::any())
                .with_target(target.clone()),
        ];
        let lines = describe(
            [80, 100, 0],
            Facing::North,
            false,
            &modules,
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 80,100,0: modularrouters:sender_module_2 dir=none target=none \
             at=80,100,-10 range=24 filter blacklist none"
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, &modules);
        assert_eq!(
            read_modules(&nbt),
            modules,
            "the selected block is part of the module's save"
        );
        // Unselected it still reports the reach: a player can see why it does
        // nothing (an unselected targeted module has no target at all).
        let bare = vec![Module::new(
            ModuleKind::SenderMk2,
            Relative::Front,
            Filter::any(),
        )];
        let lines = describe([80, 100, 0], Facing::North, false, &bare, None, 0, 0, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 80,100,0: modularrouters:sender_module_2 dir=front target=north \
             range=24 filter blacklist none"
        );
    }

    #[test]
    fn a_senders_line_names_the_regulation_amount_it_will_keep_in_the_target() {
        // The same augment rule on the other half of the module: a Sender with a
        // Regulator Augment tops its target up to the saved amount
        // (`CompiledSenderModule1.execute`), so its line names the amount exactly
        // as the pull side's does — and a Sender cannot have one unless the augment
        // is in a slot.
        let mut nbt = Compound::new();
        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::SENDER.into()));
        entry.insert(MODULE_DIR.into(), Tag::String("front".into()));
        entry.insert(MODULE_REGULATE.into(), Tag::Int(10));
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let modules = read_modules(&nbt);
        assert_eq!(modules[0].regulation(), 10, "the saved amount is kept");
        assert_eq!(
            modules[0].regulation_amount(),
            0,
            "the amount is inert without the augment, as the screen hides its field"
        );
        let lines = describe(
            [80, 100, 0],
            Facing::North,
            false,
            &modules,
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 80,100,0: modularrouters:sender_module_1 dir=front target=north \
             range=8 filter blacklist none"
        );
        let with = vec![
            Module::new(ModuleKind::SenderMk1, Relative::Front, Filter::any())
                .with_regulation(10)
                .with_augments(Augments::new(vec![
                    Augment::new(AugmentKind::Regulator, 1).expect("one regulator"),
                ])),
        ];
        assert_eq!(with[0].regulation_amount(), 10);
        let lines = describe([80, 100, 0], Facing::North, false, &with, None, 0, 0, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 80,100,0: modularrouters:sender_module_1 dir=front target=north \
             range=8 regulate=10 augments regulator filter blacklist none"
        );
    }

    #[test]
    fn the_summary_line_is_the_text_the_e2e_matches() {
        let modules = vec![
            puller(Relative::Front, Filter::any()),
            sender(Relative::Back, Filter::any()),
        ];
        let buffer = Stack::of("minecraft:stone", 3);
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            true,
            &modules,
            Some(&buffer),
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[0],
            "Modular Router at 0,100,0: facing north, active true, 2 of 9 module(s), \
             buffer minecraft:stone x3, 1 item(s) every 20 ticks, \
             0 speed / 0 stack upgrade(s) of 5, energy 0/0 FE"
        );
    }

    #[test]
    fn the_summary_line_shows_what_the_upgrades_change() {
        let lines = describe([1, 2, 3], Facing::East, false, &[], None, 2, 1, 0, 0);
        assert_eq!(
            lines[0],
            "Modular Router at 1,2,3: facing east, active false, 0 of 9 module(s), \
             buffer empty, 2 item(s) every 16 ticks, 2 speed / 1 stack upgrade(s) of 5, \
             energy 0/0 FE"
        );
    }

    #[test]
    fn a_module_line_names_its_direction_its_target_and_its_filter() {
        let modules = vec![
            puller(Relative::Front, Filter::any()),
            sender(
                Relative::None,
                Filter::new(true, vec!["minecraft:dirt".to_string()]),
            ),
        ];
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            &modules,
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_1 dir=front target=north \
             filter blacklist none"
        );
        assert_eq!(
            lines[2],
            "module 1 at 0,100,0: modularrouters:sender_module_1 dir=none target=none \
             range=8 filter whitelist minecraft:dirt",
            "a ranged module reports its reach, as upstream's tooltip does"
        );
    }

    #[test]
    fn a_module_line_follows_the_routers_own_facing() {
        let modules = vec![puller(Relative::Left, Filter::any())];
        let lines = describe([4, 5, 6], Facing::South, false, &modules, None, 0, 0, 0, 0);
        // `left` is `getClockWise` of the router's facing: south's clockwise is west.
        assert!(lines[1].contains("dir=left target=west"), "{}", lines[1]);
    }

    #[test]
    fn the_buffer_reads_as_empty_or_as_item_and_count() {
        assert_eq!(buffer_text(None), "empty");
        let stack = Stack::of("modularrouters:blank_module", 64);
        assert_eq!(buffer_text(Some(&stack)), "modularrouters:blank_module x64");
    }

    #[test]
    fn an_item_argument_without_a_namespace_is_a_vanilla_item() {
        assert_eq!(namespaced("dirt"), "minecraft:dirt");
        assert_eq!(
            namespaced("modularrouters:blank_module"),
            "modularrouters:blank_module"
        );
    }

    #[test]
    fn only_an_id_this_port_runs_or_the_module_tag_names_is_a_module() {
        // The pure half: the two transfer modules are this port's, anything else
        // is registered by id and gated by the item tag at the glue boundary.
        assert!(ModuleKind::of(ModuleKind::PULLER).is_known());
        assert!(ModuleKind::of(ModuleKind::SENDER).is_known());
        assert!(!ModuleKind::of("modularrouters:blank_module").is_known());
        assert!(!ModuleKind::of("minecraft:dirt").is_known());
    }

    #[test]
    fn the_upgrade_slots_round_trip_through_the_saved_compound() {
        let upgrades = Upgrades::new(vec![
            Upgrade::new(UpgradeKind::Speed, 2).expect("two speed upgrades"),
            Upgrade::new(UpgradeKind::of("example:fast_upgrade"), 1).expect("one foreign upgrade"),
        ]);
        let mut nbt = Compound::new();
        write_upgrades(&mut nbt, &upgrades);
        assert_eq!(read_upgrades(&nbt), upgrades);
        assert!(
            nbt.contains_key(&KEY_UPGRADES.into()),
            "the slots live under upstream's own key"
        );
        assert!(read_upgrades(&Compound::new()).slots().is_empty());
    }

    #[test]
    fn an_upgrade_entry_is_one_when_it_saves_no_count_and_none_at_zero() {
        let mut entry = Compound::new();
        entry.insert(UPGRADE_ITEM.into(), Tag::String(UpgradeKind::STACK.into()));
        let mut zero = Compound::new();
        zero.insert(UPGRADE_ITEM.into(), Tag::String(UpgradeKind::SPEED.into()));
        zero.insert(UPGRADE_COUNT.into(), Tag::Int(0));
        let mut nbt = Compound::new();
        nbt.insert(
            KEY_UPGRADES.into(),
            Tag::List(vec![Tag::Compound(entry), Tag::Compound(zero)]),
        );
        let upgrades = read_upgrades(&nbt);
        assert_eq!(upgrades.stack(), 1, "a slot with no count holds one");
        assert_eq!(upgrades.speed(), 0, "a zero count is not a slot");
        assert_eq!(upgrades.used(), 1);
    }

    #[test]
    fn the_readout_takes_its_upgrade_counts_from_the_saved_slots() {
        // What phase L asserts in game: one Speed and one Stack upgrade.
        let mut nbt = Compound::new();
        write_upgrades(
            &mut nbt,
            &Upgrades::new(vec![
                Upgrade::new(UpgradeKind::Speed, 1).expect("one speed upgrade"),
                Upgrade::new(UpgradeKind::Stack, 1).expect("one stack upgrade"),
            ]),
        );
        let upgrades = read_upgrades(&nbt);
        let lines = describe(
            [2, 100, 0],
            Facing::North,
            false,
            &[],
            None,
            upgrades.speed(),
            upgrades.stack(),
            0,
            0,
        );
        assert_eq!(
            lines[0],
            "Modular Router at 2,100,0: facing north, active false, 0 of 9 module(s), \
             buffer empty, 2 item(s) every 18 ticks, 1 speed / 1 stack upgrade(s) of 5, \
             energy 0/0 FE"
        );
    }

    #[test]
    fn the_augment_slots_round_trip_through_the_saved_compound() {
        let mk2 = Module::new(ModuleKind::PullerMk2, Relative::None, Filter::any())
            .with_target(Target::new(
                [0, 100, -14],
                crate::runtime::NORTH,
                "minecraft:the_end",
            ))
            .with_augments(Augments::new(vec![
                Augment::new(AugmentKind::RangeUp, 4).expect("four range up"),
                Augment::new(AugmentKind::of("example:range_augment"), 1)
                    .expect("one foreign augment"),
            ]));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&mk2));
        let read = read_modules(&nbt);
        assert_eq!(
            read,
            vec![mk2],
            "the augments are part of the module's save"
        );
        assert_eq!(read[0].augments().count(&AugmentKind::RangeUp), 4);
        assert_eq!(read[0].current_range(), Some(16));
        // A module with no augment writes no `Augments` key at all, so an old
        // save's text stays what it was.
        let mut plain = Compound::new();
        write_modules(&mut plain, &[puller(Relative::Front, Filter::any())]);
        let Some(Tag::List(entries)) = plain.get(&KEY_MODULES.into()) else {
            panic!("the module list");
        };
        let Tag::Compound(entry) = &entries[0] else {
            panic!("the module entry");
        };
        assert!(!entry.contains_key(&MODULE_AUGMENTS.into()));
    }

    #[test]
    fn an_augment_entry_is_one_when_it_saves_no_count_and_none_at_zero() {
        let mut one = Compound::new();
        one.insert(
            AUGMENT_ITEM.into(),
            Tag::String(AugmentKind::RANGE_UP.into()),
        );
        let mut zero = Compound::new();
        zero.insert(
            AUGMENT_ITEM.into(),
            Tag::String(AugmentKind::RANGE_DOWN.into()),
        );
        zero.insert(AUGMENT_COUNT.into(), Tag::Int(0));
        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::PULLER2.into()));
        entry.insert(
            MODULE_AUGMENTS.into(),
            Tag::List(vec![Tag::Compound(one), Tag::Compound(zero)]),
        );
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let modules = read_modules(&nbt);
        assert_eq!(modules[0].augments().count(&AugmentKind::RangeUp), 1);
        assert_eq!(modules[0].augments().count(&AugmentKind::RangeDown), 0);
        assert_eq!(modules[0].augments().used(), 1);
    }

    #[test]
    fn a_foreign_augment_survives_the_rewrite_an_install_performs() {
        // `AugmentHandler` keeps an augment item it does not know, and so must a
        // save this port reads and rewrites: an add-on's augment keeps its slot.
        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::PULLER2.into()));
        entry.insert(
            MODULE_AUGMENTS.into(),
            Tag::List(vec![Tag::Compound({
                let mut foreign = Compound::new();
                foreign.insert(
                    AUGMENT_ITEM.into(),
                    Tag::String("example:range_augment".into()),
                );
                foreign
            })]),
        );
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let mut modules = read_modules(&nbt);
        assert_eq!(
            modules[0]
                .augments()
                .count(&AugmentKind::of("example:range_augment")),
            1
        );
        assert!(modules[0].add_augment(AugmentKind::RangeUp));
        write_modules(&mut nbt, &modules);
        let rewritten = read_modules(&nbt);
        assert_eq!(
            rewritten[0]
                .augments()
                .count(&AugmentKind::of("example:range_augment")),
            1,
            "the install must not erase the foreign augment"
        );
        assert_eq!(rewritten[0].augments().used(), 2);
        modules.clear();
    }

    #[test]
    fn a_modules_readout_names_its_augments_and_the_reach_they_give_it() {
        let boosted = Module::new(ModuleKind::PullerMk2, Relative::None, Filter::any())
            .with_target(Target::new(
                [0, 100, -14],
                crate::runtime::NORTH,
                "minecraft:the_end",
            ))
            .with_augments(Augments::new(vec![
                Augment::new(AugmentKind::RangeUp, 4).expect("four range up"),
            ]));
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            &[boosted],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_2 dir=none target=none \
             at=0,100,-14 range=16 augments range_up x4 filter blacklist none",
            "the line says how far it reaches and what moved it there"
        );
        let reduced = Module::new(ModuleKind::SenderMk1, Relative::Back, Filter::any())
            .with_augments(Augments::new(vec![
                Augment::new(AugmentKind::RangeDown, 1).expect("one range down"),
            ]));
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            &[reduced],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:sender_module_1 dir=back target=south \
             range=7 augments range_down filter blacklist none"
        );
    }

    #[test]
    fn the_readout_names_a_stack_augment_and_the_items_the_operation_moves() {
        // `CompiledModule.getItemsPerTick`: when a module holds a Stack Augment the
        // line says how many items its operation moves, beside the slot that holds it;
        // a module without one keeps the line it has always had, because its count is
        // the router's (named on the summary line).
        let two = Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any()).with_augments(
            Augments::new(vec![
                Augment::new(AugmentKind::Stack, 2).expect("two stack augments"),
            ]),
        );
        let lines = describe([0, 100, 0], Facing::North, false, &[two], None, 0, 1, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_1 dir=front target=north \
             items=4 augments stack x2 filter blacklist none",
            "one Stack Upgrade reads 2 on the summary line and 4 on the augmented module"
        );
        assert_eq!(
            lines[0],
            "Modular Router at 0,100,0: facing north, active false, 1 of 9 module(s), buffer \
             empty, 2 item(s) every 20 ticks, 0 speed / 1 stack upgrade(s) of 5, energy 0/0 FE"
        );
        let six = Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any()).with_augments(
            Augments::new(vec![
                Augment::new(AugmentKind::Stack, 6).expect("six stack augments"),
            ]),
        );
        let lines = describe([0, 100, 0], Facing::North, false, &[six], None, 0, 0, 0, 0);
        assert!(
            lines[1].contains("items=64 augments stack x6"),
            "{}",
            lines[1]
        );
        let plain = Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any());
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            &[plain],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_1 dir=front target=north \
             filter blacklist none"
        );
    }

    #[test]
    fn a_regulation_amount_round_trips_and_is_named_only_with_its_augment() {
        // `commonSettings.regulatorAmount()` is saved on the module, and
        // `getRegulationAmount` reads it only while a Regulator Augment is in its
        // slots. A value saved without the augment is kept but has no effect.
        let module = Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any())
            .with_regulation(3)
            .with_augments(Augments::new(vec![
                Augment::new(AugmentKind::Regulator, 1).expect("one regulator augment"),
            ]));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(
            read,
            vec![module],
            "the regulation amount is part of the module's save"
        );
        assert_eq!(read[0].regulation(), 3);
        assert_eq!(read[0].regulation_amount(), 3);
        let lines = describe([0, 100, 0], Facing::North, false, &read, None, 0, 0, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_1 dir=front target=north \
             regulate=3 augments regulator filter blacklist none"
        );
        // The amount is written only when it is not the default, so a module that
        // never used the augment keeps the entry shape it had before it existed.
        let mut plain = Compound::new();
        write_modules(&mut plain, &[puller(Relative::Front, Filter::any())]);
        let Some(Tag::List(entries)) = plain.get(&KEY_MODULES.into()) else {
            panic!("the module list");
        };
        let Tag::Compound(entry) = &entries[0] else {
            panic!("the module entry");
        };
        assert!(!entry.contains_key(&MODULE_REGULATE.into()));
        // A module that saves an amount but has no Regulator augment reads 0 in
        // effect and keeps its old line, exactly as `getRegulationAmount` is
        // written. (The command refuses to set the amount in that state.)
        let bare =
            Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any()).with_regulation(7);
        assert_eq!(bare.regulation_amount(), 0);
        let lines = describe([0, 100, 0], Facing::North, false, &[bare], None, 0, 0, 0, 0);
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:puller_module_1 dir=front target=north \
             filter blacklist none",
            "without the augment the line is the one it always had"
        );
    }

    #[test]
    fn a_void_module_names_itself_and_its_regulation_in_the_readout() {
        // The void module is not directional: a module installed with no direction
        // (the install command's default) reads `dir=none target=none`, and it is
        // still this port's own kind, not a carried foreign id.
        let module = Module::new(
            ModuleKind::of(ModuleKind::VOID),
            Relative::None,
            Filter::any(),
        );
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            std::slice::from_ref(&module),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:void_module dir=none target=none \
             filter blacklist none"
        );
        // With a Regulator Augment the amount is in effect, so the line says so —
        // the same `regulate=` the puller's line carries.
        let regulated = module
            .with_augments(Augments::new(vec![
                Augment::new(AugmentKind::Regulator, 1).expect("one regulator augment"),
            ]))
            .with_regulation(3);
        let lines = describe(
            [0, 100, 0],
            Facing::North,
            false,
            &[regulated],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 0,100,0: modularrouters:void_module dir=none target=none \
             regulate=3 augments regulator filter blacklist none"
        );
    }

    #[test]
    fn a_dropper_module_names_its_direction_and_its_regulation() {
        // A dropper is directional: `dir=front` on a north-facing router names the
        // block north of it, which is where the item is thrown — the line the module
        // screen's direction button would show.
        let module = Module::new(
            ModuleKind::of(ModuleKind::DROPPER),
            Relative::Front,
            Filter::any(),
        );
        let lines = describe(
            [90, 100, 0],
            Facing::North,
            false,
            std::slice::from_ref(&module),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 90,100,0: modularrouters:dropper_module dir=front target=north \
             filter blacklist none"
        );
        // With a Regulator Augment the saved amount is in effect: the buffer keeps it.
        let regulated = module
            .with_augments(Augments::new(vec![
                Augment::new(AugmentKind::Regulator, 1).expect("one regulator augment"),
            ]))
            .with_regulation(3);
        let lines = describe(
            [90, 100, 0],
            Facing::North,
            false,
            &[regulated],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 90,100,0: modularrouters:dropper_module dir=front target=north \
             regulate=3 augments regulator filter blacklist none"
        );
    }

    #[test]
    fn a_vacuum_modules_line_names_its_reach() {
        // A vacuum is ranged and works with **no** direction (`isOmniDirectional`), so
        // its line names the reach it sweeps — the block the screen's direction button
        // would show is `none`, which is "all directions" for this module.
        let module = Module::new(ModuleKind::Vacuum, Relative::None, Filter::any());
        let lines = describe(
            [102, 100, 2],
            Facing::North,
            false,
            std::slice::from_ref(&module),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 102,100,2: modularrouters:vacuum_module dir=none target=none \
             range=6 filter blacklist none"
        );
        // A Range Up augment moves the reach the tick sweeps, as it does for the Mk2.
        let wider = module.with_augments(Augments::new(vec![
            Augment::new(AugmentKind::RangeUp, 1).expect("one range up augment"),
        ]));
        let lines = describe(
            [102, 100, 2],
            Facing::North,
            false,
            &[wider],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 102,100,2: modularrouters:vacuum_module dir=none target=none \
             range=7 augments range_up filter blacklist none"
        );
        // With a direction it sweeps in front of the router only, and says which way.
        let front = Module::new(ModuleKind::Vacuum, Relative::Front, Filter::any());
        let lines = describe(
            [102, 100, 2],
            Facing::North,
            false,
            std::slice::from_ref(&front),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 102,100,2: modularrouters:vacuum_module dir=front target=north \
             range=6 filter blacklist none"
        );
    }

    #[test]
    fn a_flinger_modules_line_names_its_flight_settings() {
        // The flinger's settings are the module screen's three fields, which this
        // port replaces with a command and the readout; they are part of the line
        // because they decide where the item goes.
        let module = Module::new(ModuleKind::Flinger, Relative::Front, Filter::any());
        let lines = describe(
            [145, 100, 0],
            Facing::East,
            false,
            std::slice::from_ref(&module),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 145,100,0: modularrouters:flinger_module dir=front target=east \
             fling=speed=0 pitch=0 yaw=0 filter blacklist none"
        );
        let configured = module.with_flinger(Flinger::new(1.0, 0.0, 0.0));
        let lines = describe(
            [145, 100, 0],
            Facing::East,
            false,
            std::slice::from_ref(&configured),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 145,100,0: modularrouters:flinger_module dir=front target=east \
             fling=speed=1 pitch=0 yaw=0 filter blacklist none"
        );
        // A module that is not a flinger keeps the line it always had.
        let dropper = Module::new(ModuleKind::Dropper, Relative::Front, Filter::any());
        let lines = describe(
            [145, 100, 0],
            Facing::East,
            false,
            &[dropper],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 145,100,0: modularrouters:dropper_module dir=front target=east \
             filter blacklist none"
        );
    }

    #[test]
    fn a_flingers_settings_round_trip_through_the_saved_compound() {
        let flinger = Module::new(ModuleKind::Flinger, Relative::Front, Filter::any())
            .with_flinger(Flinger::new(1.5, -30.0, 60.0));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&flinger));
        let read = read_modules(&nbt);
        assert_eq!(
            read,
            vec![flinger],
            "the flight settings are part of the save"
        );

        // A saved triple outside the ranges is upstream's `FlingerSettings.validate`:
        // the module reads as the default, all three fields, not the ones that fit.
        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::FLINGER.into()));
        let mut settings = Compound::new();
        settings.insert(FLINGER_SPEED.into(), Tag::Float(1.0f32.to_bits()));
        settings.insert(FLINGER_PITCH.into(), Tag::Float(91.0f32.to_bits()));
        settings.insert(FLINGER_YAW.into(), Tag::Float(0.0f32.to_bits()));
        entry.insert(MODULE_FLINGER.into(), Tag::Compound(settings));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].flinger(), Flinger::DEFAULT);

        // An entry with no settings at all is the default, as the item component is.
        let bare = Module::new(ModuleKind::Flinger, Relative::Front, Filter::any());
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&bare));
        assert_eq!(read_modules(&nbt), vec![bare]);
    }

    #[test]
    fn a_placer_modules_line_names_its_direction() {
        // The placer's target is the block beside the router, so the readout names it
        // the way the dropper's does; it has no settings of its own to print.
        let placer = Module::new(ModuleKind::Placer, Relative::Front, Filter::any());
        let lines = describe(
            [201, 100, 0],
            Facing::North,
            false,
            std::slice::from_ref(&placer),
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 201,100,0: modularrouters:placer_module dir=front target=north \
             filter blacklist none"
        );
        let none = Module::new(ModuleKind::Placer, Relative::None, Filter::any());
        let lines = describe(
            [201, 100, 0],
            Facing::North,
            false,
            &[none],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 201,100,0: modularrouters:placer_module dir=none target=none \
             filter blacklist none"
        );
    }

    #[test]
    fn a_breaker_modules_line_names_its_pickaxe_and_match_type() {
        // The module screen's two fields (the pickaxe and MatchType) have no GUI
        // here; the readout is their stand-in, so a player can see what the module
        // will break with. A module that is not a breaker keeps its old line.
        use crate::runtime::{Break, MatchType};
        let breaker = Module::new(ModuleKind::Breaker, Relative::Front, Filter::any());
        let lines = describe(
            [241, 100, 0],
            Facing::North,
            false,
            &[breaker],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 241,100,0: modularrouters:breaker_module dir=front target=north \
             pickaxe=minecraft:stone_pickaxe match=item filter blacklist none"
        );
        let configured = Module::new(ModuleKind::Breaker, Relative::Front, Filter::any())
            .with_breaker(Break::new("minecraft:iron_pickaxe", MatchType::ByBlock));
        let lines = describe(
            [241, 100, 0],
            Facing::North,
            false,
            &[configured],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 241,100,0: modularrouters:breaker_module dir=front target=north \
             pickaxe=minecraft:iron_pickaxe match=block filter blacklist none"
        );
        let plain = Module::new(ModuleKind::Placer, Relative::Front, Filter::any());
        let lines = describe(
            [241, 100, 0],
            Facing::North,
            false,
            &[plain],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 241,100,0: modularrouters:placer_module dir=front target=north \
             filter blacklist none"
        );
    }

    #[test]
    fn an_extruder_modules_line_names_its_direction() {
        let extruder = Module::new(ModuleKind::Extruder1, Relative::Front, Filter::any());
        let lines = describe(
            [281, 100, 0],
            Facing::North,
            false,
            &[extruder],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 281,100,0: modularrouters:extruder_module_1 dir=front target=north \
             range=16 pickaxe=minecraft:stone_pickaxe filter blacklist none"
        );
    }

    #[test]
    fn an_extruder_mk2s_line_names_its_template() {
        // The template buffer is the module screen's nine ghost slots; the
        // readout is their stand-in, so a player can see what the arm puts out.
        use crate::runtime::{EXTRUDER2_TEMPLATE_SLOTS, TemplateSlot};
        let mut template = [const { None }; EXTRUDER2_TEMPLATE_SLOTS];
        template[0] = Some(TemplateSlot::new("minecraft:stone", 1));
        let extruder = Module::new(ModuleKind::Extruder2, Relative::Front, Filter::any())
            .with_template(template);
        let lines = describe(
            [341, 100, 0],
            Facing::North,
            false,
            &[extruder],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 341,100,0: modularrouters:extruder_module_2 dir=front target=north \
             range=32 template=minecraft:stone x1 filter blacklist none"
        );
        let plain = Module::new(ModuleKind::Extruder2, Relative::Front, Filter::any());
        let lines = describe(
            [341, 100, 0],
            Facing::North,
            false,
            &[plain],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 341,100,0: modularrouters:extruder_module_2 dir=front target=north \
             range=32 template=none filter blacklist none"
        );
    }

    #[test]
    fn an_extruder_mk2s_template_survives_the_save_round_trip() {
        use crate::runtime::{EXTRUDER2_TEMPLATE_SLOTS, TemplateSlot};
        // A hole in the middle is part of the template: expansion stops there,
        // so the read must not compact the later slot into its place.
        let mut template = [const { None }; EXTRUDER2_TEMPLATE_SLOTS];
        template[0] = Some(TemplateSlot::new("minecraft:stone", 2));
        template[2] = Some(TemplateSlot::new("minecraft:dirt", 1));
        let module = Module::new(ModuleKind::Extruder2, Relative::Front, Filter::any())
            .with_template(template.clone());
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::Extruder2);
        assert_eq!(read[0].template(), &template);
    }

    #[test]
    fn a_detector_modules_line_names_its_signal() {
        // The module screen's two fields (level and weak/strong) have no GUI here;
        // the readout is their stand-in, so a player can see what the router emits.
        use crate::runtime::Detector;
        let detector = Module::new(ModuleKind::Detector, Relative::Front, Filter::any());
        let lines = describe(
            [321, 100, 0],
            Facing::North,
            false,
            &[detector],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 321,100,0: modularrouters:detector_module dir=front target=north \
             detect=15 weak filter blacklist none"
        );
        let configured = Module::new(ModuleKind::Detector, Relative::Front, Filter::any())
            .with_detector(Detector {
                level: 7,
                strong: true,
            });
        let lines = describe(
            [333, 100, 0],
            Facing::North,
            false,
            &[configured],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 333,100,0: modularrouters:detector_module dir=front target=north \
             detect=7 strong filter blacklist none"
        );
    }

    #[test]
    fn a_detector_modules_settings_survive_the_save_round_trip() {
        use crate::runtime::Detector;
        let mut nbt = Compound::new();
        let module = Module::new(ModuleKind::Detector, Relative::Front, Filter::any())
            .with_detector(Detector {
                level: 7,
                strong: true,
            });
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::Detector);
        assert_eq!(
            read[0].detector(),
            Detector {
                level: 7,
                strong: true
            }
        );
        // An out-of-range saved level reads as the default, strength included
        // (`DetectorSettings.validate`).
        let mut entry = Compound::new();
        entry.insert(
            crate::support::MODULE_ITEM.into(),
            Tag::String(ModuleKind::DETECTOR.into()),
        );
        let mut settings = Compound::new();
        settings.insert(DETECTOR_LEVEL.into(), Tag::Int(99));
        settings.insert(DETECTOR_STRONG.into(), Tag::Byte(1));
        entry.insert(MODULE_DETECTOR.into(), Tag::Compound(settings));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let read = read_modules(&nbt);
        assert_eq!(read[0].detector(), Detector::DEFAULT);
    }

    #[test]
    fn an_xp_vacuums_buffered_points_survive_the_save_round_trip() {
        let mut nbt = Compound::new();
        let module =
            Module::new(ModuleKind::Vacuum, Relative::None, Filter::any()).with_xp_buffer(12);
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].xp_buffer(), 12);
        // A module with no buffered XP writes no key.
        let plain = Module::new(ModuleKind::Vacuum, Relative::None, Filter::any());
        write_modules(&mut nbt, std::slice::from_ref(&plain));
        assert_eq!(read_modules(&nbt)[0].xp_buffer(), 0);
        // The tick's targeted write lands on the same entry.
        set_xp_buffer_in_save(&mut nbt, 0, 9);
        assert_eq!(read_modules(&nbt)[0].xp_buffer(), 9);
    }

    #[test]
    fn a_distributor_module_line_names_its_targets_and_strategy() {
        // The module screen's target list and strategy buttons have no GUI here;
        // the readout is their stand-in.
        use crate::runtime::{DistributionStrategy, Distributor};
        let targets = vec![
            Target::new([361, 100, -5], 2, "minecraft:the_end"),
            Target::new([361, 100, -9], 2, "minecraft:the_end"),
        ];
        let module = Module::new(ModuleKind::Distributor, Relative::None, Filter::any())
            .with_targets(targets);
        let lines = describe(
            [361, 100, 0],
            Facing::North,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 361,100,0: modularrouters:distributor_module dir=none target=none \
             range=24 targets=361,100,-5|361,100,-9 strategy=round_robin push filter blacklist none"
        );
        let pulling = Module::new(ModuleKind::Distributor, Relative::None, Filter::any())
            .with_distributor(Distributor::new(DistributionStrategy::NearestFirst, true));
        let lines = describe(
            [370, 100, 0],
            Facing::North,
            false,
            &[pulling],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 370,100,0: modularrouters:distributor_module dir=none target=none \
             range=24 targets=none strategy=nearest_first pull filter blacklist none"
        );
    }

    #[test]
    fn a_distributor_modules_targets_strategy_and_cursor_survive_the_save() {
        // The target list sits beside the single `Target` in the module entry
        // (`Targets`, upstream's `MODULE_TARGET_LIST`); the strategy rides in
        // `Distributor` and the round-robin cursor in `DistNext`.
        use crate::runtime::{DistributionStrategy, Distributor};
        let targets = vec![
            Target::new([361, 100, -5], 2, "minecraft:the_end"),
            Target::new([361, 100, -9], 2, "minecraft:the_end"),
        ];
        let mut module = Module::new(ModuleKind::Distributor, Relative::None, Filter::any())
            .with_targets(targets.clone())
            .with_distributor(Distributor::new(DistributionStrategy::FurthestFirst, true));
        module.set_dist_next(1);
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::Distributor);
        assert_eq!(read[0].targets(), targets.as_slice());
        assert_eq!(
            read[0].distributor(),
            Distributor::new(DistributionStrategy::FurthestFirst, true)
        );
        assert_eq!(read[0].dist_next(), 1);
        assert_eq!(read[0].target, None);
        // A save naming nine targets reads capped at the distributor's eight.
        let mut entry = Compound::new();
        entry.insert(
            MODULE_ITEM.into(),
            Tag::String(ModuleKind::DISTRIBUTOR.into()),
        );
        let saved: Vec<Tag> = (0..9)
            .map(|i| {
                Tag::Compound(target_entry(&Target::new(
                    [361, 100, -5 - i],
                    2,
                    "minecraft:the_end",
                )))
            })
            .collect();
        entry.insert(MODULE_TARGETS.into(), Tag::List(saved));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let read = read_modules(&nbt);
        assert_eq!(
            read[0].targets().len(),
            crate::runtime::DISTRIBUTOR_MAX_TARGETS
        );
    }

    #[test]
    fn a_filter_round_robin_modules_counter_survives_the_save() {
        // The round-robin cursor sits beside the filter in the module entry
        // (`RrCounter`, upstream's `RR_COUNTER` data component on the module
        // stack), and the augment in `Augments` is what makes the filter test
        // one entry at a time.
        let mut module = Module::new(
            ModuleKind::PullerMk1,
            Relative::Front,
            Filter::new(
                true,
                vec!["minecraft:stone".into(), "minecraft:dirt".into()],
            ),
        )
        .with_augments(Augments::new(vec![
            Augment::new(AugmentKind::FilterRoundRobin, 1).expect("one augment"),
        ]));
        assert!(module.filter.round_robin());
        module.filter.set_rr_counter(1);
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert!(read[0].filter.round_robin());
        assert_eq!(read[0].filter.rr_counter(), 1);
        // A module with no augment and no cursor writes neither key.
        let plain = Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any());
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&plain));
        let saved = read_modules(&nbt);
        assert!(!saved[0].filter.round_robin());
        assert_eq!(saved[0].filter.rr_counter(), 0);
    }

    #[test]
    fn a_modules_raw_filter_stacks_survive_the_save() {
        // The Creative Module's filter is raw stacks with counts (upstream
        // `shouldStoreRawFilterItems`): a count-1 entry keeps the string form an
        // older save wrote, anything else is a compound, and both read back.
        use crate::runtime::FilterEntry;
        let module = Module::new(
            ModuleKind::Creative,
            Relative::None,
            Filter::stacks(
                true,
                vec![
                    FilterEntry::new("minecraft:stone", 1),
                    FilterEntry::new("minecraft:dirt", 5),
                ],
            ),
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let Some(Tag::List(entries)) = nbt.get(&KEY_MODULES.into()) else {
            panic!("the module list is written");
        };
        let Tag::Compound(entry) = &entries[0] else {
            panic!("a module entry is a compound");
        };
        let Some(Tag::List(filter)) = entry.get(&MODULE_FILTER.into()) else {
            panic!("the filter is written");
        };
        assert!(
            matches!(filter[0], Tag::String(_)),
            "a count-1 entry keeps the string form an older save wrote"
        );
        assert!(matches!(filter[1], Tag::Compound(_)));
        let read = read_modules(&nbt);
        assert_eq!(read[0].filter.entries()[0].count, 1);
        assert_eq!(read[0].filter.entries()[1].count, 5);
        assert_eq!(read[0].filter.entries()[1].item, "minecraft:dirt");
    }

    #[test]
    fn a_modules_smart_filter_entries_survive_the_save() {
        // A smart filter (the Regex Filter) in a module's filter slot saves its
        // item id and its entries beside it (`regex`), the way upstream keeps
        // them in the filter item's FILTER_STRINGS data component.
        use crate::runtime::SmartFilter;
        let mut smart =
            SmartFilter::of("modularrouters:regex_filter").expect("a known smart filter");
        assert!(smart.add("_ore$"));
        let module = Module::new(
            ModuleKind::PullerMk1,
            Relative::Front,
            Filter::stacks(
                true,
                vec![FilterEntry::smart("modularrouters:regex_filter", smart)],
            ),
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        let entry = &read[0].filter.entries()[0];
        assert_eq!(entry.item, "modularrouters:regex_filter");
        assert_eq!(
            entry.smart_filter(),
            Some(&SmartFilter::Regex(vec!["_ore$".to_string()]))
        );
        assert!(read[0].filter.accepts("minecraft:iron_ore"));
        assert!(!read[0].filter.accepts("minecraft:iron_ingot"));
        // The mod filter's namespace list round-trips the same way.
        let mut mods = SmartFilter::of("modularrouters:mod_filter").expect("a known smart filter");
        assert!(mods.add("minecraft"));
        let module = Module::new(
            ModuleKind::SenderMk1,
            Relative::Front,
            Filter::stacks(
                true,
                vec![FilterEntry::smart("modularrouters:mod_filter", mods)],
            ),
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(
            read[0].filter.entries()[0].smart_filter(),
            Some(&SmartFilter::Mod(vec!["minecraft".to_string()]))
        );
        assert!(read[0].filter.accepts("minecraft:stone"));
        assert!(!read[0].filter.accepts("modularrouters:regex_filter"));
        // The bulk filter's id list and the tag filter's tag list round-trip
        // under their own keys (`bulk`, `tags`); a resolved tag member list is
        // a cache and is never written.
        let mut bulk =
            SmartFilter::of("modularrouters:bulk_item_filter").expect("a known smart filter");
        assert!(bulk.add("minecraft:stone"));
        assert!(bulk.add("minecraft:dirt"));
        let mut tag = SmartFilter::of("modularrouters:tag_filter").expect("a known smart filter");
        assert!(tag.add("minecraft:logs"));
        tag.set_tag_members(vec!["minecraft:oak_log".to_string()]);
        let module = Module::new(
            ModuleKind::Void,
            Relative::None,
            Filter::stacks(
                true,
                vec![
                    FilterEntry::smart("modularrouters:bulk_item_filter", bulk),
                    FilterEntry::smart("modularrouters:tag_filter", tag),
                ],
            ),
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(
            read[0].filter.entries()[0].smart_filter(),
            Some(&SmartFilter::Bulk(vec![
                "minecraft:stone".to_string(),
                "minecraft:dirt".to_string()
            ]))
        );
        assert_eq!(
            read[0].filter.entries()[1].smart_filter(),
            Some(&SmartFilter::Tag {
                tags: vec!["minecraft:logs".to_string()],
                members: Vec::new()
            }),
            "the members are resolved from the game's tags at match time, not saved"
        );
        // The inspection filter saves its comparisons under `inspection` and
        // its join mode beside them (`match_all`, upstream's
        // `ComparisonList.matchAll`).
        let mut inspection =
            SmartFilter::of("modularrouters:inspection_filter").expect("a known smart filter");
        assert!(inspection.add("durability lt 50"));
        assert!(inspection.add("food ge 4"));
        inspection.set_match_all(true);
        let module = Module::new(
            ModuleKind::Void,
            Relative::None,
            Filter::stacks(
                true,
                vec![FilterEntry::smart(
                    "modularrouters:inspection_filter",
                    inspection,
                )],
            ),
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(
            read[0].filter.entries()[0].smart_filter(),
            Some(&SmartFilter::Inspection {
                comparisons: vec!["durability lt 50".to_string(), "food ge 4".to_string()],
                match_all: true
            })
        );
    }

    #[test]
    fn inspection_percentages_are_whole_numbers_with_the_zero_guard() {
        // `InspectionSubject.asPercentage`: whole percent, and 0 for a zero
        // maximum (upstream's issue-82 guard).
        assert_eq!(percent(50, 250), 20);
        assert_eq!(percent(250, 250), 100);
        assert_eq!(percent(0, 250), 0);
        assert_eq!(percent(5, 0), 0);
    }

    #[test]
    fn a_player_module_line_names_its_owner_and_settings() {
        // The module screen's owner profile and direction/section buttons
        // have no GUI here; the readout is their stand-in.
        use crate::runtime::{PlayerSection, PlayerSettings};
        let owner: u128 = 0x1234_5678_9abc_def0_1234_5678_9abc_def0;
        let module = Module::new(ModuleKind::Player, Relative::None, Filter::any()).with_player(
            PlayerSettings::new(false, PlayerSection::Offhand),
            Some(owner),
        );
        let lines = describe(
            [381, 100, 0],
            Facing::North,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 381,100,0: modularrouters:player_module dir=none target=none \
             player=from_router/offhand owner=12345678-9abc-def0-1234-56789abcdef0 \
             filter blacklist none"
        );
        // An unbound module names no owner and runs nowhere (upstream's
        // `shouldExecute` is false while its profile is null).
        let unbound = Module::new(ModuleKind::Player, Relative::None, Filter::any());
        let lines = describe(
            [384, 100, 0],
            Facing::North,
            false,
            &[unbound],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 384,100,0: modularrouters:player_module dir=none target=none \
             player=to_router/main owner=none filter blacklist none"
        );
    }

    #[test]
    fn a_player_modules_owner_and_settings_survive_the_save() {
        // The owner profile and settings ride beside `dir` and `filter` in the
        // module entry (`Player`): upstream keeps them in the module item's
        // OWNER/PLAYER_SETTINGS components.
        use crate::runtime::{PlayerSection, PlayerSettings};
        let owner: u128 = 0x1234_5678_9abc_def0_1234_5678_9abc_def0;
        let module = Module::new(ModuleKind::Player, Relative::None, Filter::any()).with_player(
            PlayerSettings::new(false, PlayerSection::Ender),
            Some(owner),
        );
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::Player);
        assert_eq!(read[0].player_owner(), Some(owner));
        assert_eq!(
            read[0].player_settings(),
            PlayerSettings::new(false, PlayerSection::Ender)
        );
        // An entry with no Player compound reads as the default settings and
        // no owner, beside the fields it does carry.
        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::PLAYER.into()));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let read = read_modules(&nbt);
        assert_eq!(read[0].player_owner(), None);
        assert_eq!(read[0].player_settings(), PlayerSettings::DEFAULT);
    }

    #[test]
    fn an_energy_store_round_trips_through_the_saved_compound() {
        // `RouterEnergyBuffer.serializeNBT`'s Energy/Excess, as this port's two
        // top-level ints: what the tick writes is what the readout and the
        // capability handler read back, excess included.
        let mut nbt = Compound::new();
        write_energy_store(&mut nbt, &EnergyStore::new(6_000, 10_000));
        assert_eq!(read_energy_store(&nbt), EnergyStore::new(6_000, 10_000));
        // A fresh router has no fields and an empty store; a negative save
        // never reads as charge.
        assert_eq!(read_energy_store(&Compound::new()), EnergyStore::default());
        let mut negative = Compound::new();
        negative.insert(KEY_ENERGY.into(), Tag::Int(-5));
        negative.insert(KEY_ENERGY_EXCESS.into(), Tag::Int(-1));
        assert_eq!(read_energy_store(&negative), EnergyStore::default());
    }

    #[test]
    fn the_summary_line_names_the_visible_energy_and_its_capacity() {
        // The readout's FE segment: the visible charge over the capacity the
        // installed Energy Upgrades give (excess stowed above a shrunken
        // capacity does not show, as upstream's GUI bar does not).
        let store = EnergyStore::new(60_000, 0);
        let lines = describe(
            [401, 100, 0],
            Facing::East,
            true,
            &[],
            None,
            0,
            0,
            store.amount(2),
            energy_capacity(2),
        );
        assert!(lines[0].ends_with("energy 60000/100000 FE"), "{}", lines[0]);
        let lines = describe(
            [401, 100, 0],
            Facing::East,
            false,
            &[],
            None,
            0,
            0,
            store.amount(1),
            energy_capacity(1),
        );
        assert!(lines[0].ends_with("energy 50000/50000 FE"), "{}", lines[0]);
    }

    #[test]
    fn an_energy_output_module_line_names_its_adjacent_target() {
        // A directional module like the Dropper: its line names the block it
        // pushes into, resolved from the router's facing.
        let module = Module::new(ModuleKind::EnergyOutput, Relative::Front, Filter::any());
        let lines = describe(
            [401, 100, 0],
            Facing::East,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 401,100,0: modularrouters:energy_output_module dir=front \
             target=east filter blacklist none"
        );
    }

    #[test]
    fn an_energy_distributor_line_names_its_targets_and_direction() {
        // The compiled energy distributor reads only the direction of its
        // settings (`isPulling`); there is no strategy to name. Its line
        // carries the selected list and push/pull, as the item distributor's
        // does beside its strategy.
        let targets = vec![
            Target::new([440, 100, -5], 2, "minecraft:the_end"),
            Target::new([440, 100, -7], 2, "minecraft:the_end"),
        ];
        let module = Module::new(ModuleKind::EnergyDistributor, Relative::None, Filter::any())
            .with_targets(targets);
        let lines = describe(
            [440, 100, 0],
            Facing::North,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 440,100,0: modularrouters:energy_distributor_module dir=none \
             target=none range=8 targets=440,100,-5|440,100,-7 push filter blacklist none"
        );
    }

    #[test]
    fn an_energy_distributors_targets_and_direction_survive_the_save() {
        // Its selected list and settings ride in the same entry keys as the
        // item Distributor's (`Targets`, `Distributor`): what the tick reads
        // back is what the sneak-clicks chose.
        use crate::runtime::{DistributionStrategy, Distributor};
        let targets = vec![
            Target::new([440, 100, -4], 2, "minecraft:the_end"),
            Target::new([440, 100, -8], 2, "minecraft:the_end"),
        ];
        let module = Module::new(ModuleKind::EnergyDistributor, Relative::None, Filter::any())
            .with_targets(targets.clone())
            .with_distributor(Distributor::new(DistributionStrategy::DEFAULT, true));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::EnergyDistributor);
        assert_eq!(read[0].targets(), targets.as_slice());
        assert!(read[0].distributor().pulling);
    }

    #[test]
    fn a_fluid_tank_round_trips_through_the_saved_compound() {
        // The tank rides beside `energy`/`Modules` as a fluid id string and
        // an amount int: what the tick writes back is what the readout and
        // the FLUIDS handler read. A missing or negative field is empty.
        use crate::runtime::FluidStore;
        let mut nbt = Compound::new();
        write_fluid_store(&mut nbt, &FluidStore::new("minecraft:water", 750));
        assert_eq!(
            read_fluid_store(&nbt),
            FluidStore::new("minecraft:water", 750)
        );
        assert_eq!(read_fluid_store(&Compound::new()), FluidStore::default());
        let mut negative = Compound::new();
        negative.insert(KEY_FLUID.into(), Tag::String("minecraft:water".into()));
        negative.insert(KEY_FLUID_AMOUNT.into(), Tag::Int(-5));
        assert_eq!(read_fluid_store(&negative), FluidStore::default());
        // A save naming more than the tank holds clamps on the read.
        let mut overfull = Compound::new();
        overfull.insert(KEY_FLUID.into(), Tag::String("minecraft:water".into()));
        overfull.insert(KEY_FLUID_AMOUNT.into(), Tag::Int(5_000));
        assert_eq!(
            read_fluid_store(&overfull),
            FluidStore::new("minecraft:water", 1000)
        );
    }

    #[test]
    fn a_fluid_modules_direction_survives_the_save() {
        // `FluidModuleSettings.direction` rides in the module entry beside
        // dir/filter, as the player module's settings do; an entry with no
        // settings reads as the default (to_router).
        use crate::runtime::{FluidSettings, FluidStore};
        let module = Module::new(ModuleKind::Fluid, Relative::Front, Filter::any())
            .with_fluid_settings(FluidSettings::new(false, 0));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::Fluid);
        assert_eq!(read[0].fluid_settings(), FluidSettings::new(false, 0));

        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::FLUID.into()));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let read = read_modules(&nbt);
        assert_eq!(read[0].fluid_settings(), FluidSettings::DEFAULT);

        // The summary segment and the module line name the tank and the
        // module's direction the way the readout's other segments do.
        let lines = describe(
            [421, 100, 0],
            Facing::West,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        let lines = summary_with_fluid(lines, &FluidStore::new("minecraft:water", 1000));
        assert!(
            lines[0].ends_with("fluid minecraft:water 1000/1000 mB"),
            "{}",
            lines[0]
        );
        assert_eq!(
            lines[1],
            "module 0 at 421,100,0: modularrouters:fluid_module dir=front target=west fluid=from_router filter blacklist none"
        );
        let lines = summary_with_fluid(lines, &FluidStore::default());
        assert!(lines[0].ends_with("fluid none 0/1000 mB"), "{}", lines[0]);
    }

    #[test]
    fn a_fluid_modules_two_flags_survive_the_save_and_ride_its_line() {
        // `FluidModuleSettings.force_empty`/`regulate_absolute` ride beside the
        // direction and the cap in the `Fluid` compound; each field defaults on
        // its own (the record codec's `optionalFieldOf`), and the module line
        // names a flag only while it is set.
        use crate::runtime::{FluidSettings, FluidStore};
        let module = Module::new(ModuleKind::Fluid, Relative::Front, Filter::any())
            .with_fluid_settings(FluidSettings::new(true, 0).with_flags(true, true));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read[0].fluid_settings(), module.fluid_settings());

        let lines = describe(
            [421, 100, 0],
            Facing::West,
            false,
            &[read[0].clone()],
            None,
            0,
            0,
            0,
            0,
        );
        let lines = summary_with_fluid(lines, &FluidStore::default());
        assert!(
            lines[1].contains("fluid=to_router force_empty=true regulate_absolute=true"),
            "{}",
            lines[1]
        );

        // A compound naming the flags but no direction keeps them: the
        // direction defaults per field, as the codec's does.
        let mut entry = Compound::new();
        entry.insert(MODULE_ITEM.into(), Tag::String(ModuleKind::FLUID.into()));
        let mut fluid = Compound::new();
        fluid.insert(FLUID_FORCE_EMPTY.into(), Tag::Byte(1));
        entry.insert(MODULE_FLUID.into(), Tag::Compound(fluid));
        let mut nbt = Compound::new();
        nbt.insert(KEY_MODULES.into(), Tag::List(vec![Tag::Compound(entry)]));
        let read = read_modules(&nbt);
        assert!(read[0].fluid_settings().force_empty);
        assert!(!read[0].fluid_settings().regulate_absolute);
        assert!(read[0].fluid_settings().to_router);
    }

    #[test]
    fn a_fluid_module_mk2s_target_and_direction_survive_the_save() {
        // The Mk2's selected block rides the single `Target` entry (its
        // `getMaxTargets` is one, so no list) beside its `Fluid` settings:
        // what the tick reads back is what the sneak-click chose, and its
        // readout line names the block, the reach and the direction.
        use crate::runtime::{FluidSettings, FluidStore};
        let mut module = Module::new(ModuleKind::FluidMk2, Relative::None, Filter::any())
            .with_fluid_settings(FluidSettings::new(false, 0));
        module.target = Some(Target::new([462, 100, -10], 2, "minecraft:the_end"));
        let mut nbt = Compound::new();
        write_modules(&mut nbt, std::slice::from_ref(&module));
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].kind, ModuleKind::FluidMk2);
        assert_eq!(read[0].target, module.target);
        assert_eq!(read[0].fluid_settings(), FluidSettings::new(false, 0));

        let lines = describe(
            [462, 100, 0],
            Facing::North,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        let lines = summary_with_fluid(lines, &FluidStore::new("minecraft:water", 1000));
        assert!(
            lines[0].ends_with("fluid minecraft:water 1000/1000 mB"),
            "{}",
            lines[0]
        );
        assert_eq!(
            lines[1],
            "module 0 at 462,100,0: modularrouters:fluid_module_2 dir=none target=none \
             at=462,100,-10 range=12 fluid=from_router filter blacklist none"
        );
    }

    #[test]
    fn an_activators_readout_names_its_reach_and_default_action() {
        // The Activator's settings live on the module item upstream
        // (`ACTIVATOR_SETTINGS`, default ITEM_OR_BLOCK/LEVEL); this port
        // runs the default, so the readout names the reach and the action
        // the way the module screen's fields would.
        let module = Module::new(ModuleKind::Activator, Relative::Front, Filter::any());
        let lines = describe(
            [482, 100, 0],
            Facing::North,
            false,
            &[module],
            None,
            0,
            0,
            0,
            0,
        );
        assert_eq!(
            lines[1],
            "module 0 at 482,100,0: modularrouters:activator_module dir=front target=north \
             range=5 action=item_or_block filter blacklist none"
        );
    }

    #[test]
    fn a_modules_saved_redstone_mode_survives_the_save() {
        // `ModuleSettings.redstoneBehaviour` rides on the module stack
        // upstream; this port saves it in the module's entry as `Redstone`.
        let mut nbt = Compound::new();
        let module = Module::new(ModuleKind::PullerMk1, Relative::Front, Filter::any())
            .with_redstone(RedstoneBehaviour::High);
        write_modules(&mut nbt, &[module]);
        let read = read_modules(&nbt);
        assert_eq!(read.len(), 1);
        assert_eq!(read[0].redstone(), RedstoneBehaviour::High);
        // The default is not written: an old save reads ALWAYS.
        let mut plain = Compound::new();
        write_modules(
            &mut plain,
            &[Module::new(
                ModuleKind::PullerMk1,
                Relative::Front,
                Filter::any(),
            )],
        );
        let read_plain = read_modules(&plain);
        assert_eq!(read_plain[0].redstone(), RedstoneBehaviour::Always);
    }

    #[test]
    fn a_routers_redstone_mode_rides_its_save_and_survives_the_clamp() {
        // The router's own mode (`ModularRouterBlockEntity.NBT_REDSTONE_MODE`,
        // the router screen's redstone button) is a top-level key of its
        // compound; an absent or unknown name is ALWAYS, as `forValue` reads it.
        let mut nbt = Compound::new();
        assert_eq!(read_router_redstone(&nbt), RedstoneBehaviour::Always);
        nbt.insert(KEY_REDSTONE_MODE.into(), Tag::String("high".into()));
        assert_eq!(read_router_redstone(&nbt), RedstoneBehaviour::High);
        nbt.insert(KEY_REDSTONE_MODE.into(), Tag::String("nonsense".into()));
        assert_eq!(read_router_redstone(&nbt), RedstoneBehaviour::Always);
        // Slice 39's placement clamp drops the transient last-power baseline
        // and keeps the router's mode, so a broken and re-placed router comes
        // back in the mode it was set to.
        nbt.insert(KEY_REDSTONE_MODE.into(), Tag::String("low".into()));
        nbt.insert(KEY_LAST_POWER.into(), Tag::Int(9));
        assert!(clamp_router_save(&mut nbt));
        assert_eq!(read_router_redstone(&nbt), RedstoneBehaviour::Low);
        assert!(!nbt.contains_key(&KEY_LAST_POWER.into()));
    }

    #[test]
    fn a_placed_router_keeps_its_saved_contents_within_its_capacity() {
        // A save from a wider build (or a hand-edited item): twelve modules,
        // one of them with six augment slots, seven upgrade slots, FE and fluid
        // past what the router can hold, and the transient last-power baseline.
        // Placing it must keep the contents and cut them to this router's
        // capacity, as `ModularRouterBlockEntity.loadAdditional` reads each
        // handler through its own limit.
        let mut module_entry = Compound::new();
        module_entry.insert(
            MODULE_ITEM.into(),
            Tag::String(ModuleKind::PullerMk1.item().into()),
        );
        module_entry.insert(MODULE_DIR.into(), Tag::String("front".into()));
        module_entry.insert(MODULE_WHITELIST.into(), Tag::Byte(0));
        module_entry.insert(MODULE_FILTER.into(), Tag::List(Vec::new()));
        let augments: Vec<Tag> = (0..6)
            .map(|_| {
                let mut slot = Compound::new();
                slot.insert(
                    AUGMENT_ITEM.into(),
                    Tag::String(AugmentKind::RangeUp.item().into()),
                );
                slot.insert(AUGMENT_COUNT.into(), Tag::Int(1));
                Tag::Compound(slot)
            })
            .collect();
        module_entry.insert(MODULE_AUGMENTS.into(), Tag::List(augments));
        let mut nbt = Compound::new();
        nbt.insert(
            KEY_MODULES.into(),
            Tag::List(vec![Tag::Compound(module_entry); 12]),
        );
        let mut upgrade = Compound::new();
        upgrade.insert(
            UPGRADE_ITEM.into(),
            Tag::String(UpgradeKind::Energy.item().into()),
        );
        upgrade.insert(UPGRADE_COUNT.into(), Tag::Int(1));
        nbt.insert(
            KEY_UPGRADES.into(),
            Tag::List(vec![Tag::Compound(upgrade); 7]),
        );
        nbt.insert(KEY_ENERGY.into(), Tag::Int(600_000));
        nbt.insert(KEY_FLUID.into(), Tag::String("minecraft:water".into()));
        nbt.insert(KEY_FLUID_AMOUNT.into(), Tag::Int(5_000));
        nbt.insert(KEY_LAST_POWER.into(), Tag::Int(7));

        assert!(
            clamp_router_save(&mut nbt),
            "a save past the router's capacity is clamped"
        );
        let modules = read_modules(&nbt);
        assert_eq!(modules.len(), MODULE_SLOTS, "at most nine modules");
        let Some(Tag::List(entries)) = nbt.get(&KEY_MODULES.into()) else {
            panic!("the clamped save keeps its Modules list");
        };
        let Tag::Compound(first) = &entries[0] else {
            panic!("a module entry is a compound");
        };
        assert_eq!(
            read_augments(first).used(),
            AUGMENT_SLOTS,
            "at most four augments per module"
        );
        assert_eq!(
            read_upgrades(&nbt).used(),
            UPGRADE_SLOTS,
            "at most five upgrade slots"
        );
        let energy = read_energy_store(&nbt);
        let slots = u32::try_from(UPGRADE_SLOTS).expect("five upgrade slots fit in u32");
        assert_eq!(
            energy.stored,
            energy_capacity(slots),
            "the visible FE is the five Energy Upgrades' capacity"
        );
        assert_eq!(
            energy.excess,
            600_000 - energy_capacity(slots),
            "the charge above it is stowed, as the buffer's own excess is"
        );
        assert_eq!(
            read_fluid_store(&nbt).amount(),
            FLUID_TANK_CAPACITY,
            "the tank holds one bucket"
        );
        assert!(
            !nbt.contains_key(&KEY_LAST_POWER.into()),
            "the load resets the redstone edge baseline"
        );

        // A plain router's save carries nothing to clamp and is left untouched.
        let mut plain = Compound::new();
        assert!(!clamp_router_save(&mut plain));
        assert!(
            plain.is_empty(),
            "no empty list is written into a plain save"
        );
    }

    #[test]
    fn a_router_item_carries_its_saved_compound_as_vanilla_block_entity_data() {
        // The payload is vanilla's `minecraft:block_entity_data` component, the
        // one `BlockItem.updateCustomBlockEntityTag` applies on placement, and
        // its `id` must name the block entity type or `TypedEntityData` refuses
        // it. The router's own saved fields travel unchanged.
        let mut nbt = Compound::new();
        nbt.insert(KEY_ENERGY.into(), Tag::Int(1_000));
        let patch = router_patch(&nbt);
        let Some(Tag::Compound(payload)) = patch.get(&BLOCK_ENTITY_DATA.into()) else {
            panic!("the patch has no {BLOCK_ENTITY_DATA}");
        };
        assert_eq!(
            payload.get(&"id".into()),
            Some(&Tag::String(ROUTER_TYPE.into())),
            "TypedEntityData loads a payload only when its id names the block entity"
        );
        assert_eq!(
            payload.get(&KEY_ENERGY.into()),
            Some(&Tag::Int(1_000)),
            "the router's saved fields travel unchanged"
        );
    }

    #[test]
    fn a_router_save_within_its_capacity_is_left_alone() {
        // One module, one Energy Upgrade (50,000 FE), 500 FE and 250 mB held:
        // every handler is inside its limit, so placing it rewrites nothing.
        let mut module_entry = Compound::new();
        module_entry.insert(
            MODULE_ITEM.into(),
            Tag::String(ModuleKind::PullerMk1.item().into()),
        );
        module_entry.insert(MODULE_DIR.into(), Tag::String("front".into()));
        module_entry.insert(MODULE_WHITELIST.into(), Tag::Byte(0));
        module_entry.insert(MODULE_FILTER.into(), Tag::List(Vec::new()));
        let mut upgrade = Compound::new();
        upgrade.insert(
            UPGRADE_ITEM.into(),
            Tag::String(UpgradeKind::Energy.item().into()),
        );
        upgrade.insert(UPGRADE_COUNT.into(), Tag::Int(1));
        let mut nbt = Compound::new();
        nbt.insert(
            KEY_MODULES.into(),
            Tag::List(vec![Tag::Compound(module_entry)]),
        );
        nbt.insert(KEY_UPGRADES.into(), Tag::List(vec![Tag::Compound(upgrade)]));
        nbt.insert(KEY_ENERGY.into(), Tag::Int(500));
        nbt.insert(KEY_ENERGY_EXCESS.into(), Tag::Int(0));
        nbt.insert(KEY_FLUID.into(), Tag::String("minecraft:water".into()));
        nbt.insert(KEY_FLUID_AMOUNT.into(), Tag::Int(250));
        let before = nbt.clone();
        assert!(
            !clamp_router_save(&mut nbt),
            "nothing is past this router's capacity"
        );
        assert_eq!(nbt, before, "a save within capacity is not rewritten");
    }
}
