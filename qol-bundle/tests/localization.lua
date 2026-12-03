-- qol-bundle/tests/localization.lua
-- The Ankh and Hex rework tooltips use the sticker badge colours via
-- namespaced loc_colour keys registered when the spectral content loads.

return function(T)
	local F = QOL_BUNDLE.funcs

	BInt.register_test("riosodu/qol_bundle/ankh_tooltip_uses_sticker_colours", function(test)
		test:assert_eq(loc_colour("qolb_eternal"), G.C.ETERNAL,
			"Eternal should use the sticker badge colour")
		test:assert_eq(loc_colour("qolb_perishable"), G.C.PERISHABLE,
			"Perishable should use the sticker badge colour")
		test:assert_eq(loc_colour("qolb_rental"), G.C.RENTAL,
			"Rental should use the sticker badge colour")

		T.apply_feature("ankh_rework_enabled", "c_ankh", F.get_ownership_spectral_ankh)
		T.refresh_loc()

		local text = T.loc_text("Spectral", "c_ankh")
		test:assert_true(T.loc_contains(text, "qolb_eternal"),
			"the tooltip should use the Eternal badge colour")
		test:assert_true(T.loc_contains(text, "qolb_perishable"),
			"the tooltip should use the Perishable badge colour")
		test:assert_true(T.loc_contains(text, "qolb_rental"),
			"the tooltip should use the Rental badge colour")
	end)

	BInt.register_test("riosodu/qol_bundle/hex_tooltip_names_each_sticker", function(test)
		T.apply_feature("hex_rework_enabled", "c_hex", F.get_ownership_spectral_hex)
		T.refresh_loc()

		local text = T.loc_text("Spectral", "c_hex")
		test:assert_true(text == localize("c_hex_modified"),
			"the modified Hex tooltip should be applied")
		test:assert_true(T.loc_contains(text, "qolb_eternal"),
			"the Hex tooltip should name/colour Eternal")
		test:assert_true(T.loc_contains(text, "qolb_perishable"),
			"the Hex tooltip should name/colour Perishable")
		test:assert_true(T.loc_contains(text, "qolb_rental"),
			"the Hex tooltip should name/colour Rental")
	end)

	BInt.register_test("riosodu/qol_bundle/game_start_hooks_run_before_tests", function(test)
		test:assert_true(RIOSODU_SHARED.hooks.game_start_ran,
			"on_game_start hooks should finish before the suite starts")
	end)

	BInt.register_test("riosodu/qol_bundle/pt_br_uses_official_wording", function(test)
		local chunk = SMODS.load_file("localization/pt_BR.lua", QOL_BUNDLE.mod_id)
		test:assert_true(chunk ~= nil, "the pt_BR localization file should load")
		local pt = chunk()
		local dict = pt.misc.dictionary

		test:assert_eq(pt.descriptions.Joker.j_caino.name, "Canio",
			"the pt_BR tooltip should use the official Canio spelling")
		test:assert_eq(dict.qolb_caino_rework_label, "Ativar reformulação do Canio",
			"the Canio config label should use the official spelling")
		test:assert_eq(dict.qolb_caino_rework_info,
			"Canio destrói cartas de realeza jogadas e ganha X0.5 de Multi por carta destruída",
			"the Canio config info should use the official spelling")
		test:assert_eq(dict.qolb_hit_the_road_joker_label, "Ativar reformulação do Cai Fora",
			"the Hit the Road config label should use the base game name")
		test:assert_eq(dict.qolb_strength_two_cards_label,
			"Ativar Reformulação da Força de 2 Cartas",
			"the Strength config label should spell out Reformulação")
		test:assert_eq(dict.qolb_erosion_xmult_label,
			"Ativar reformulação da Erosão para X Multi",
			"the Erosion config label should use the noun form")
	end)
end
