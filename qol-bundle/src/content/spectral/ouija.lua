-- Override Ouija spectral card to enable card selection
function QOL_BUNDLE.funcs.get_ownership_spectral_ouija()
    if not QOL_BUNDLE.config.ouija_control_enabled then
        return
    end

    QOL_BUNDLE.state.ouija = QOL_BUNDLE.utils.take_ownership(SMODS.Consumable, 'c_ouija', "ouija_control_enabled", {
        config = {
            max_highlighted = 1
        }
    })

    local apply_localization = function()
        local loc_text = localize('ouija_loc_text_original')

        if QOL_BUNDLE.config.ouija_control_enabled then
            loc_text = localize('ouija_loc_text_controlled')
        end

        QOL_BUNDLE.utils.apply_owned_loc("ouija_control_enabled", "c_ouija", "Spectral", loc_text)
    end

    RIOSODU_SHARED.register_hook('on_game_start', function ()
        apply_localization()
        init_localization()
    end)
end

QOL_BUNDLE.funcs.get_ownership_spectral_ouija()