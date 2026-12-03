-- QoL Bundle/src/ui/tabs.lua
--
-- Config menu definition. Categories mirror the README: Jokers, Tarot Cards,
-- Spectral Cards, Vouchers and Misc. The menu is rendered as vertical tabs
-- (see ui/vertical_tabs.lua); long categories scroll instead of paginating.

QOL_BUNDLE.UI = QOL_BUNDLE.UI or {}

QOL_BUNDLE.UI.config_content_max_height = 6.9
QOL_BUNDLE.UI.config_content_width = 11.8
QOL_BUNDLE.UI.last_config_tab = QOL_BUNDLE.UI.last_config_tab or "jokers"
QOL_BUNDLE.UI.active_config_section = nil
QOL_BUNDLE.UI.config_child_button_height = 0.55
QOL_BUNDLE.UI.config_child_button_width = 2.55
QOL_BUNDLE.UI.config_child_button_scale = 0.26

-- Adds a conflict warning when an enabled option no longer owns one of the
-- centers it reworks. The warning is resolved each time the config tab opens.
local function create_qol_option_toggle(args)
    local warning = QOL_BUNDLE.utils.get_ownership_warning(args.ref_value)
    if warning then
        args.warning = warning
    end
    return RIOSODU_SHARED.UIDEF.create_option_toggle(args)
end

--- @param key string|nil
--- @return string|table|nil
local function loc(key)
    if not key then
        return nil
    end
    return G.localization.misc.dictionary[key] or key
end

--- Split long plain-text lines so the config content keeps a stable width.
--- Text with formatting tags is left alone: wrapping could split a colour tag.
--- @param text string
--- @param max_chars integer
--- @return string[]|nil
local function wrap_plain_text(text, max_chars)
    if type(text) ~= "string" or #text <= max_chars or text:find("{", 1, true) then
        return nil
    end
    if SMODS.smart_line_splitter then
        return SMODS.smart_line_splitter(text, max_chars)
    end
    return nil
end

--- @param info string|table|nil
--- @return string|table|nil
local function wrap_info(info)
    if type(info) == "string" then
        return wrap_plain_text(info, 100) or info
    elseif type(info) == "table" then
        local wrapped = {}
        for _, line in ipairs(info) do
            local split = wrap_plain_text(line, 100)
            if split then
                for _, part in ipairs(split) do
                    wrapped[#wrapped + 1] = part
                end
            else
                wrapped[#wrapped + 1] = line
            end
        end
        return wrapped
    end
    return info
end

--- Shrink long option labels a little instead of letting them widen the tab.
--- @param text string|table|nil
--- @return number
local function label_scale_for(text)
    if type(text) ~= "string" then
        return 0.4
    end
    local length = #text
    if length > 44 then
        return 0.3
    elseif length > 36 then
        return 0.33
    elseif length > 30 then
        return 0.36
    end
    return 0.4
end

--- @param ref_value string
--- @return string
local function default_label_key(ref_value)
    return "qolb_" .. ref_value:gsub("_enabled$", "") .. "_label"
end

--- @param ref_value string
--- @return string
local function default_info_key(ref_value)
    return "qolb_" .. ref_value:gsub("_enabled$", "") .. "_info"
end

--- Describe a config toggle.
--- @param ref_value string
--- @param opts table|nil
--- @return table
local function toggle(ref_value, opts)
    opts = opts or {}
    return {
        key = ref_value,
        label = opts.label or default_label_key(ref_value),
        info = opts.info ~= false and (opts.info or default_info_key(ref_value)) or nil,
        info_paperback = opts.info_paperback,
        beta = opts.beta,
        -- Most features are applied at load via take_ownership; opt out only
        -- for the handful that are safe to toggle live.
        restart = opts.restart ~= false,
        toggle_callback = opts.toggle_callback,
        cycle = opts.cycle,
    }
end

--- Describe an option cycle attached to a toggle.
--- @param args table
--- @return table
local function option_cycle(args)
    return {
        options = args.options,
        callback = args.callback,
        current = args.current,
        value = args.value,
        colour = args.colour,
    }
end

local JOKER_OPTIONS = {
    {
        id = "chances",
        label = "qolb_section_chances",
        short_label = "qolb_section_chances_short",
        options = {
            toggle("eight_ball_joker_enabled", {
                restart = false,
                cycle = option_cycle({
                    options = { 1, 2, 3, 4 },
                    callback = "qol_bundle_eight_ball_joker_callback",
                    current = "eight_ball_joker_current_option",
                    value = "eight_ball_joker_current_option_val",
                    colour = G.C.RED,
                }),
            }),
            toggle("space_joker_enabled", {
                beta = true,
                cycle = option_cycle({
                    options = { 1, 2, 3, 4 },
                    callback = "qol_bundle_space_joker_callback",
                    current = "space_joker_current_option",
                    value = "space_joker_current_option_val",
                    colour = G.C.RED,
                }),
            }),
            toggle("steel_joker_enabled", { beta = true }),
            toggle("erosion_xmult_enabled"),
            toggle("loyalty_card_scaling_enabled", { beta = true }),
            toggle("yorick_multiplier_enabled", {
                cycle = option_cycle({
                    options = { 1, 1.23, 1.25, 1.5, 1.75, 2, 2.5, 3 },
                    callback = "qol_bundle_yorick_callback",
                    current = "yorick_current_option",
                    value = "yorick_current_option_val",
                    colour = G.C.XMULT,
                }),
            }),
        },
    },
    {
        id = "rarity",
        label = "qolb_section_rarity",
        short_label = "qolb_section_rarity_short",
        options = {
            toggle("baron_uncommon_enabled"),
            toggle("mime_rare_enabled"),
            toggle("dna_uncommon_enabled", { beta = true }),
            toggle("pareidolia_common_enabled", { beta = true }),
            toggle("ceremonial_dagger_common_enabled"),
            toggle("mail_in_rebate_uncommon_enabled"),
            toggle("cloud_9_common_enabled"),
            toggle("fortune_teller_cheaper_enabled"),
            toggle("nerf_hanging_chad_enabled"),
        },
    },
    {
        id = "reworks",
        label = "qolb_section_reworks",
        short_label = "qolb_section_reworks_short",
        options = {
            toggle("hit_the_road_joker_enabled"),
            toggle("square_joker_enabled"),
            toggle("flower_pot_wildcard_enabled"),
            toggle("satellite_joker_enabled"),
            toggle("splash_joker_retrigger_enabled"),
            toggle("castle_checkered_enabled"),
            toggle("stone_joker_mult_enabled"),
            toggle("marble_joker_rework_enabled", { beta = true }),
            toggle("seance_rework_enabled", { beta = true }),
            toggle("caino_rework_enabled", { beta = true }),
            toggle("onyx_agate_enabled", { beta = true }),
            toggle("matador_rework_enabled", { beta = true }),
            toggle("red_card_rework_enabled", { beta = true }),
            toggle("bull_buff_enabled", { beta = true }),
            toggle("mr_bones_rework_enabled", { beta = true }),
        },
    },
}

QOL_BUNDLE.UI.config_tabs = {
    {
        id = "jokers",
        label = "qolb_tab_jokers",
        sections = JOKER_OPTIONS,
    },
    {
        id = "tarot",
        label = "qolb_tab_tarot",
        sections = {
            {
                options = {
                    toggle("wheel_of_fortune_enabled", {
                        label = "qolb_wheel_fortune_label",
                        info = "qolb_wheel_fortune_info",
                        restart = false,
                        cycle = option_cycle({
                            options = { 1, 2, 3, 4 },
                            callback = "qol_bundle_wheel_callback",
                            current = "wheel_of_fortune_current_option",
                            value = "wheel_of_fortune_current_option_val",
                            colour = G.C.RED,
                        }),
                    }),
                    toggle("lovers_two_cards_enabled", { beta = true }),
                    toggle("strength_two_cards_enabled", { beta = true }),
                },
            },
        },
    },
    {
        id = "spectral",
        label = "qolb_tab_spectral",
        sections = {
            {
                options = {
                    toggle("sigil_control_enabled"),
                    toggle("ouija_control_enabled"),
                    toggle("spectral_seal_clip_enabled", {
                        beta = true,
                        info_paperback = "qolb_spectral_seal_clip_info_paperback",
                    }),
                    toggle("wraith_rework_enabled", { beta = true }),
                    toggle("ankh_rework_enabled", { beta = true }),
                    toggle("hex_rework_enabled", { beta = true }),
                },
            },
        },
    },
    {
        id = "vouchers",
        label = "qolb_tab_vouchers",
        sections = {
            {
                options = {
                    toggle("planet_merchant_rework_enabled", { beta = true }),
                    toggle("enhanced_magic_trick_enabled", {
                        info_paperback = "qolb_enhanced_magic_trick_info_paperback",
                    }),
                    toggle("new_illusion_enabled"),
                },
            },
        },
    },
    {
        id = "misc",
        label = "qolb_tab_misc",
        sections = {
            {
                options = {
                    toggle("joker_max_enabled", {
                        label = "qolb_shop_size_label",
                        info = "qolb_shop_size_info",
                        restart = false,
                    }),
                    toggle("wildcard_fix_enabled", {
                        restart = false,
                        info_paperback = "qolb_wildcard_fix_info_paperback",
                    }),
                    toggle("unweighted_editions_enabled", { restart = false }),
                    toggle("interest_on_skip_enabled", {
                        toggle_callback = QOL_BUNDLE.funcs.apply_interest_on_skip_override,
                    }),
                    toggle("joker_display_support_enabled"),
                },
            },
        },
    },
}

--- @param label_key string
--- @return table
local function build_section_header(label_key)
    return {
        n = G.UIT.R,
        config = { align = "cm", padding = 0.08, minh = 0.4, colour = G.C.CLEAR },
        nodes = {
            {
                n = G.UIT.T,
                config = {
                    text = loc(label_key),
                    scale = 0.4,
                    colour = G.C.GOLD,
                    shadow = true,
                },
            },
        },
    }
end

--- Insert a row into the toggle's info group, before the first badge row.
--- Falls back to the end of the info group when there are no badges.
--- @param toggle table
--- @param node table
--- @return boolean
local function insert_before_badges(toggle, node)
    local info_group = toggle and toggle.nodes and toggle.nodes[2]
    local rows = info_group and info_group.nodes
    if not rows then
        return false
    end

    for i, row in ipairs(rows) do
        local text = row.nodes and row.nodes[1] and row.nodes[1].config
        if text and text.scale == 0.25 then
            table.insert(rows, i, node)
            return true
        end
    end

    rows[#rows + 1] = node
    return true
end

--- Insert a small visual gap before the beta/restart badges so they do not
--- read as another info line. The shared component groups text rows and
--- badges together; info rows use scale 0.3 and badges use scale 0.25.
--- @param toggle table
local function space_badges(toggle)
    local info_group = toggle and toggle.nodes and toggle.nodes[2]
    local rows = info_group and info_group.nodes
    if not rows then
        return
    end

    for i, row in ipairs(rows) do
        local text = row.nodes and row.nodes[1] and row.nodes[1].config
        if text and text.scale == 0.25 then
            table.insert(rows, i, {
                n = G.UIT.R,
                config = { align = "cm", minh = 0.12 },
                nodes = {},
            })
            return
        end
    end
end

--- @param entry table
--- @return table
local function build_option_box(entry)
    local info_key = entry.info
    if entry.info_paperback and PB_UTIL and loc(entry.info_paperback) then
        info_key = entry.info_paperback
    end

    local label_text = loc(entry.label)
    local info_text = wrap_info(info_key and loc(info_key) or nil)

    local toggle = create_qol_option_toggle({
        ref_table = QOL_BUNDLE.config,
        ref_value = entry.key,
        label = label_text,
        label_scale = label_scale_for(label_text),
        info = info_text,
        requires_restart = entry.restart,
        beta = entry.beta,
        callback = entry.toggle_callback,
    })

    local nodes = { toggle }

    local cycle = entry.cycle
    if cycle then
        local cycle_node = create_option_cycle({
            colour = cycle.colour or G.C.RED,
            options = cycle.options,
            opt_callback = cycle.callback,
            current_option = QOL_BUNDLE[cycle.current] or 1,
            current_option_val = QOL_BUNDLE[cycle.value],
            scale = 0.75,
        })
        -- The chance picker belongs with the option, between its description
        -- and the beta/restart badges, not after the whole card.
        if not insert_before_badges(toggle, cycle_node) then
            nodes[#nodes + 1] = cycle_node
        end
    end

    space_badges(toggle)

    local box = RIOSODU_SHARED.UIDEF.create_option_box(nodes)
    -- Keep every card the same width as the content area. Without this the
    -- cards shrink-wrap their text, so short tabs look narrow next to long
    -- ones (Spectral used to be the only full-width tab).
    box.config.minw = QOL_BUNDLE.UI.config_content_width - 0.2
    box.config.maxw = QOL_BUNDLE.UI.config_content_width - 0.2
    return box
end

--- @param tab table
--- @param id string|nil
--- @return table|nil
function QOL_BUNDLE.UI.findConfigSection(tab, id)
    if not id then
        return nil
    end
    for _, section in ipairs(tab.sections or {}) do
        if section.id == id then
            return section
        end
    end
    return nil
end

--- A tab is filterable only when at least two of its sections have an id and
--- a label (single-section tabs keep their existing layout).
--- @param tab table
--- @return boolean
function QOL_BUNDLE.UI.hasConfigSections(tab)
    local count = 0
    for _, section in ipairs(tab.sections or {}) do
        if section.id and section.label then
            count = count + 1
        end
    end
    return count >= 2
end

--- @param tab table
--- @param active_section string|nil
--- @return table[]
function QOL_BUNDLE.UI.getConfigSections(tab, active_section)
    local section = QOL_BUNDLE.UI.findConfigSection(tab, active_section)
    if section then
        return { section }
    end
    return tab.sections or {}
end

--- Build the content for a single category tab.
--- @param tab table
--- @param active_section string|nil
--- @return table
function QOL_BUNDLE.UI.buildConfigTab(tab, active_section)
    local nodes = {}

    for _, section in ipairs(QOL_BUNDLE.UI.getConfigSections(tab, active_section)) do
        local filtered = active_section and section.id == active_section
        if section.label and not filtered then
            nodes[#nodes + 1] = build_section_header(section.label)
        end
        for _, entry in ipairs(section.options or {}) do
            nodes[#nodes + 1] = build_option_box(entry)
        end
    end

    return {
        n = G.UIT.ROOT,
        config = { align = "tl", colour = G.C.BLACK, padding = 0.05 },
        nodes = {
            {
                n = G.UIT.C,
                config = {
                    align = "tl",
                    padding = 0.05,
                    minw = QOL_BUNDLE.UI.config_content_width - 0.2,
                    maxw = QOL_BUNDLE.UI.config_content_width - 0.2,
                },
                nodes = nodes,
            },
        },
    }
end

--- Build the vertical tab column. Only the active tab with subsections gets
--- its blue child filter buttons, inserted directly below that tab.
--- @param tabs table[]
--- @param current_id string|nil
--- @param active_section string|nil
--- @param tab_width number|nil
--- @param text_scale number|nil
--- @return table
function QOL_BUNDLE.UI.buildTabButtonList(tabs, current_id, active_section, tab_width, text_scale)
    local current = nil
    for _, tab in ipairs(tabs or {}) do
        if tab.id == current_id then
            current = tab
            break
        end
    end

    local rows = {}
    for _, tab in ipairs(tabs or {}) do
        local chosen = current and tab.id == current.id
        rows[#rows + 1] = {
            n = G.UIT.R,
            config = { align = "cm" },
            nodes = {
                UIBox_button({
                    id = "qolb_config_tab_but_" .. tab.id,
                    ref_table = tab,
                    button = "qol_bundle_change_config_tab",
                    label = { localize(tab.label) },
                    minh = 0.8,
                    minw = tab_width or 3.2,
                    col = true,
                    scale = text_scale or 0.36,
                    chosen = chosen and "vert" or nil,
                }),
            },
        }

        if chosen and QOL_BUNDLE.UI.hasConfigSections(tab) then
            rows[#rows + 1] = {
                n = G.UIT.R,
                config = { align = "cm", minh = 0.08 },
                nodes = {},
            }

            for _, section in ipairs(tab.sections or {}) do
                if section.id and section.label then
                    rows[#rows + 1] = {
                        n = G.UIT.R,
                        config = { align = "cl", padding = 0.02 },
                        nodes = {
                            { n = G.UIT.C, config = { minw = 0.35 }, nodes = {} },
                            UIBox_button({
                                id = "qolb_config_section_but_" .. tab.id .. "_" .. section.id,
                                ref_table = { tab_id = tab.id, section_id = section.id },
                                button = "qol_bundle_change_config_section",
                                label = { localize(section.short_label or section.label) },
                                minh = QOL_BUNDLE.UI.config_child_button_height,
                                minw = QOL_BUNDLE.UI.config_child_button_width,
                                col = true,
                                scale = QOL_BUNDLE.UI.config_child_button_scale,
                                colour = G.C.BLUE,
                                chosen = (active_section == section.id) and "vert" or nil,
                                focus_args = { nav = "wide" },
                            }),
                        },
                    }
                end
            end

            rows[#rows + 1] = {
                n = G.UIT.R,
                config = { align = "cm", minh = 0.08 },
                nodes = {},
            }
        end
    end

    return {
        n = G.UIT.ROOT,
        config = { align = "tl", colour = G.C.CLEAR, padding = 0.05 },
        nodes = rows,
    }
end

--- Build the complete config tab.
--- @return table
function QOL_BUNDLE.UI.createConfigTab()
    QOL_BUNDLE.UI.active_config_section = nil
    return {
        n = G.UIT.ROOT,
        config = { align = "tl", colour = G.C.BLACK, r = 0.1, padding = 0.1 },
        nodes = {
            QOL_BUNDLE.UI.createVerticalTabs({
                tabs = QOL_BUNDLE.UI.config_tabs,
                current_id = QOL_BUNDLE.UI.last_config_tab,
                max_content_height = QOL_BUNDLE.UI.config_content_max_height,
                content_width = QOL_BUNDLE.UI.config_content_width,
                tab_width = 3.2,
                text_scale = 0.36,
            }),
        },
    }
end

--- Flat list of toggle keys, used by the config UI tests.
--- @return string[]
function QOL_BUNDLE.UI.getConfigToggleKeys()
    local keys = {}
    for _, tab in ipairs(QOL_BUNDLE.UI.config_tabs or {}) do
        for _, section in ipairs(tab.sections or {}) do
            for _, entry in ipairs(section.options or {}) do
                keys[#keys + 1] = entry.key
            end
        end
    end
    return keys
end
