-- QoL Bundle/src/integrations/joker_display.lua
--
-- Optional Joker Display integration. Joker Display ships a definition for
-- every vanilla Joker, so overriding `joker_display_def` on a taken-over center
-- has no effect: the table entry must be replaced directly.
--
-- Definitions are reconciled instead of installed once:
--  * disabled options and unowned centers fall back to the original definition;
--  * a later mod's definition is never clobbered;
--  * the same pass runs at load and again from `on_game_start`, after every
--    mod has finished loading.

QOL_BUNDLE.integrations = QOL_BUNDLE.integrations or {}

local JD = {}
QOL_BUNDLE.integrations.joker_display = JD

-- Per-JokerDisplay state. Weak keys keep test stubs from leaking.
local STATES = setmetatable({}, { __mode = "k" })

local function state_for(jd)
    local state = STATES[jd]
    if not state or state.definitions ~= jd.Definitions then
        state = {
            definitions = jd.Definitions,
            originals = {}, -- [key] = { value = original definition }
            installed = {}, -- [key] = definition we installed
        }
        STATES[jd] = state
    end
    return state
end

local function support_enabled()
    return QOL_BUNDLE.config ~= nil
        and QOL_BUNDLE.config.joker_display_support_enabled == true
end

local function feature_enabled(config_key)
    return QOL_BUNDLE.config ~= nil and QOL_BUNDLE.config[config_key] == true
end

local function owned(config_key, center_key)
    return QOL_BUNDLE.utils ~= nil
        and type(QOL_BUNDLE.utils.is_owned) == "function"
        and QOL_BUNDLE.utils.is_owned(config_key, center_key)
end

local function number(value, fallback)
    return type(value) == "number" and value or fallback
end

local function table_number(tbl, key, fallback)
    if type(tbl) ~= "table" then
        return fallback
    end
    local value = tbl[key]
    return type(value) == "number" and value or fallback
end

local function localized_hand(hand)
    local label = localize(hand, "poker_hands")
    if label == "ERROR" then
        return tostring(hand)
    end
    return label
end

local function localized_all_suits()
    local label = localize("jdis_all_suits")
    if label == "ERROR" then
        return "All Suits"
    end
    return label
end

local function localized_wild_card()
    local label = localize({ type = "name_text", set = "Enhanced", key = "m_wild" })
    if label == "ERROR" then
        return "Wild Card"
    end
    return label
end

local function is_wild_card(card)
    return card ~= nil
        and card.config ~= nil
        and card.config.center ~= nil
        and card.config.center.key == "m_wild"
end

-- Castle: the QoL rework counts a light or dark suit group. Paperback can
-- expose custom suits, so prefer its localized group names when available.
local function castle_group_text(group)
    if PB_UTIL and PB_UTIL.light_suits and PB_UTIL.dark_suits then
        local key = group == "light" and "paperback_light_suits" or "paperback_dark_suits"
        local label = localize({ type = "name_text", set = "Other", key = key })
        if label ~= "ERROR" then
            return label
        end
        return group == "light" and "Light Suits" or "Dark Suits"
    end

    local suits = group == "light" and { "Hearts", "Diamonds" } or { "Spades", "Clubs" }
    return localize(suits[1], "suits_plural") .. " / " .. localize(suits[2], "suits_plural")
end

-- Vanilla Flower Pot fallback: one suit per non-wild scoring card. The QoL
-- rework returns early when a Wild Card is present, otherwise the vanilla
-- four-suit branch still runs, so both conditions must be displayed.
local function flower_pot_suits(scoring_hand)
    local suits = { Hearts = 0, Diamonds = 0, Spades = 0, Clubs = 0 }
    local wilds = {}

    for _, scoring_card in ipairs(scoring_hand or {}) do
        if scoring_card.ability and scoring_card.ability.name == "Wild Card" then
            wilds[#wilds + 1] = scoring_card
        elseif scoring_card:is_suit("Hearts", true) and suits.Hearts == 0 then
            suits.Hearts = 1
        elseif scoring_card:is_suit("Diamonds", true) and suits.Diamonds == 0 then
            suits.Diamonds = 1
        elseif scoring_card:is_suit("Spades", true) and suits.Spades == 0 then
            suits.Spades = 1
        elseif scoring_card:is_suit("Clubs", true) and suits.Clubs == 0 then
            suits.Clubs = 1
        end
    end

    for _, wild in ipairs(wilds) do
        if wild:is_suit("Hearts") and suits.Hearts == 0 then
            suits.Hearts = 1
        elseif wild:is_suit("Diamonds") and suits.Diamonds == 0 then
            suits.Diamonds = 1
        elseif wild:is_suit("Spades") and suits.Spades == 0 then
            suits.Spades = 1
        elseif wild:is_suit("Clubs") and suits.Clubs == 0 then
            suits.Clubs = 1
        end
    end

    return suits
end

-- Cards move from G.hand.highlighted to G.play one at a time. Definitions that
-- need the current hand must read both areas, deduplicated by card identity, so
-- they do not briefly see a partial hand during the transition.
local function selected_cards()
    local seen = {}
    local cards = {}

    local function add(list)
        for _, card in ipairs(list or {}) do
            if card and not seen[card] then
                seen[card] = true
                cards[#cards + 1] = card
            end
        end
    end

    if G.play then add(G.play.cards) end
    if G.hand then add(G.hand.highlighted) end
    return cards
end

-- Canio: the rework destroys every played face card after scoring. Preview the
-- resulting X Mult while the hand is selected or being played. Face-down cards
-- are ignored because Card:is_face() reads the hidden rank and counting them
-- would reveal whether a hidden card is a face card. Pareidolia is the
-- exception: every card is a face, so a face-down card carries no secret.
local function pareidolia_active()
    for _, joker in ipairs((G.jokers and G.jokers.cards) or {}) do
        if joker and joker.ability and joker.ability.name == "Pareidolia" then
            return true
        end
    end
    return false
end

local function selected_face_count()
    local pareidolia = pareidolia_active()
    local count = 0
    for _, played in ipairs(selected_cards()) do
        if (played.facing ~= "back" or pareidolia)
            and played:is_face()
            and not played.destroyed
            and not played.shattered then
            count = count + 1
        end
    end
    return count
end

-- Marble: preview the Stone cards in the current selection. Enhancement status
-- is visible on both sides of a card, so facing does not need special handling.
local function selected_stone_count()
    local count = 0
    for _, played in ipairs(selected_cards()) do
        if played and played.config and played.config.center
            and SMODS.has_enhancement(played, 'm_stone')
            and not played.destroyed
            and not played.shattered then
            count = count + 1
        end
    end
    return count
end

-- ---------------------------------------------------------------------------
-- Definition builders
-- ---------------------------------------------------------------------------

local SPECS = {}

local function add_spec(key, config_key, center_key, build)
    SPECS[#SPECS + 1] = {
        key = key,
        config_key = config_key,
        center_key = center_key,
        build = build,
    }
end

add_spec("j_erosion", "erosion_xmult_enabled", "j_erosion", function()
    return {
        text = {
            {
                border_nodes = {
                    { text = "X" },
                    {
                        ref_table = "card.joker_display_values",
                        ref_value = "x_mult",
                        retrigger_type = "exp",
                    },
                },
            },
        },
        calc_function = function(card)
            local starting = (G.GAME and G.GAME.starting_deck_size) or 52
            local deck_size = (G.playing_cards and #G.playing_cards) or starting
            local missing = math.max(0, starting - deck_size)
            card.joker_display_values.x_mult = 1 + number(card.ability.extra, 0.175) * missing
        end,
    }
end)

add_spec("j_caino", "caino_rework_enabled", "j_caino", function()
    return {
        text = {
            {
                border_nodes = {
                    { text = "X" },
                    {
                        ref_table = "card.joker_display_values",
                        ref_value = "x_mult",
                        retrigger_type = "exp",
                    },
                },
            },
        },
        calc_function = function(card)
            local current = card.ability.caino_xmult or 1
            local per_face = number(card.ability.extra, 0.5)
            card.joker_display_values.x_mult = current + selected_face_count() * per_face
        end,
    }
end)

add_spec("j_square", "square_joker_enabled", "j_square", function()
    return {
        text = {
            { text = "+" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "chips",
                retrigger_type = "mult",
            },
        },
        text_config = { colour = G.C.CHIPS },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "active_text",
            },
            { text = ")" },
        },
        calc_function = function(card)
            local current = table_number(card.ability.extra, "chips", 0)
            local chip_mod = table_number(card.ability.extra, "chip_mod", 2)
            local selected = #selected_cards()
            local playing = (G.STATES and G.STATE == G.STATES.HAND_PLAYED)
                or (G.play and next(G.play.cards or {}) ~= nil)
            local active = selected == 4 and not card.debuff
            local preview = active and not playing and chip_mod or 0

            card.joker_display_values.chips = current + preview
            card.joker_display_values.is_active = active
            card.joker_display_values.active_text = localize(
                active and "jdis_active" or "jdis_inactive"
            )
        end,
        style_function = function(card, text, reminder_text, extra)
            if reminder_text and reminder_text.children and reminder_text.children[2] then
                reminder_text.children[2].config.colour = card.joker_display_values.is_active
                    and G.C.GREEN
                    or G.C.UI.TEXT_INACTIVE
            end
        end,
    }
end)

add_spec("j_stone", "stone_joker_mult_enabled", "j_stone", function()
    return {
        text = {
            { text = "+" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "mult",
                retrigger_type = "mult",
            },
        },
        text_config = { colour = G.C.MULT },
        calc_function = function(card)
            card.joker_display_values.mult = number(card.ability.extra, 4)
                * (card.ability.stone_tally or 0)
        end,
    }
end)

add_spec("j_marble", "marble_joker_rework_enabled", "j_marble", function()
    return {
        text = {
            { text = "+$" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "dollars",
            },
        },
        text_config = { colour = G.C.GOLD },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "progress",
                colour = G.C.UI.TEXT_INACTIVE,
            },
            { text = ")" },
        },
        calc_function = function(card)
            local extra = card.ability.extra
            local dollars = type(extra) == "table" and table_number(extra, "dollars", 2) or 2
            local count = type(extra) == "table" and table_number(extra, "stones_played", 0) or 0

            local round = G.GAME and G.GAME.round
            if type(extra) == "table" and extra.round_number ~= nil
                and round ~= nil and extra.round_number ~= round then
                count = 0
            end

            -- Marble adds the played hand to the tally before scoring, while
            -- its cards are still in G.play. Previewing only during hand
            -- selection avoids counting that hand again as it leaves play.
            if G.STATES and G.STATE == G.STATES.SELECTING_HAND then
                count = count + selected_stone_count()
            end

            card.joker_display_values.dollars = count * dollars
            card.joker_display_values.progress = tostring(count)
        end,
    }
end)

add_spec("j_loyalty_card", "loyalty_card_scaling_enabled", "j_loyalty_card", function()
    return {
        text = {
            {
                border_nodes = {
                    { text = "X" },
                    {
                        ref_table = "card.joker_display_values",
                        ref_value = "x_mult",
                        retrigger_type = "exp",
                    },
                },
            },
        },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "localized_text",
                colour = G.C.UI.TEXT_INACTIVE,
            },
            { text = ")" },
        },
        calc_function = function(card)
            card.joker_display_values.x_mult = table_number(card.ability.extra, "Xmult", 1)
            card.joker_display_values.localized_text = localize("qolb_jd_per_blind")
        end,
    }
end)

add_spec("j_satellite", "satellite_joker_enabled", "j_satellite", function()
    return {
        text = {
            { text = "+$" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "dollars",
            },
        },
        text_config = { colour = G.C.GOLD },
        reminder_text = {
            {
                ref_table = "card.joker_display_values",
                ref_value = "localized_text",
                colour = G.C.UI.TEXT_INACTIVE,
            },
        },
        calc_function = function(card)
            local highest = 0
            for _, hand in pairs((G.GAME and G.GAME.hands) or {}) do
                if hand and hand.level and math.gt(hand.level, highest) then
                    highest = hand.level
                end
            end
            card.joker_display_values.dollars = math.ceil(highest / 2)
            card.joker_display_values.localized_text = "(" .. localize("k_round") .. ")"
        end,
    }
end)

add_spec("j_castle", "castle_checkered_enabled", "j_castle", function()
    return {
        text = {
            { text = "+" },
            {
                ref_table = "card.ability.extra",
                ref_value = "chips",
                retrigger_type = "mult",
            },
        },
        text_config = { colour = G.C.CHIPS },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "castle_group",
                colour = G.C.UI.TEXT_INACTIVE,
            },
            { text = ")" },
        },
        calc_function = function(card)
            local round = G.GAME and G.GAME.current_round
            local group = round and round.castle_card_group
            if not group then
                local suit = round and round.castle_card and round.castle_card.suit
                group = suit and QOL_BUNDLE.utils.get_suit_shade(suit) or "dark"
            end
            card.joker_display_values.castle_group = castle_group_text(group)
        end,
    }
end)

add_spec("j_flower_pot", "flower_pot_wildcard_enabled", "j_flower_pot", function(jd)
    return {
        text = {
            {
                border_nodes = {
                    { text = "X" },
                    {
                        ref_table = "card.joker_display_values",
                        ref_value = "x_mult",
                        retrigger_type = "exp",
                    },
                },
            },
        },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "condition_text",
                colour = G.C.ORANGE,
            },
            { text = ")" },
        },
        calc_function = function(card)
            local text, _, scoring_hand = jd.evaluate_hand()
            local has_wild = false
            if text ~= "Unknown" then
                for _, scoring_card in ipairs(scoring_hand or {}) do
                    if is_wild_card(scoring_card) then
                        has_wild = true
                        break
                    end
                end
            end
            local suits = flower_pot_suits(scoring_hand)
            local all_suits = suits.Hearts > 0
                and suits.Diamonds > 0
                and suits.Spades > 0
                and suits.Clubs > 0
            local active = has_wild or all_suits
            card.joker_display_values.x_mult = active and number(card.ability.extra, 3) or 1
            card.joker_display_values.condition_text = has_wild
                and localized_wild_card()
                or localized_all_suits()
        end,
    }
end)

add_spec("j_seance", "seance_rework_enabled", "j_seance", function(jd)
    local function is_registered_hand(hand)
        return (SMODS and SMODS.PokerHands and SMODS.PokerHands[hand] ~= nil)
            or (G.GAME and G.GAME.hands and G.GAME.hands[hand] ~= nil)
    end

    local function is_secret_hand(hand)
        if hand == "Straight Flush" then
            return true
        end
        -- JokerDisplay can return sentinels such as "NULL" (no highlighted
        -- cards) or internal markers such as "top". SMODS.is_poker_hand_visible
        -- asserts that the name exists in G.GAME.hands, so only registered
        -- poker hands may reach it.
        if not is_registered_hand(hand) then
            return false
        end
        if not (SMODS and SMODS.is_poker_hand_visible) then
            return false
        end
        return not SMODS.is_poker_hand_visible(hand)
    end

    return {
        text = {
            { text = "+" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "count",
                retrigger_type = "mult",
            },
        },
        text_config = { colour = G.C.SECONDARY_SET.Spectral },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "localized_text",
                colour = G.C.ORANGE,
            },
            { text = ")" },
        },
        calc_function = function(card)
            local text, poker_hands, _ = jd.evaluate_hand()
            local triggered = false
            local label = nil

            if text ~= "Unknown" and text ~= "NULL" then
                for hand, matches in pairs(poker_hands or {}) do
                    if is_registered_hand(hand)
                        and type(matches) == "table"
                        and next(matches)
                        and is_secret_hand(hand) then
                        triggered = true
                        label = localized_hand(hand)
                        break
                    end
                end

                if not triggered and is_secret_hand(text) then
                    triggered = true
                    label = localized_hand(text)
                end
            end

            if not label then
                label = localized_hand("Straight Flush")
            end

            card.joker_display_values.count = triggered and 1 or 0
            card.joker_display_values.localized_text = label
        end,
    }
end)

add_spec("j_matador", "matador_rework_enabled", "j_matador", function()
    return {
        text = {
            { text = "+$" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "dollars",
                retrigger_type = "mult",
            },
        },
        text_config = { colour = G.C.GOLD },
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "active_text",
            },
            { text = ")" },
        },
        calc_function = function(card)
            local boss_active = G.GAME ~= nil and G.GAME.blind ~= nil and G.GAME.blind.boss
            local hands_played = (G.GAME and G.GAME.current_round
                and G.GAME.current_round.hands_played) or 0
            card.joker_display_values.is_active = boss_active
            card.joker_display_values.dollars = boss_active
                and hands_played * number(card.ability.extra, 5)
                or 0
            card.joker_display_values.active_text = localize(
                boss_active and "jdis_active" or "jdis_inactive"
            )
        end,
        style_function = function(card, text, reminder_text, extra)
            if reminder_text and reminder_text.children and reminder_text.children[2] then
                reminder_text.children[2].config.colour = card.joker_display_values.is_active
                    and G.C.GREEN
                    or G.C.UI.TEXT_INACTIVE
            end
        end,
    }
end)

add_spec("j_mr_bones", "mr_bones_rework_enabled", "j_mr_bones", function()
    return {
        reminder_text = {
            { text = "(" },
            {
                ref_table = "card.joker_display_values",
                ref_value = "active_text",
            },
            { text = ")" },
        },
        calc_function = function(card)
            card.joker_display_values.active_text = localize("jdis_active")
        end,
        style_function = function(card, text, reminder_text, extra)
            if reminder_text and reminder_text.children and reminder_text.children[2] then
                reminder_text.children[2].config.colour = G.C.GREEN
            end
        end,
    }
end)

-- Onyx Agate's rework contributes no immediate Mult. Suppress the vanilla
-- immediate-Mult display instead of showing a misleading value.
add_spec("j_onyx_agate", "onyx_agate_enabled", "j_onyx_agate", function()
    return {}
end)

-- Scholar's rework replaces the flat Chips/Mult with X Mult on enhanced Aces.
add_spec("j_scholar", "scholar_rework_enabled", "j_scholar", function()
    return {
        text = {
            {
                border_nodes = {
                    { text = "X" },
                    {
                        ref_table = "card.joker_display_values",
                        ref_value = "x_mult",
                        retrigger_type = "exp",
                    },
                },
            },
        },
        calc_function = function(card)
            card.joker_display_values.x_mult = number(card.ability.extra.Xmult, 1.5)
        end,
    }
end)

-- ---------------------------------------------------------------------------
-- Reconciliation
-- ---------------------------------------------------------------------------

local function remember_original(state, defs, key)
    if state.originals[key] == nil then
        state.originals[key] = { value = defs[key] }
    end
end

local function install(jd, state, spec)
    local defs = jd.Definitions
    local key = spec.key
    local current = defs[key]
    local installed = state.installed[key]
    local original = state.originals[key] and state.originals[key].value or nil

    if installed ~= nil and current == installed then
        return
    end

    -- Never replace a definition another mod installed after us. Both the
    -- untouched original and our own entry are safe to replace.
    if current ~= original then
        return
    end

    local definition = spec.build(jd) or {}
    definition.qolb = true
    state.installed[key] = definition
    defs[key] = definition
end

local function restore(jd, state, spec)
    local defs = jd.Definitions
    local key = spec.key
    local installed = state.installed[key]
    if installed and defs[key] == installed then
        local original = state.originals[key]
        defs[key] = original and original.value or nil
    end
    state.installed[key] = nil
end

--- Reconciles every Joker Display definition with the current config and the
--- live ownership state of the centers QoL Bundle reworked.
--- @param jd table The JokerDisplay global or a test stub.
function JD.register(jd)
    if type(jd) ~= "table" or type(jd.Definitions) ~= "table" then
        return
    end

    local state = state_for(jd)
    local support = support_enabled()

    -- Capture the shipped definition once, even while a feature is disabled,
    -- so a later foreign takeover can be detected and preserved.
    for _, spec in ipairs(SPECS) do
        remember_original(state, jd.Definitions, spec.key)
    end

    for _, spec in ipairs(SPECS) do
        local active = support
            and feature_enabled(spec.config_key)
            and owned(spec.config_key, spec.center_key)

        if active then
            install(jd, state, spec)
        else
            restore(jd, state, spec)
        end
    end
end

if JokerDisplay then
    JD.register(JokerDisplay)
end

RIOSODU_SHARED.register_hook("on_game_start", function()
    if JokerDisplay then
        JD.register(JokerDisplay)
    end
end)
