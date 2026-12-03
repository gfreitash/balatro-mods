# Changelog

All notable changes to the Riosodu Commons shared library will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `create_option_toggle` now accepts an optional `warning` field and renders it as a red info row. Used by QoL Bundle to flag content taken over by another mod.

### Fixed
- `on_game_start` hooks now also run once from `Game:main_menu`, so skipping the intro splash or clearing the EventManager queue no longer drops boot-time work such as config-dependent tooltip swaps.

### Changed
- The Beta badge rendered by `create_option_toggle` is now yellow, so it is no longer confused with the orange "requires restart" badge.

## [2.2.0] - 2026-10-16
### Added
- New debug feature: swap the first card on the shop for a joker (keybind `q`, gated behind debug features). Opens a text prompt for a joker key (with or without the `j_` prefix); leaving it empty swaps in a random joker. The card is replaced in the first slot using the base game's shop reroll pattern, so cost, editions, and shop stickers are applied correctly.

## [2.1.0] - 2026-08-17
### Added
- New debug feature: swap the current ante's boss blind while in the blind selection screen (keybind `b`, gated behind debug features). Opens a text prompt for the boss blind key (with or without the `bl_` prefix) and swaps it using the Director's Cut reroll animation.

## [2.0.0] - 2026-08-17
### Changed
- **BREAKING: Riosodu Commons is no longer a standalone mod.** The `common.json` manifest was removed so the vendored `common/` folder is no longer scanned by Steamodded as a nested mod. This fixes mods being disabled by default on launch when multiple mods bundling the shared library were installed (duplicate mod handling blacklisted the parent mod folder).
- Mods now bootstrap the library themselves via `SMODS.load_file('common/main.lua', mod_id)`. The `RIOSODU_SHARED` global gates initialization: only the first mod to load initializes the library.
- Internal version is now hardcoded in `common/version.lua` (exposed as `RIOSODU_SHARED.version`) for easier debugging, replacing the manifest version.
- Shared config is now loaded from `common/config.lua` and persisted to `config/riosodu_shared.jkr` directly, replacing the Steamodded mod config system (same save file name, so existing settings carry over). Use `RIOSODU_SHARED.save_config()` instead of `SMODS.save_mod_config`.
- Removed the shared debug settings tab (`ui/tabs.lua`) that previously lived in the standalone mod's config tab.
- Manifest `dependencies` entries for `riosodu_shared` were removed from all dependent mods.

## [1.3.0] - 2025-09-29
### Added
- Added `get_interest_base()` function with fallback logic for missing interest_base values
- Added consumable `c` keybind to add consumables by key, similar with joker and voucher inputs
- Added hand and discard keybinds, `h` and `d`, to add hands and discards
- Added random joker functionality with `J` keybind (moved from black-seal mod to commons)

### Changed
- Updated joker textbox keybind from `f10` to `j`
- Updated voucher textbox keybind from `f11` to `v`

### Fixed
- Updated interest system patches to use `get_interest_base()` function instead of direct access

## [1.2.4] - 2025-09-23
### Added
- **Talisman mod compatibility**:
  - Added `talisman_present()` function to detect if Talisman mod is loaded
  - Added `wrap_num()` function to wrap numbers in Big numbers when Talisman is present
  - Added new math comparison functions (`math.le`, `math.lt`, `math.ge`, `math.gt`, `math.eq`) that work with both regular numbers and Talisman's Big numbers, without knowing which is in use
  - Updated interest calculation in Lovely Injector patches to use Talisman-compatible math functions

### Fixed
  - Fixed the common lovely patches not applying correctly

## [1.2.3] - 2025-09-01

### Fixed
- Bump to undo the last patch release

## [1.2.1] - 2025-09-01

### Fixed
- Fixed dependency requirement spacing in sync-versions.sh script (added space after >=)

## [1.2.0] - 2025-09-01

### Added
- **Enhanced debug utilities**:
  - `add_joker_and_modify_cards()` function for comprehensive card manipulation during testing and debugging
  - `print_table()` function with configurable depth and circular reference detection for better debugging output
  - Interactive joker input textbox system (F10 key) for adding jokers by key during debugging
  - Visual "nope" animation for failed debug operations
- **Localization system improvements**:
  - New `on_localization_reload` hook system for dynamic localization updates without game restart
  - Override system for `init_localization()` function to trigger custom localization hooks
- **Enhanced UI components**:
  - `requires_restart` option for configuration toggles with visual warning indicator
  - Automatic localized warning text for settings that require game restart
- **Core infrastructure additions**:
  - `RIOSODU_SHARED.original` namespace for storing original function references safely
  - `overrides.lua` system for global function overrides with proper chaining
  - `utils/utils.lua` include structure prepared for future utility expansions
- **Interest system rebalancing** (moved from rebalanced-stakes):
  - Interest calculation now starts at $1 instead of $5 (configurable via `interest_base = 5`)
  - Interest calculations now use dynamic `interest_base` instead of hardcoded values
  - Seed Money and Money Tree vouchers maintain same effective interest caps but use new calculation system
  - Comprehensive Lovely Injector patches for interest system modifications

### Changed
- **Hook system expansion**: Extended hooks table to include `on_localization_reload` events alongside existing `on_game_start`
- **Game start detection**: Improved hook trigger condition from `G.STATE == G.STATES.MENU` to `G.STAGE == G.STAGES.MAIN_MENU` for more reliable game state detection
- **Initialization order**: Added `overrides.lua` loading after hook system setup to ensure proper override chaining

## [1.1.0] - 2025-07-07
### Added
- Compatibility layer for SMODS GUI dynamic area

### Changed
- Updated `RIOSODU_SHARED.UIDEF.create_option_box` to use have a bigger padding and emboss

## [1.0.5] - 2025-06-17
This is a patch release to force update the dependent mods to ensure the use of the new `latest` syntax after CI fix.

## [1.0.4] - 2025-06-17
This is a patch release to force update the dependent mods to ensure the use of the new `latest` syntax.

## [1.0.3] - 2025-06-07
This is a patch release to force update the dependent mods to ensure the correct dependency syntax.

## [1.0.2] - 2025-06-06
This is a patch release to force update the dependent mods to ensure the CI is working correctly.

## [1.0.1] - 2025-06-06
This is a patch release to force update the dependent mods to ensure the CI is working correctly.

## [1.0.0] - 2025-06-05

This is the initial versioned release of the Riosodu Commons shared library, consolidating features developed across several mods.

### Added

-   **Event Hook System**
    -   Introduced a simple event hook system (`RIOSODU_SHARED.hooks`).
    -   Added an `on_game_start` hook, allowing mods to safely run code once the game's main menu is loaded.

-   **Mod Utilities**
    -   Added the `RIOSODU_SHARED.include_mod_file` utility function to provide a standardized way for mods to load their own Lua files.

-   **Centralized Debug System**
    -   Created a shared debug system (`debug.lua`) with a central logger (`RIOSODU_SHARED.utils.sendDebugMessage`) and keybind registration (`RIOSODU_SHARED.debug.register_keybind`).
    -   Added a shared configuration file (`config.lua`) to enable or disable debug features globally across all dependent mods.

-   **Shared UI Components**
    -   Created a reusable settings tab (`ui/tabs.lua`) to display and manage the shared debug configuration options.
    -   Extracted and centralized a UI component library (`ui/components.lua`) with helper functions for creating standard option boxes, toggles, and sliders.

-   **Core Library Structure**
    -   Established the core initialization logic (`main.lua`) and manifest (`common.json`) for the shared library.
    -   Created the initial `_common/README.md` to document the library's purpose and structure.

### Changed

-   **Debug Logger Improvement**
    -   Improved the `sendDebugMessage` function by making the `mod_id` parameter optional and improving the argument order for better usability.

-   **Load Priority**
    -   Set the mod `priority` to `-1` in `common.json` to ensure the shared library always loads before any dependent mods, preventing initialization errors.
