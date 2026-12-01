-- Override DNA to make it Uncommon and cheaper
function QOL_BUNDLE.funcs.get_ownership_joker_dna()
    if not QOL_BUNDLE.config.dna_uncommon_enabled then
        return
    end

    QOL_BUNDLE.state.dna = QOL_BUNDLE.utils.take_ownership(SMODS.Joker, 'j_dna', "dna_uncommon_enabled", {
        rarity = 2, -- Uncommon (was 3 - Rare)
        cost = 6,   -- Cheaper (was 8)
    })
end

QOL_BUNDLE.funcs.get_ownership_joker_dna()
