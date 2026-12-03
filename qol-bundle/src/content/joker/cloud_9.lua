-- Override Cloud 9 to make it Common while keeping its $7 cost.
function QOL_BUNDLE.funcs.get_ownership_joker_cloud_9()
    if not QOL_BUNDLE.config.cloud_9_common_enabled then
        return
    end

    QOL_BUNDLE.state.cloud_9 = QOL_BUNDLE.utils.take_ownership(SMODS.Joker, 'j_cloud_9', "cloud_9_common_enabled", {
        rarity = 1, -- Common (was 2 - Uncommon)
        cost = 7,   -- unchanged
    })
end

QOL_BUNDLE.funcs.get_ownership_joker_cloud_9()
