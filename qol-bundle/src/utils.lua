QOL_BUNDLE.utils = QOL_BUNDLE.utils or {}

-- ---------------------------------------------------------------------------
-- Takeover ownership tracking
-- ---------------------------------------------------------------------------
-- take_ownership mutates the live center in place, and later takers can use
-- silent=true (so dependencies are not appended). To know whether our version
-- is still the one installed, snapshot the fields we wrote plus the center's
-- callbacks/scalars and compare them on demand.
local OWNERSHIP_IGNORED_FIELDS = {
    key = true,
    mod = true,
    original_mod = true,
    dependencies = true,
    original_key = true,
    prefix_config = true,
    taken_ownership = true,
    registered = true,
    path_mod = true,
    rarity_original = true,
    _saved_d_u = true,
    _d = true,
    _u = true,
}

local OWNERSHIP_VALUE_FIELDS = {
    'config',
    'rarity',
    'cost',
    'enhancement_gate',
    'blueprint_compat',
    'perishable_compat',
    'eternal_compat',
    'weight',
    'soul_rate',
}

local function snapshot_value_fields(center)
    local out = {}
    for _, field in ipairs(OWNERSHIP_VALUE_FIELDS) do
        out[field] = center[field]
    end
    return out
end

local function snapshot_function_fields(center)
    local out = {}
    for field, value in pairs(center) do
        if type(value) == 'function' then
            out[field] = value
        end
    end
    return out
end

local function copy_list(list)
    local out = {}
    for i, value in ipairs(list or {}) do
        out[i] = value
    end
    return out
end

--- Records the live center after a successful takeover.
--- @param config_key string The config option that controls this feature
--- @param center table The live G.P_CENTERS entry
--- @param definition table The table passed to take_ownership
function QOL_BUNDLE.utils.track_ownership(config_key, center, definition)
    if not center or not center.key then
        return
    end

    local definition_fields = {}
    for field, value in pairs(definition or {}) do
        if not OWNERSHIP_IGNORED_FIELDS[field] then
            definition_fields[field] = value
        end
    end

    QOL_BUNDLE.ownership.entries[center.key] = {
        config_key = config_key,
        center_key = center.key,
        definition_fields = definition_fields,
        value_fields = snapshot_value_fields(center),
        function_fields = snapshot_function_fields(center),
        dependencies = copy_list(center.dependencies),
    }
end

--- Wrapper around SMODS take_ownership that remembers what we installed.
function QOL_BUNDLE.utils.take_ownership(class, key, config_key, definition)
    local center = class:take_ownership(key, definition)
    if center then
        QOL_BUNDLE.utils.track_ownership(config_key, center, definition)
    end
    return center
end

local function entry_is_owned(entry)
    local center = G.P_CENTERS and G.P_CENTERS[entry.center_key]
    if not center then
        return false
    end

    for field, expected in pairs(entry.definition_fields) do
        if center[field] ~= expected then
            return false
        end
    end

    for field, expected in pairs(entry.function_fields) do
        if center[field] ~= expected then
            return false
        end
    end
    -- A later takeover may add a callback we did not have before.
    for field, value in pairs(center) do
        if type(value) == 'function' and entry.function_fields[field] == nil then
            return false
        end
    end

    for _, field in ipairs(OWNERSHIP_VALUE_FIELDS) do
        if center[field] ~= entry.value_fields[field] then
            return false
        end
    end

    local dependencies = center.dependencies or {}
    if #dependencies ~= #entry.dependencies then
        return false
    end
    for i, dependency in ipairs(dependencies) do
        if entry.dependencies[i] ~= dependency then
            return false
        end
    end

    return true
end

--- Whether the live center for `center_key` still contains our takeover.
function QOL_BUNDLE.utils.is_owned(config_key, center_key)
    local entry = QOL_BUNDLE.ownership.entries[center_key]
    if not entry then
        return false
    end
    if config_key and entry.config_key ~= config_key then
        return false
    end
    return entry_is_owned(entry)
end

--- Returns the localized warning when an enabled option no longer owns one of
--- its centers, or nil when everything is still ours.
function QOL_BUNDLE.utils.get_ownership_warning(config_key)
    if not config_key or not QOL_BUNDLE.config or not QOL_BUNDLE.config[config_key] then
        return nil
    end

    local overridden = {}
    for center_key, entry in pairs(QOL_BUNDLE.ownership.entries) do
        if entry.config_key == config_key and not entry_is_owned(entry) then
            overridden[#overridden + 1] = center_key
        end
    end
    if #overridden == 0 then
        return nil
    end

    if not QOL_BUNDLE.ownership.warned[config_key] then
        QOL_BUNDLE.ownership.warned[config_key] = true
        table.sort(overridden)
        RIOSODU_SHARED.utils.sendWarnMessage(
            ("%s is enabled, but these centers are no longer ours: %s")
                :format(config_key, table.concat(overridden, ", ")),
            QOL_BUNDLE.mod_id
        )
    end

    local warning = localize('qolb_ownership_warning')
    if warning == 'ERROR' then
        warning = "Part of this feature is overridden by another mod; QoL's changes may not apply."
    end
    return warning
end

--- Writes a localized description only while the config is on and our
--- takeover is still installed. When another mod owns the center we leave its
--- text untouched instead of clobbering it with ours.
function QOL_BUNDLE.utils.apply_owned_loc(config_key, center_key, set, text)
    if not QOL_BUNDLE.config or not QOL_BUNDLE.config[config_key] then
        return false
    end
    if not QOL_BUNDLE.utils.is_owned(config_key, center_key) then
        return false
    end

    local description = G.localization
        and G.localization.descriptions
        and G.localization.descriptions[set]
        and G.localization.descriptions[set][center_key]
    if not description then
        return false
    end

    description.text = text
    return true
end

-- Resolve a suit key to its light/dark shade. Prefers Steamodded's shade
-- metadata (vanilla suits and modded ones like Paperback's Stars/Crowns),
-- then Paperback's suit lists, then the vanilla red/black groups.
function QOL_BUNDLE.utils.get_suit_shade(suit)
    if SMODS.Suits and SMODS.Suits[suit] and SMODS.Suits[suit].shade then
        return SMODS.Suits[suit].shade
    end

    if PB_UTIL and PB_UTIL.light_suits and PB_UTIL.dark_suits then
        for _, v in ipairs(PB_UTIL.light_suits) do
            if v == suit then return 'light' end
        end
        for _, v in ipairs(PB_UTIL.dark_suits) do
            if v == suit then return 'dark' end
        end
    end

    if suit == 'Hearts' or suit == 'Diamonds' then return 'light' end
    if suit == 'Spades' or suit == 'Clubs' then return 'dark' end
    return nil
end

-- Whether a playing card counts as being of the given light/dark shade.
-- Wild Cards match either shade; suitless cards match neither.
function QOL_BUNDLE.utils.card_is_shade(card, shade, bypass_debuff)
    if not card or not card.base then return false end
    if card.debuff and not bypass_debuff then return false end
    if SMODS.has_no_suit(card) then return false end
    if SMODS.has_any_suit(card) then return true end
    return QOL_BUNDLE.utils.get_suit_shade(card.base.suit) == shade
end

-- Try to apply enhancement using SMODS poll system (now with reroll logic for Illusion)
function QOL_BUNDLE.utils.try_apply_enhancement(card, seed_key)
    if not card then return end

    local enhancement_key = SMODS.poll_enhancement({
        key = seed_key,
        mod = 2.5, -- 40% chance (default 16% * 2.5 = 40%)
        guaranteed = nil
    })

    -- Check if card has enhancements with  SMODS.get_enhancements, if table not empty it has
    local has_enhancements = #SMODS.get_enhancements(card) > 0

    if enhancement_key and not has_enhancements then
        card:set_ability(G.P_CENTERS[enhancement_key])
    end
end

-- Try to apply edition using poll_edition (now with reroll logic for Illusion)
function QOL_BUNDLE.utils.try_apply_edition(card, seed_key)
    if not card then return end

    -- Use poll_edition which respects game logic and SMODS overrides
    local new_edition = poll_edition(seed_key, 1, false, false)
    if new_edition then
        card:set_edition(new_edition)
    end
end

-- Try to apply seal using SMODS poll system (now with reroll logic for Illusion)
function QOL_BUNDLE.utils.try_apply_seal(card, seed_key)
    if not card then return end

    local seal_key = SMODS.poll_seal({
        key = seed_key,
        mod = 10, -- 20% chance (default 2% * 10 = 20%)
        guaranteed = false
    })

    if seal_key then
        card:set_seal(seal_key)
    end
end

-- Try to apply paperclip using Paperback's poll system (if Paperback is available)
function QOL_BUNDLE.utils.try_apply_clip(card, seed_key)
    if not card then return end

    -- Check if Paperback mod is available
    if not PB_UTIL or not PB_UTIL.poll_paperclip or not PB_UTIL.set_paperclip then
        return
    end

    local has_paperclip = PB_UTIL.has_paperclip(card)
    -- Use 20% chance (same as seals), guaranteed if already has paperclip
    local clip_chance = has_paperclip and 1 or pseudorandom(pseudoseed(seed_key))
    if clip_chance > 0.8 then -- 20% chance
        local clip_type = PB_UTIL.poll_paperclip(seed_key)
        if clip_type then
            PB_UTIL.set_paperclip(card, clip_type)
        end
    end
end

-- Recalculate playing card cost based on new rules
function QOL_BUNDLE.utils.recalculate_playing_card_cost(card)
    if not card or not (card.ability.set == 'Default' or card.ability.set == 'Enhanced') then
        return
    end

    local extra_cost = 0

    -- Editions
    if card.edition then
        if card.edition.polychrome then
            extra_cost = extra_cost + 3
        else -- Foil, Holo, Negative
            extra_cost = extra_cost + 2
        end
    end

    -- Seals
    if card.seal then
        extra_cost = extra_cost + 1
    end

    -- Enhancements
    if card.ability.set == 'Enhanced' then
        extra_cost = extra_cost + 1
    end

    -- Recalculate final cost, respecting discounts
    card.cost = math.max(1, math.floor((card.base_cost + extra_cost + 0.5) * (100 - G.GAME.discount_percent) / 100))

    -- Recalculate sell cost
    card.sell_cost = math.max(1, math.floor(card.cost / 2)) + (card.ability.extra_value or 0)
    card.sell_cost_label = card.sell_cost
end