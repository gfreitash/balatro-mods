-- Override the Square Joker
function QOL_BUNDLE.funcs.get_ownership_joker_square()
    if not QOL_BUNDLE.config.square_joker_enabled then
        return
    end

    QOL_BUNDLE.state.square_joker = QOL_BUNDLE.utils.take_ownership(SMODS.Joker, 'j_square', "square_joker_enabled", {
        rarity = 2, -- Uncommon
        config = {
            extra = {
                chips = 0,
                chip_mod = 2,       -- Base +2 chips
                bonus_chip_mod = 4, -- +4 chips per successful roll
                odds = 2            -- 1 in 2 chance for bonus
            }
        },
        loc_vars = function(self, info_queue, center)
            local num, denom = SMODS.get_probability_vars(center, 1, center.ability.extra.odds, 'qolb_square_odds')
            return {
                vars = {
                    center.ability.extra.chips,
                    center.ability.extra.chip_mod,
                    num,
                    denom,
                    center.ability.extra.bonus_chip_mod
                }
            }
        end,
        update = function(self, card, dt)
            local function active()
                return G.STATES
                    and G.STATE == G.STATES.SELECTING_HAND
                    and G.hand
                    and #G.hand.highlighted == 4
                    and not card.debuff
                    and card.area == G.jokers
            end

            if active() and not card.qolb_square_juicing then
                card.qolb_square_juicing = true
                juice_card_until(card, function()
                    local still_active = active()
                    if not still_active then
                        card.qolb_square_juicing = false
                    end
                    return still_active
                end, true)
            end
        end,
        calculate = function(self, card, context)
            -- Handle the scaling when hand is played (before scoring).
            -- The guaranteed base gain applies immediately; each successful
            -- scoring card adds its bonus inside its juice event so the
            -- displayed chip total grows step by step.
            if context.before and #context.full_hand == 4 and not context.blueprint and not card.debuff then
                local delay_amount = 0.4
                local last_delay = 0
                local pending_bonus = 0

                card.ability.extra.chips = card.ability.extra.chips + card.ability.extra.chip_mod

                -- Check scoring cards from context.scoring_hand and roll for each
                if context.scoring_hand then
                    for i, scoring_card in ipairs(context.scoring_hand) do
                        -- Debuffed cards do not score, so they cannot roll
                        if not scoring_card.debuff
                            and SMODS.pseudorandom_probability(card, 'square_joker_' .. scoring_card.unique_val, 1, card.ability.extra.odds) then
                            pending_bonus = pending_bonus + card.ability.extra.bonus_chip_mod
                            last_delay = delay_amount * i
                            -- Add visual effect on the scoring card with delay
                            G.E_MANAGER:add_event(Event({
                                trigger = 'after',
                                blocking = true,
                                blockable = true,
                                delay = last_delay, -- Sequential delay
                                func = function()
                                    -- Read the current total so later events never
                                    -- overwrite an earlier event's addition
                                    card.ability.extra.chips = card.ability.extra.chips + card.ability.extra.bonus_chip_mod
                                    local pending = card.qolb_square_pending or 0
                                    if pending > 0 then
                                        card.qolb_square_pending = math.max(0, pending - card.ability.extra.bonus_chip_mod)
                                    end
                                    attention_text({
                                        major = card,
                                        backdrop_colour = G.C.CHIPS,
                                        text = localize('k_upgrade_ex'),
                                        scale = 0.8,
                                        hold = (1 + delay_amount + 0.2)/G.SETTINGS.GAMESPEED,
                                        align = 'bm',
                                    })
                                    play_sound('chips2', 1, 0.4)
                                    card:juice_up(0.3, 0.5)
                                    scoring_card:juice_up(0.3, 0.5)
                                    delay(0.2)
                                    return true
                                end
                            }))
                        end
                    end
                end

                -- The juice events are delayed until after joker_main, so keep
                -- their bonuses pending for the current hand's chip contribution.
                card.qolb_square_pending = pending_bonus

                if last_delay > 0 then
                    delay(last_delay + 0.2)
                end
                return { }
            end

            -- Handle the actual chip contribution during scoring
            if context.joker_main then
                -- The pending bonuses are consumed by the juice events, not
                -- here: Blueprint/Brainstorm may evaluate this Joker more than
                -- once, and every copy must see the same final total.
                local pending = card.qolb_square_pending or 0
                local total = card.ability.extra.chips + pending
                return {
                    message = localize{type='variable',key='a_chips',vars={total}},
                    chip_mod = total,
                    colour = G.C.CHIPS
                }
            end

            return nil
        end
    })

    local apply_localization = function() 
        local loc = localize('j_square_original')
        if QOL_BUNDLE.config.square_joker_enabled then
            loc = localize('j_square_modified')
        end
        QOL_BUNDLE.utils.apply_owned_loc("square_joker_enabled", "j_square", "Joker", loc)
    end

    RIOSODU_SHARED.register_hook('on_game_start', function ()
        apply_localization()
        init_localization()
    end)
end

QOL_BUNDLE.funcs.get_ownership_joker_square()
