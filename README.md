# Litematica

A Torch client mod that brings Litematica-style area selections and schematic placement to compatible Minecraft clients.

Litematica for Torch provides block selections, `.litematic`, `.schem`, and legacy `.schematic` loading, ghost previews, material lists, block swapping, and two ways to build a placed schematic.

## Features

- Create and manage one or more area-selection boxes
- Load `.litematic`, Sponge `.schem`, and legacy `.schematic` files
- Place and move a schematic relative to the player's position
- Preview placement as ghost blocks
  - Missing blocks are transparent
  - Incorrect blocks are highlighted red
- Count required materials against the player's inventory
- Swap schematic block types, replace blocks with air, or preserve world blocks
- Build through operator commands (`/fill` and `/setblock`)
- Build by hand through the client AutoBuild system
- Save selections and placements per server
- Legacy block-state conversion for pre-1.13 `.schematic` files

## Requirements

- A Torch-compatible Minecraft client
- File access permission enabled for the mod
- Operator level 2 or higher for command-based building

Command building sends `/fill` and `/setblock` commands as the player. The server or network may still refuse commands that require insufficient permissions.

## Installation

1. Install the mod on a Torch-compatible Minecraft client.
2. Copy this repository or its generated mod package into the client's mods directory.
3. Start the client and enable **Litematica** in the Mods menu.

## Usage

### Open the menu

Press **M** by default, or use the **Menu** button in the mod settings.

The menu is organized into:

- **Schematic** — load, move, remove, inspect, swap, or build a placement
- **Selection** — create, rename, save, clear, or count boxes
- **Display** — toggle the materials HUD

### Create a selection

1. Hold the configured tool item.
2. Right-click a block to set corner 1.
3. Sneak-right-click a block to set corner 2.
4. Open the Litematica menu and select **Boxes**.

The default tool is `minecraft:stick`, and the default reach is 128 blocks. Both can be changed in the mod settings.

Hold **Left Alt** and use the mouse wheel to nudge the selected box or schematic placement along the axis you are looking.

### Load a schematic

Select **Load...** in the Schematic section and choose a supported file:

- `.litematic`
- `.schem`
- `.schematic`

The selected file is copied into the mod data's `schematics` directory and placed at your current position.

## Configuration

| Setting | Default | Description |
| --- | --- | --- |
| Menu key | `M` | Opens the Litematica menu |
| Tool | `minecraft:stick` | Item used to set selection corners |
| Nudge | `Left Alt` | Enables mouse-wheel nudging |
| Reach | `128` | Maximum tool reach |
| X-ray | Off | Allows the selection tool to reach through walls |
| Ghosts | On | Displays ghost blocks |
| Light blocks | Off | Treats schematic light blocks as air when disabled |
| Opacity | `50%` | Ghost-block opacity |
| Chunks | `8` | Chunk radius around the player that renders ghosts |
| HUD | On | Displays remaining materials |
| Scan | `2000` | Blocks counted per tick for selection material lists |
| Rate | `10/s` | Commands sent per second for command building |

## Building

### With commands

Command building requires operator permissions. It plans `/fill` and `/setblock` commands, merges repeated blocks into larger `/fill` boxes where possible, and sends commands at the configured rate.

Because this mode modifies blocks directly, use it only on worlds where command building is allowed.

### By hand

Hand building uses Torch's AutoBuild integration. Ghost blocks must be enabled, and the player must have the required blocks in their inventory.

The hand builder can:

- Place missing blocks
- Break incorrect blocks
- Pause and resume
- Report missing inventory items

Hand-building behavior can also be controlled through the client's AutoBuild settings.

## Material lists

Material lists are available for both selections and placed schematics. Counts are converted to item IDs and compared with the player's inventory.

Selection scans are limited to 4 million blocks. Large selections should be divided into smaller boxes.

The materials HUD is shown in the top-right of the screen and can be moved or hidden through the client's HUD editor.

## Data files

By default, the mod stores data under the mod-data directory:

```text
mod-data/litematica/
├── schematics/                  # Imported schematic files
├── current/<server>.json        # Current selection for each server
├── current/<server>.placement.json
└── saved/*.json                 # Named saved selections
```

File access permission is required for schematic import, selections, and saved placements.

## Repository layout

```text
init.lua           Mod entry point, settings, events, and rendering loop
menu.lua           Menu screens and user actions
place.lua          Schematic loading, placement state, and material counting
litematic.lua      .litematic parser
sponge.lua         Sponge .schem parser
mcedit.lua         Legacy .schematic conversion
legacy_blocks.lua  Legacy block-state definitions
sel.lua            Selection boxes and nudging
view.lua           Selection render nodes
ghost.lua          Ghost-region creation and statistics
mats.lua           Selection material counting and inventory comparison
hud.lua            Material HUD
build.lua          Command-based schematic builder
handbuild.lua      AutoBuild integration
swap.lua           Block replacement and state mapping
store.lua          Per-server and named selection persistence
state.lua          Shared runtime state
mod.json           Torch mod metadata
```

## Development

This project is a Lua mod for the Torch client API. There is no standalone build system or conventional test runner in the repository.

The main mod entry point is `init.lua`. It registers the mod, settings, panels, and event handlers, and then routes work to the modules listed above.

## License

No license file is currently included in this repository. The licensing terms are therefore not defined here.
