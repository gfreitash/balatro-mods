-- Override Hex: still adds Polychrome to a random Joker, but instead of
-- destroying the others it rolls one of the three vanilla run stickers for
-- that same Joker. Vanilla compat rules apply (no Perishable on Eternal, etc.).
--
-- Only Eternal, Perishable and Rental are considered. Iterating
-- SMODS.Sticker.obj_buffer would also pull in modded stickers, whose side
-- effects this mod cannot know about.
local HEX_STICKERS = { 'eternal', 'perishable', 'rental' }

function QOL_BUNDLE.funcs.get_ownership_spectral_hex()
    if not QOL_BUNDLE.config.hex_rework_enabled then
        return
    end

    -- Stickers that can legally be applied to this card right now, using the
    -- vanilla compat rules for the three run stickers.
    local function sticker_candidates(joker)
        local out = {}
        for _, key in ipairs(HEX_STICKERS) do
            if not joker.ability[key] then
                local ok = true
                if key == 'eternal' then
                    ok = joker.config.center.eternal_compat and not joker.ability.perishable
                elseif key == 'perishable' then
                    ok = joker.config.center.perishable_compat and not joker.ability.eternal
                end
                if ok then
                    out[#out + 1] = key
                end
            end
        end
        return out
    end

    local hex_definition = {
        use = function(self, card, area, copier)
            local used_tarot = copier or card
            local pool = {}
            for _, joker in ipairs(G.jokers.cards) do
                if not joker.edition then
                    pool[#pool + 1] = joker
                end
            end
            if #pool == 0 then
                return
            end

            G.E_MANAGER:add_event(Event({
                trigger = 'after',
                delay = 0.4,
                func = function()
                    local target = pseudorandom_element(pool, pseudoseed('hex'))
                    if not target then
                        return true
                    end

                    -- SMODS prefers the string form of set_edition; it is the
                    -- stable API across Steamodded versions.
                    target:set_edition('e_polychrome', true)
                    check_for_unlock({ type = 'have_edition' })

                    local candidates = sticker_candidates(target)
                    if #candidates > 0 then
                        local sticker_key = pseudorandom_element(candidates, pseudoseed('hex_sticker'))
                        if sticker_key then
                            -- add_sticker runs the SMODS sticker apply hooks
                            -- (Rental updates the cost, Perishable resets the
                            -- tally). The vanilla run stickers opt out of the
                            -- random shop roll, hence bypass_check.
                            target:add_sticker(sticker_key, true)
                        end
                    end

                    used_tarot:juice_up(0.3, 0.5)
                    return true
                end
            }))
            delay(0.5)
        end
    }

    -- take_ownership only dereferences SMODS.current_mod while mods are
    -- loading; this runs at file load, so the global is still set.
    QOL_BUNDLE.state.hex = SMODS.Consumable:take_ownership('c_hex', hex_definition)

    local function takeover_active()
        local center = G.P_CENTERS and G.P_CENTERS.c_hex
        return center ~= nil
            and center == QOL_BUNDLE.state.hex
            and center.use == hex_definition.use
    end

    local apply_localization = function()
        local loc = localize('c_hex_original')
        -- Keep the tooltip honest: only show the reworked text while our
        -- takeover is actually installed on the live center.
        if QOL_BUNDLE.config.hex_rework_enabled and takeover_active() then
            loc = localize('c_hex_modified')
        end
        G.localization.descriptions.Spectral.c_hex.text = loc
    end

    RIOSODU_SHARED.register_hook('on_game_start', function ()
        apply_localization()
        init_localization()
    end)
end

QOL_BUNDLE.funcs.get_ownership_spectral_hex()
