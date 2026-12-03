-- Override Marble Joker (beta): keeps adding a Stone card at blind selection
-- and earns $2 at the end of the round for each Stone card played. Only cards
-- in the played hand count, once per hand (not scoring events or retriggers).
-- The tally is stored on the Joker, so it starts when the Joker is acquired,
-- and it resets every round.
function QOL_BUNDLE.funcs.get_ownership_joker_marble()
    if not QOL_BUNDLE.config.marble_joker_rework_enabled then
        return
    end

    local DEFAULT_DOLLARS = 2

    local function read_extra(center)
        local extra = center and center.ability and center.ability.extra
        if type(extra) ~= 'table' then
            extra = {}
        end
        return {
            dollars = type(extra.dollars) == 'number' and extra.dollars or DEFAULT_DOLLARS,
            stones_played = type(extra.stones_played) == 'number' and extra.stones_played or 0,
            round_number = extra.round_number,
        }
    end

    local function mutable_extra(card)
        local extra = card.ability.extra
        if type(extra) ~= 'table' then
            extra = {}
            card.ability.extra = extra
        end
        extra.dollars = type(extra.dollars) == 'number' and extra.dollars or DEFAULT_DOLLARS
        extra.stones_played = type(extra.stones_played) == 'number' and extra.stones_played or 0
        -- Legacy fields from the old X Chips and pair-based reworks
        extra.xchips = nil
        extra.required = nil
        return extra
    end

    local function current_round()
        return G.GAME and G.GAME.round
    end

    local function reset_for_new_round(extra)
        local round = current_round()
        if round ~= nil and extra.round_number ~= round then
            extra.stones_played = 0
            extra.round_number = round
        end
    end

    local function count_played_stones(cards)
        local count = 0
        for _, card in ipairs(cards or {}) do
            if card and card.config and card.config.center
                and SMODS.has_enhancement(card, 'm_stone') then
                count = count + 1
            end
        end
        return count
    end

    local function pending_dollars(extra)
        return (extra.stones_played or 0) * (extra.dollars or DEFAULT_DOLLARS)
    end

    QOL_BUNDLE.state.marble_joker = QOL_BUNDLE.utils.take_ownership(SMODS.Joker, 'j_marble', "marble_joker_rework_enabled", {
        config = {
            extra = {
                dollars = DEFAULT_DOLLARS,
                stones_played = 0,
            }
        },
        loc_vars = function(self, info_queue, center)
            local extra = read_extra(center)
            -- A tally from a previous round has already been discarded.
            local round = current_round()
            if round ~= nil and extra.round_number ~= round then
                extra.stones_played = 0
            end
            return {
                vars = {
                    extra.dollars,           -- #1# - dollars per Stone card
                    pending_dollars(extra),  -- #2# - payout if the round ended now
                }
            }
        end,
        calculate = function(self, card, context)
            if context.before and not context.blueprint then
                local extra = mutable_extra(card)
                reset_for_new_round(extra)
                extra.stones_played = extra.stones_played + count_played_stones(context.full_hand)
                return {}
            end

            -- Never claim setting_blind: the vanilla Stone card creation must run.
            return nil
        end,
        calc_dollar_bonus = function(self, card)
            local extra = mutable_extra(card)
            reset_for_new_round(extra)

            local payout = pending_dollars(extra)
            extra.stones_played = 0 -- the tally is per round
            if payout > 0 then
                return payout
            end
        end
    })

    local apply_localization = function()
        local loc = localize('j_marble_original')
        if QOL_BUNDLE.config.marble_joker_rework_enabled then
            loc = localize('j_marble_modified')
        end
        QOL_BUNDLE.utils.apply_owned_loc("marble_joker_rework_enabled", "j_marble", "Joker", loc)
    end

    RIOSODU_SHARED.register_hook('on_game_start', function ()
        apply_localization()
        init_localization()
    end)
end

QOL_BUNDLE.funcs.get_ownership_joker_marble()
