-- qol-bundle/tests/ownership_fixture.lua
-- Real higher-priority takeover fixture. Registers only when the fixture mod is
-- installed, so the normal suite is unaffected.

return function(T)
	if not next(SMODS.find_mod("qolb_test_takeover")) then
		return
	end

	local CASES = {
		{
			config_key = "square_joker_enabled",
			center_key = "j_square",
			set = "Joker",
			qol_text = "Each scoring card has",
		},
		{
			config_key = "sigil_control_enabled",
			center_key = "c_sigil",
			set = "Spectral",
			qol_text = "selected card",
		},
		{
			config_key = "enhanced_magic_trick_enabled",
			center_key = "v_magic_trick",
			set = "Voucher",
			qol_text = "may appear with",
		},
		{
			config_key = "mime_rare_enabled",
			center_key = "j_mime",
		},
	}

	local function mod_priority(id)
		local mod = SMODS.Mods[id]
		if type(mod) == "table" and mod[1] then
			mod = mod[1]
		end
		return mod and mod.priority
	end

	BInt.register_test("riosodu/qol_fixture/ownership_fixture_load_order", function(test)
		local fixture_priority = mod_priority("qolb_test_takeover")
		local qol_priority = mod_priority("qol_bundle")
		test:assert_true(fixture_priority ~= nil and qol_priority ~= nil,
			"both mods should expose their priority")
		test:assert_true(fixture_priority > qol_priority,
			"the fixture should load after QoL Bundle")
		test:assert_true(QOL_BUNDLE.utils.is_owned("baron_uncommon_enabled", "j_baron"),
			"QoL should still own content the fixture does not touch")
	end)

	BInt.register_test("riosodu/qol_fixture/ownership_fixture_detects_takeovers", function(test)
		for _, case in ipairs(CASES) do
			test:assert_false(QOL_BUNDLE.utils.is_owned(case.config_key, case.center_key),
				case.center_key .. " should be owned by the fixture")
			test:assert_true(QOL_BUNDLE.utils.get_ownership_warning(case.config_key) ~= nil,
				case.config_key .. " should report the conflict")
		end
	end)

	BInt.register_test("riosodu/qol_fixture/ownership_fixture_keeps_tooltips", function(test)
		for _, case in ipairs(CASES) do
			if case.qol_text then
				local text = T.loc_text(case.set, case.center_key)
				test:assert_true(T.loc_contains(text, "TAKEOVER FIXTURE"),
					case.center_key .. " should keep the fixture tooltip")
				test:assert_false(T.loc_contains(text, case.qol_text),
					case.center_key .. " must not show QoL's reworked tooltip")
			end
		end
	end)

	BInt.register_test("riosodu/qol_fixture/ownership_fixture_menu_warning", function(test)
		local warning = localize("qolb_ownership_warning")
		test:assert_true(warning ~= "ERROR", "the warning localization key should exist")

		local boxes = QOL_BUNDLE.UI.getAllConfigOptionBoxes()
		test:assert_true(T.ui_contains_text(boxes, warning),
			"the config menu should show the conflict warning")
	end)
end
