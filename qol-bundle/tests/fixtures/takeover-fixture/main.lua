-- Test-only mod loaded after QoL Bundle (priority 60 > 50).
-- It silently takes ownership of several centers, mirroring Pokermon-Maelmc.

local function fixture_loc(name)
    return {
        ['en-us'] = {
            name = name,
            text = { 'TAKEOVER FIXTURE: ' .. name },
        },
    }
end

SMODS.Joker:take_ownership('j_square', {
    config = { extra = { chips = 0, chip_mod = 0, bonus_chip_mod = 0, odds = 1 } },
    calculate = function() return nil end,
    loc_txt = fixture_loc('Square Joker'),
}, true)

SMODS.Consumable:take_ownership('c_sigil', {
    config = { max_highlighted = 2 },
    loc_txt = fixture_loc('Sigil'),
}, true)

SMODS.Voucher:take_ownership('v_magic_trick', {
    config = { extra = 8 },
    calculate = function() return {} end,
    loc_txt = fixture_loc('Magic Trick'),
}, true)

SMODS.Joker:take_ownership('j_mime', {
    rarity = 1,
    cost = 4,
}, true)
