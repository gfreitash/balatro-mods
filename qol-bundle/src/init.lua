---@diagnostic disable: duplicate-set-field

-- src/init.lua

-- mod globals
--- @class QOL_BUNDLE
--- @field mod_id string The ID of the mod
--- @field mod Mod The mod object from SMODS
--- @field config QOL_BUNDLE.Config The mod's configuration loaded from config.lua
--- @field state table A table to hold the mod's runtime state
--- @field utils table A table for utility functions
--- @field callbacks table A table for callback functions
--- @field original table A table for storing original functions or values before overrides
--- @field debug table A table for debug-specific functions/data
--- @field UI table A table for UI related functions/definitions
--- @field include fun(filename: string): nil A function to include other Lua files from the mod directory
QOL_BUNDLE = {} ---@type QOL_BUNDLE


-- Initialize the mod
QOL_BUNDLE.init = function(self)
  -- initialize globals/subtables
  self.state = {}
  self.utils = {}
  self.ownership = { entries = {}, warned = {} } -- Tracks which centers our takeovers still own
  self.callbacks = {} -- Table to store callback functions
  self.original = {} -- Table to store original functions or values before overrides
  self.debug = {}    -- Namespace for debug functions
  self.UI = {}       -- Namespace for UI related functions/definitions
  self.wildcard_debuff_check = false -- Signals a boss suit-debuff check to Card:is_suit

  -- Link to the SMODS mod object and its config
  self.mod = SMODS.current_mod
  self.mod_id = self.mod.id
  self.config = self.mod.config -- Link config for easy access

  -- Initialize cycle config values based on loaded config
  -- wheel_of_fortune_value is 3 by default
  self.config.wheel_of_fortune_value = self.config.wheel_of_fortune_value or 4
  -- Since our values match their indices in the options array {1, 2, 3, 4},
  -- we can use the value directly as the index
  self.wheel_of_fortune_current_option = self.config.wheel_of_fortune_value
  self.wheel_of_fortune_current_option_val = self.config.wheel_of_fortune_value

  -- eight_ball_joker_value is 3 by default
  self.config.eight_ball_joker_value = self.config.eight_ball_joker_value or 3
  -- Since our values match their indices in the options array {1, 2, 3, 4},
  -- we can use the value directly as the index
  self.eight_ball_joker_current_option = self.config.eight_ball_joker_value
  self.eight_ball_joker_current_option_val = self.config.eight_ball_joker_value

  -- space_joker_value is 3 by default
  self.config.space_joker_value = self.config.space_joker_value or 3
  -- Since our values match their indices in the options array {1, 2, 3, 4},
  -- we can use the value directly as the index
  self.space_joker_current_option = self.config.space_joker_value
  self.space_joker_current_option_val = self.config.space_joker_value

  -- yorick_multiplier_value is 1.23 by default
  self.config.yorick_multiplier_value = self.config.yorick_multiplier_value or 1.23
  -- Map the multiplier value to the option index in the options array
  local yorick_options = {1, 1.23, 1.25, 1.5, 1.75, 2, 2.5, 3}
  for i, value in ipairs(yorick_options) do
    if value == self.config.yorick_multiplier_value then
      self.yorick_current_option = i
      self.yorick_current_option_val = value
      break
    end
  end
  -- Fallback if value not found in options
  if not self.yorick_current_option then
    self.yorick_current_option = 2  -- Default to 1.23
    self.yorick_current_option_val = 1.23
  end
end

-- Run the initialization function
QOL_BUNDLE:init()
-- Bootstrap the shared library (idempotent: only the first mod to load initializes it)
local common_chunk = SMODS.load_file('common/main.lua', QOL_BUNDLE.mod_id)
if common_chunk then common_chunk() end
-- Load config and re-acquire ownership
QOL_BUNDLE.config = SMODS.load_mod_config(QOL_BUNDLE.mod) or QOL_BUNDLE.config -- Ensure config is loaded before UI
QOL_BUNDLE.mod.config = QOL_BUNDLE.config -- Re-link config to mod object to maintain ownership
-- Include other core modules
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/utils.lua") -- Utility functions (needed by content files)
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/main.lua") -- Main mod logic
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/overrides.lua") -- Function overrides
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/ui/vertical_tabs.lua") -- Vertical tab/scroll layout helpers
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/ui/tabs.lua") -- UI definitions
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/debug.lua") -- Debug functions

-- Dynamically load all content modifications
local content_files_loaded = RIOSODU_SHARED.load_directory_recursive(
    QOL_BUNDLE.mod_id,
    "src/content",
    {
        exclude_patterns = {"init.lua"},
        sort = true,
        on_error = "log"
    }
)
RIOSODU_SHARED.utils.sendDebugMessage(
    string.format("Loaded %d content files from src/content/", content_files_loaded)
)

-- Optional Joker Display integration. Loaded after content so ownership
-- tracking is populated before definitions are reconciled.
RIOSODU_SHARED.include_mod_file(QOL_BUNDLE.mod_id, "src/integrations/joker_display.lua")

-- SMODS Hooks
SMODS.current_mod.config_tab = function()
  return QOL_BUNDLE.UI.createConfigTab()
end


QOL_BUNDLE.debug.register_debug_keybinds()

-- Integration tests, loaded only when the BalatroIntegration framework is
-- installed (development/local only; never shipped to users)
if next(SMODS.find_mod("Integration")) then
  local tests_chunk = SMODS.load_file("tests.lua", QOL_BUNDLE.mod_id)
  if tests_chunk then tests_chunk() end
end

RIOSODU_SHARED.utils.sendDebugMessage("QoL Bundle initialization complete.")
