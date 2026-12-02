-- qol-bundle/tests/ownership.lua
-- Ownership tracking, dynamic-tooltip gating and config-menu conflict warnings.

return function(T)
	local F = QOL_BUNDLE.funcs

	local function snapshot_registry()
		local entries, warned = {}, {}
		for key, value in pairs(QOL_BUNDLE.ownership.entries) do
			entries[key] = value
		end
		for key, value in pairs(QOL_BUNDLE.ownership.warned) do
			warned[key] = value
		end
		return entries, warned
	end

	local function restore_registry(entries, warned)
		QOL_BUNDLE.ownership.entries = entries
		QOL_BUNDLE.ownership.warned = warned
	end

	BInt.register_test("riosodu/qol_bundle/ownership_matches_boot_state", function(test)
		local overridden = {}
		for center_key, entry in pairs(QOL_BUNDLE.ownership.entries) do
			if entry.config_key and QOL_BUNDLE.config[entry.config_key]
				and not QOL_BUNDLE.utils.is_owned(entry.config_key, center_key) then
				overridden[#overridden + 1] = center_key
			end
		end
		table.sort(overridden)
		test:assert_eq(#overridden, 0,
			"boot-time takeovers should still own their centers: "
				.. table.concat(overridden, ", "))
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_tracks_live_takeover", function(test)
		T.apply_feature("square_joker_enabled", "j_square", F.get_ownership_joker_square)
		test:assert_true(QOL_BUNDLE.utils.is_owned("square_joker_enabled", "j_square"),
			"the live center should still be owned after take_ownership")
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_detects_later_takeover", function(test)
		T.apply_feature("square_joker_enabled", "j_square", F.get_ownership_joker_square)
		G.P_CENTERS.j_square.calculate = function() end

		test:assert_false(QOL_BUNDLE.utils.is_owned("square_joker_enabled", "j_square"),
			"replacing our callback should clear ownership")
		test:assert_true(QOL_BUNDLE.utils.get_ownership_warning("square_joker_enabled") ~= nil,
			"the config option should warn about the conflict")
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_detects_silent_takeover", function(test)
		T.apply_feature("enhanced_magic_trick_enabled", "v_magic_trick",
			F.get_ownership_voucher_magic_trick)
		test:assert_true(QOL_BUNDLE.utils.is_owned("enhanced_magic_trick_enabled", "v_magic_trick"),
			"precondition: the takeover is owned")

		-- Magic Trick passes an empty definition. A later silent takeover adds
		-- a callback, so ownership must be inferred from the center snapshot.
		G.P_CENTERS.v_magic_trick.calculate = function() end
		test:assert_false(QOL_BUNDLE.utils.is_owned("enhanced_magic_trick_enabled", "v_magic_trick"),
			"a later silent takeover should clear ownership")
		test:assert_true(
			QOL_BUNDLE.utils.get_ownership_warning("enhanced_magic_trick_enabled") ~= nil,
			"the voucher option should warn about the conflict")
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_preserves_other_mod_tooltip", function(test)
		local description = G.localization.descriptions.Spectral.c_hex
		local previous = description.text
		local ok, err = pcall(function()
			T.apply_feature("hex_rework_enabled", "c_hex", F.get_ownership_spectral_hex)
			local sentinel = { "TOOLTIP FROM ANOTHER MOD" }
			description.text = sentinel

			G.P_CENTERS.c_hex.use = function() end
			T.refresh_loc()

			test:assert_true(description.text == sentinel,
				"a tooltip owned by another mod must not be overwritten")
		end)
		description.text = previous
		if not ok then
			error(err)
		end
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_applies_own_tooltip", function(test)
		T.apply_feature("square_joker_enabled", "j_square", F.get_ownership_joker_square)
		T.refresh_loc()

		local text = T.loc_text("Joker", "j_square")
		test:assert_true(text == localize("j_square_modified"),
			"our modified tooltip should be applied while the takeover is still active")
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_warns_in_config_menu", function(test)
		-- Other tests restore centers without replaying their boot-time
		-- takeovers, so isolate this check to the feature under test.
		local saved_entries, saved_warned = snapshot_registry()
		QOL_BUNDLE.ownership.entries = {}
		QOL_BUNDLE.ownership.warned = {}

		local ok, err = pcall(function()
			T.apply_feature("square_joker_enabled", "j_square", F.get_ownership_joker_square)
			local warning = localize("qolb_ownership_warning")
			test:assert_true(warning ~= "ERROR", "the warning localization key should exist")

			local jokers
			for _, tab in ipairs(QOL_BUNDLE.UI.config_tabs) do
				if tab.id == "jokers" then
					jokers = tab
					break
				end
			end
			test:assert_true(jokers ~= nil, "missing jokers tab")

			local boxes = QOL_BUNDLE.UI.buildConfigTab(jokers, nil)
			test:assert_false(T.ui_contains_text(boxes, warning),
				"an owned option should not show a conflict warning")

			G.P_CENTERS.j_square.calculate = function() end
			boxes = QOL_BUNDLE.UI.buildConfigTab(jokers, nil)
			test:assert_true(T.ui_contains_text(boxes, warning),
				"an overridden option should show a conflict warning")
		end)

		restore_registry(saved_entries, saved_warned)
		if not ok then
			error(err)
		end
	end)

	BInt.register_test("riosodu/qol_bundle/ownership_warns_for_any_overridden_center", function(test)
		T.apply_feature("spectral_seal_clip_enabled", "c_familiar",
			F.get_ownership_spectral_enhanced)
		G.P_CENTERS.c_grim.use = function() end

		test:assert_true(
			QOL_BUNDLE.utils.get_ownership_warning("spectral_seal_clip_enabled") ~= nil,
			"one overridden center should warn for the shared option")
	end)
end
