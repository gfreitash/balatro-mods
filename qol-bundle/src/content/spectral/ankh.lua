-- Override Ankh: remove the vanilla run stickers (Eternal, Perishable and
-- Rental) from the selected Joker, then up to two random eligible Jokers
-- become Eternal. Perishable targets are cleaned up before receiving Eternal.
-- Modded stickers and Pinned are intentionally left alone: SMODS's
-- remove_sticker only clears the sticker flag, so generic removal would
-- half-undo stickers whose side effects this mod cannot know.
--
-- Tooltip colours for the three stickers, matching their badge colours.
-- loc_colour() first so G.ARGS.LOC_COLOURS is populated with the vanilla
-- palette before our keys are added.
loc_colour()
G.ARGS.LOC_COLOURS.qolb_eternal = G.C.ETERNAL
G.ARGS.LOC_COLOURS.qolb_perishable = G.C.PERISHABLE
G.ARGS.LOC_COLOURS.qolb_rental = G.C.RENTAL

local ANKH_STICKERS = { 'eternal', 'perishable', 'rental' }

-- remove_sticker only calls the sticker's apply(card, false), so the vanilla
-- side effects have to be undone explicitly.
local function clear_perishable(joker)
    if not joker.ability.perishable then
        return
    end

    local expired = (joker.ability.perish_tally or 0) <= 0
    joker:remove_sticker('perishable')
    joker.ability.perishable = nil
    joker.ability.perish_tally = nil

    -- Card:set_debuff early-returns while perishable/tally are still set, so
    -- this has to run after the fields are cleared.
    if expired and joker.debuff then
        SMODS.recalc_debuff(joker)
    end
end

local function remove_run_stickers(joker)
    local had_rental = joker.ability.rental

    clear_perishable(joker)
    for _, key in ipairs(ANKH_STICKERS) do
        joker:remove_sticker(key)
    end

    -- remove_sticker clears the flags but not the vanilla side effects.
    joker.ability.eternal = nil
    joker.ability.perishable = nil
    joker.ability.perish_tally = nil
    joker.ability.rental = nil

    if had_rental then
        joker:set_cost()
    end
end

function QOL_BUNDLE.funcs.get_ownership_spectral_ankh()
    if not QOL_BUNDLE.config.ankh_rework_enabled then
        return
    end

    QOL_BUNDLE.state.ankh = QOL_BUNDLE.utils.take_ownership(SMODS.Consumable, 'c_ankh', "ankh_rework_enabled", {
        use = function(self, card, area, copier)
            local used_tarot = copier or card
            local selected = G.jokers.highlighted and G.jokers.highlighted[1]
            if not selected then
                return
            end

            -- Snapshot the row order and the eligible pool before the selected
            -- Joker loses its stickers. Perishable Jokers are eligible; they
            -- are cleaned up below before receiving Eternal.
            local order = {}
            local pool = {}
            for i, joker in ipairs(G.jokers.cards) do
                order[joker] = i
                if joker.config.center.eternal_compat and not joker.ability.eternal then
                    pool[#pool + 1] = joker
                end
            end
            pseudoshuffle(pool, pseudoseed('ankh_eternal'))

            local targets = {}
            for i = 1, math.min(2, #pool) do
                targets[#targets + 1] = pool[i]
            end
            -- Juice the chosen Jokers left to right, regardless of the order
            -- the shuffle picked them in.
            table.sort(targets, function(a, b)
                return (order[a] or 0) < (order[b] or 0)
            end)

            G.E_MANAGER:add_event(Event({
                trigger = 'after',
                delay = 0.4,
                func = function()
                    play_sound('timpani')

                    remove_run_stickers(selected)
                    selected:juice_up(0.3, 0.5)

                    -- Let the cleanup read before revealing the new Eternals.
                    G.E_MANAGER:add_event(Event({
                        trigger = 'after',
                        delay = 0.2,
                        func = function()
                            for i, joker in ipairs(targets) do
                                G.E_MANAGER:add_event(Event({
                                    trigger = 'after',
                                    delay = i == 1 and 0 or 0.1,
                                    func = function()
                                        clear_perishable(joker)
                                        joker:set_eternal(true)
                                        joker:juice_up(0.3, 0.5)
                                        return true
                                    end
                                }))
                            end

                            G.E_MANAGER:add_event(Event({
                                trigger = 'after',
                                delay = 0.1,
                                func = function()
                                    G.jokers:unhighlight_all()
                                    used_tarot:juice_up(0.3, 0.5)
                                    return true
                                end
                            }))
                            return true
                        end
                    }))
                    return true
                end
            }))
            delay(0.5)
        end
    })

    local apply_localization = function()
        local loc = localize('c_ankh_original')
        if QOL_BUNDLE.config.ankh_rework_enabled then
            loc = localize('c_ankh_modified')
        end
        QOL_BUNDLE.utils.apply_owned_loc("ankh_rework_enabled", "c_ankh", "Spectral", loc)
    end

    RIOSODU_SHARED.register_hook('on_game_start', function ()
        apply_localization()
        init_localization()
    end)
end

QOL_BUNDLE.funcs.get_ownership_spectral_ankh()
