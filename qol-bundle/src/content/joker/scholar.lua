-- Override Scholar: played enhanced Aces give X1.5 Mult when scored.
-- Scholar becomes Uncommon and costs $6.
function QOL_BUNDLE.funcs.get_ownership_joker_scholar()
    if not QOL_BUNDLE.config.scholar_rework_enabled then
        return
    end

    QOL_BUNDLE.state.scholar = QOL_BUNDLE.utils.take_ownership(SMODS.Joker, 'j_scholar', "scholar_rework_enabled", {
        config = {
            extra = {
                Xmult = 1.5,
                -- Legacy fields read by vanilla UI and Joker Display.
                mult = 0,
                chips = 0,
            }
        },
        rarity = 2, -- Uncommon (was 1 - Common)
        cost = 6,   -- Was $4
        loc_vars = function(self, info_queue, center)
            return {
                vars = {
                    center.ability.extra.Xmult, -- #1# - X Mult per enhanced Ace
                }
            }
        end,
        calculate = function(self, card, context)
            if context.individual and context.cardarea == G.play then
                local other = context.other_card
                if other and other:get_id() == 14 then
                    if next(SMODS.get_enhancements(other)) ~= nil then
                        return {
                            x_mult = card.ability.extra.Xmult,
                            colour = G.C.RED,
                            card = card,
                        }
                    end
                    -- Claim the scored Ace so the vanilla Scholar branch
                    -- cannot run against the reworked extra fields.
                    return {}
                end
            end
        end
    })

    local apply_localization = function()
        local loc = localize('j_scholar_original')
        if QOL_BUNDLE.config.scholar_rework_enabled then
            loc = localize('j_scholar_modified')
        end
        QOL_BUNDLE.utils.apply_owned_loc("scholar_rework_enabled", "j_scholar", "Joker", loc)
    end

    RIOSODU_SHARED.register_hook('on_game_start', function ()
        apply_localization()
        init_localization()
    end)
end

QOL_BUNDLE.funcs.get_ownership_joker_scholar()
