-- QoL Bundle/src/ui/vertical_tabs.lua
--
-- Small layout helpers for the config menu:
--  * a left column of vertical tab buttons with a content area on the right;
--  * content that shrinks to its own height and scrolls only when it exceeds
--    the configured viewport.
--
-- The heavy lifting is done by Steamodded: `SMODS.UIScrollBox` plus the
-- `no_overflow`/`maxh` engine patches introduced in 26.829. This file only
-- wraps that API so the config tab does not need to know about it.

QOL_BUNDLE.UI = QOL_BUNDLE.UI or {}

--- Find a tab by id, falling back to the first one.
--- @param tabs table[]
--- @param id string|nil
--- @return table|nil
local function find_tab(tabs, id)
    for _, tab in ipairs(tabs or {}) do
        if tab.id == id then
            return tab
        end
    end
    return tabs and tabs[1] or nil
end

--- Wrap a UI definition in a viewport that sizes to its content up to
--- `args.max_height` and gets a scrollbar when the content is taller.
--- @param args { definition: table, max_height: number|nil, width: number|nil }
--- @return table
function QOL_BUNDLE.UI.createAutoSizedContent(args)
    args = args or {}
    local definition = args.definition
    local max_height = args.max_height or 6.9
    local width = args.width or QOL_BUNDLE.UI.config_content_width or 11.8

    if not definition then
        return {
            n = G.UIT.ROOT,
            config = { align = "tl", colour = G.C.CLEAR },
            nodes = {},
        }
    end

    -- Older Steamodded builds (below the manifest minimum) cannot scroll.
    -- Falling back to the plain definition is still better than crashing.
    if not (SMODS.UIScrollBox and SMODS.GUI and SMODS.GUI.scrollbar) then
        return definition
    end

    local scrollbox = SMODS.UIScrollBox({
        content = {
            definition = definition,
            config = { align = "cm" },
        },
        container = {
            config = { offset = { x = 0, y = 0 } },
            node_config = { align = "tl" },
        },
        overflow = {
            config = { offset = { x = 0, y = 0 } },
            node_config = {
                -- `no_overflow` makes these actual viewport dimensions: the
                -- content cannot widen the panel or draw outside the box.
                w = width,
                maxh = max_height,
                r = 0.1,
                colour = G.C.CLEAR,
            },
        },
        sync_mode = "offset",
    })

    local content_height = scrollbox.content.UIRoot.T.h
    local nodes = {
        { n = G.UIT.O, config = { object = scrollbox } },
    }

    if content_height > max_height + 0.01 then
        -- Keep the knob proportional to the amount of visible content.
        local visible_ratio = math.max(0, math.min(1, max_height / content_height))
        local knob_height = math.max(0.5, math.min(1.5, max_height * visible_ratio))

        local scrollbar = SMODS.GUI.scrollbar({
            w = 0.22,
            h = scrollbox.T.h,
            knob_h = knob_height,
            colour = G.C.RED,
            bg_colour = { 0, 0, 0, 0.15 },
            scroll_collision_obj = scrollbox,
            scroll_mult = 1.6,
        })
        scrollbar.config.padding = 0.03
        nodes[#nodes + 1] = scrollbar
    else
        -- Reserve the same width so switching tabs never shifts the content.
        nodes[#nodes + 1] = {
            n = G.UIT.C,
            config = { minw = 0.28 },
        }
    end

    -- This MUST stay G.UIT.ROOT. For a non-ROOT top node the engine keeps
    -- absolute offsets in the element roles and `initialize_VT()` adds the
    -- box position a second time, shifting the whole viewport off-screen.
    return {
        n = G.UIT.ROOT,
        config = { align = "tl", padding = 0.05, colour = G.C.CLEAR },
        nodes = nodes,
    }
end

--- Build the vertical tab shell.
--- @param args {
---   tabs: table[],
---   current_id: string|nil,
---   max_content_height: number|nil,
---   content_width: number|nil,
---   tab_width: number|nil,
---   text_scale: number|nil,
--- }
--- @return table
function QOL_BUNDLE.UI.createVerticalTabs(args)
    args = args or {}
    local tabs = args.tabs or {}
    local current = find_tab(tabs, args.current_id or QOL_BUNDLE.UI.last_config_tab)

    if not current then
        return {
            n = G.UIT.ROOT,
            config = { align = "tl", colour = G.C.CLEAR },
            nodes = {},
        }
    end

    QOL_BUNDLE.UI.last_config_tab = current.id
    QOL_BUNDLE.UI.config_tab_width = args.tab_width or 3.2
    QOL_BUNDLE.UI.config_tab_text_scale = args.text_scale or 0.36
    local column_height = (args.max_content_height or 6.9) + 0.3

    local button_box = UIBox({
        definition = QOL_BUNDLE.UI.createAutoSizedContent({
            definition = QOL_BUNDLE.UI.buildTabButtonList(
                tabs,
                current.id,
                QOL_BUNDLE.UI.active_config_section,
                QOL_BUNDLE.UI.config_tab_width,
                QOL_BUNDLE.UI.config_tab_text_scale
            ),
            max_height = column_height,
            width = QOL_BUNDLE.UI.config_tab_width,
        }),
        config = { offset = { x = 0, y = 0 } },
    })

    local content_box = UIBox({
        definition = QOL_BUNDLE.UI.createAutoSizedContent({
            definition = QOL_BUNDLE.UI.buildConfigTab(current, QOL_BUNDLE.UI.active_config_section),
            max_height = args.max_content_height,
            width = args.content_width or QOL_BUNDLE.UI.config_content_width,
        }),
        config = { offset = { x = 0, y = 0 } },
    })

    return {
        n = G.UIT.ROOT,
        config = {
            align = "tl",
            colour = G.C.BLACK,
            r = 0.1,
            padding = 0.1,
        },
        nodes = {
            {
                n = G.UIT.C,
                config = {
                    align = "tl",
                    padding = 0.1,
                },
                nodes = {
                    {
                        -- The button column is its own UIBox so switching tabs
                        -- can insert/remove the active tab's child filters
                        -- without rebuilding the whole config tab.
                        n = G.UIT.O,
                        config = {
                            id = "qolb_config_tab_buttons",
                            w = QOL_BUNDLE.UI.config_tab_width + 0.3,
                            h = column_height,
                            object = button_box,
                        },
                    },
                },
            },
            {
                n = G.UIT.C,
                config = {
                    align = "tl",
                    padding = 0.1,
                    minw = (args.content_width or QOL_BUNDLE.UI.config_content_width or 11.8) + 0.3,
                    maxw = (args.content_width or QOL_BUNDLE.UI.config_content_width or 11.8) + 0.3,
                    minh = (args.max_content_height or 6.9) + 0.3,
                },
                nodes = {
                    {
                        -- The fixed size keeps the panel stable between tabs and
                        -- gives the nested content box a reliable alignment
                        -- target. Without it the placeholder shrink-wraps the
                        -- current object and the next tab is offset.
                        n = G.UIT.O,
                        config = {
                            id = "qolb_config_tab_contents",
                            w = args.content_width or QOL_BUNDLE.UI.config_content_width,
                            h = args.max_content_height,
                            object = content_box,
                        },
                    },
                },
            },
        },
    }
end

--- Replace the content area with the selected category and optional section.
--- @param tab_id string
--- @param section_id string|false|nil
--- @param force boolean|nil
--- @return boolean
function QOL_BUNDLE.UI.setConfigTabContent(tab_id, section_id, force)
    if not G.OVERLAY_MENU then
        return false
    end

    local tab = find_tab(QOL_BUNDLE.UI.config_tabs, tab_id or QOL_BUNDLE.UI.last_config_tab)
    if not tab then
        return false
    end

    local tab_changed = QOL_BUNDLE.UI.last_config_tab ~= tab.id
    local section = QOL_BUNDLE.UI.findConfigSection(tab, section_id)
    if tab_changed then
        -- Switching categories always clears the subsection filter.
        section = nil
    end
    local normalized = section and section.id or nil

    if not force and not tab_changed and QOL_BUNDLE.UI.active_config_section == normalized then
        return true
    end

    local contents = G.OVERLAY_MENU:get_UIE_by_ID("qolb_config_tab_contents")
    local buttons = G.OVERLAY_MENU:get_UIE_by_ID("qolb_config_tab_buttons")
    if not contents or not buttons then
        return false
    end

    QOL_BUNDLE.UI.last_config_tab = tab.id
    QOL_BUNDLE.UI.active_config_section = normalized

    local content_ok, content = pcall(function()
        return QOL_BUNDLE.UI.createAutoSizedContent({
            definition = QOL_BUNDLE.UI.buildConfigTab(tab, normalized),
            max_height = QOL_BUNDLE.UI.config_content_max_height,
            width = QOL_BUNDLE.UI.config_content_width,
        })
    end)
    if not content_ok then
        return false
    end

    local content_box_ok, content_box = pcall(function()
        return UIBox({
            definition = content,
            config = { offset = { x = 0, y = 0 }, parent = contents, type = "cm" },
        })
    end)
    if not content_box_ok then
        return false
    end

    local button_box_ok, button_box = pcall(function()
        return UIBox({
            definition = QOL_BUNDLE.UI.createAutoSizedContent({
                definition = QOL_BUNDLE.UI.buildTabButtonList(
                    QOL_BUNDLE.UI.config_tabs,
                    tab.id,
                    normalized,
                    QOL_BUNDLE.UI.config_tab_width,
                    QOL_BUNDLE.UI.config_tab_text_scale
                ),
                max_height = QOL_BUNDLE.UI.config_content_max_height + 0.3,
                width = QOL_BUNDLE.UI.config_tab_width,
            }),
            config = { offset = { x = 0, y = 0 }, parent = buttons, type = "tli" },
        })
    end)
    if not button_box_ok then
        return false
    end

    if contents.config.object then
        contents.config.object:remove()
    end
    if buttons.config.object then
        buttons.config.object:remove()
    end

    contents.config.object = content_box
    buttons.config.object = button_box

    -- Same refresh Cartomancer uses: only the tab contents box, never the
    -- overlay. Recalculating the overlay re-applies the slide offset to the
    -- nested boxes.
    contents.UIBox:recalculate()
    return true
end

--- Switch the visible config category. Clicking the active parent tab while a
--- subsection filter is active clears the filter (shows all sections).
G.FUNCS.qol_bundle_change_config_tab = function(e)
    if not e or not e.config or not e.config.ref_table then
        return
    end

    QOL_BUNDLE.UI.setConfigTabContent(e.config.ref_table.id, nil)
end

--- Switch the visible subsection inside the active category.
G.FUNCS.qol_bundle_change_config_section = function(e)
    if not e or not e.config or not e.config.ref_table then
        return
    end

    local ref = e.config.ref_table
    if not ref.tab_id or not ref.section_id then
        return
    end

    QOL_BUNDLE.UI.setConfigTabContent(ref.tab_id, ref.section_id)
end
