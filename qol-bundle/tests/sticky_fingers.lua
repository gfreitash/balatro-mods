-- qol-bundle/tests/sticky_fingers.lua
-- Sticky Fingers touch compatibility. Registered ONLY when Sticky Fingers is
-- loaded (T.SF), i.e. in the runner's SF mode (--sf, default pattern
-- riosodu/sf). The main run stays Sticky Fingers-free.
--
-- The tests drive the real Controller press/release path with HID.touch set,
-- so they cover the same click path Sticky Fingers uses for taps.

return function(T)
	if not T.SF then
		return
	end

	local F = QOL_BUNDLE.funcs

	local function start_ankh(test, seed)
		T.apply_feature("ankh_rework_enabled", "c_ankh", F.get_ownership_spectral_ankh)
		T.start_run(test, seed, 1)
		test:select_blind():assert()
	end

	-- Simulate a touch tap on a Joker through the real Controller path.
	local function touch_tap(joker)
		local hid_keys = { 'controller', 'mouse', 'touch', 'pointer', 'last_type' }
		local old_hid = {}
		for _, key in ipairs(hid_keys) do
			old_hid[key] = G.CONTROLLER.HID[key]
		end
		local old_cursor = { x = G.CURSOR.T.x, y = G.CURSOR.T.y }
		local old_position = {
			x = G.CONTROLLER.cursor_position.x,
			y = G.CONTROLLER.cursor_position.y,
		}
		local old_hover = G.CONTROLLER.hovering.target
		local old_focus = G.CONTROLLER.focused.target
		local old_cursor_hover = G.CONTROLLER.cursor_hover.target
		local old_cursor_hover_T = {
			x = G.CONTROLLER.cursor_hover.T and G.CONTROLLER.cursor_hover.T.x,
			y = G.CONTROLLER.cursor_hover.T and G.CONTROLLER.cursor_hover.T.y,
		}
		local old_clicked = G.CONTROLLER.clicked.target

		local ok, err = pcall(function()
			G.CONTROLLER.HID.controller = false
			G.CONTROLLER.HID.mouse = false
			G.CONTROLLER.HID.touch = true
			G.CONTROLLER.HID.pointer = true
			G.CONTROLLER.HID.last_type = 'touch'

			local x = (joker.T.x + joker.T.w / 2) * G.TILESCALE * G.TILESIZE
			local y = (joker.T.y + joker.T.h / 2) * G.TILESCALE * G.TILESIZE
			G.CURSOR.T.x = x / (G.TILESCALE * G.TILESIZE)
			G.CURSOR.T.y = y / (G.TILESCALE * G.TILESIZE)
			G.CONTROLLER.cursor_position.x = x
			G.CONTROLLER.cursor_position.y = y
			G.CONTROLLER.cursor_hover.target = joker
			G.CONTROLLER.hovering.target = joker

			G.CONTROLLER:L_cursor_press(x, y)
			G.CONTROLLER:L_cursor_release(x, y)
			G.CONTROLLER:update(0)
		end)

		for _, key in ipairs(hid_keys) do
			G.CONTROLLER.HID[key] = old_hid[key]
		end
		G.CURSOR.T.x, G.CURSOR.T.y = old_cursor.x, old_cursor.y
		G.CONTROLLER.cursor_position.x = old_position.x
		G.CONTROLLER.cursor_position.y = old_position.y
		G.CONTROLLER.hovering.target = old_hover
		G.CONTROLLER.focused.target = old_focus
		G.CONTROLLER.cursor_hover.target = old_cursor_hover
		if G.CONTROLLER.cursor_hover.T and old_cursor_hover_T.x ~= nil then
			G.CONTROLLER.cursor_hover.T.x = old_cursor_hover_T.x
			G.CONTROLLER.cursor_hover.T.y = old_cursor_hover_T.y
		end
		G.CONTROLLER.clicked.target = old_clicked

		if not ok then
			error(err)
		end
	end

	BInt.register_test("riosodu/sf/sf_loaded_sanity", function(test)
		test:assert_true(T.SF, "Sticky Fingers should be loaded in SF mode")
		test:assert_true(next(SMODS.find_mod('eramdam.sticky-fingers')) ~= nil,
			"SMODS should know about Sticky Fingers")
	end)

	BInt.register_test("riosodu/sf/sf_touch_tap_selects_joker", function(test)
		start_ankh(test, "QOL_SF_TAP_1")
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_ankh"):assert()

		local joker = G.jokers.cards[1]
		local ankh = G.consumeables.cards[#G.consumeables.cards]

		touch_tap(joker)

		test:assert_eq(#G.jokers.highlighted, 1,
			"a touch tap should select exactly one Joker")
		test:assert_true(G.jokers.highlighted[1] == joker,
			"the tapped Joker should be the selected one")
		test:assert_true(ankh:can_use_consumeable(),
			"the touch-selected Joker should enable Ankh")

		G.jokers:unhighlight_all()
	end)

	BInt.register_test("riosodu/sf/sf_touch_ankh_flow", function(test)
		start_ankh(test, "QOL_SF_TAP_2")
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_joker("j_misprint"):assert()
		test:spawn_consumable("c_ankh"):assert()

		local a, b, c = G.jokers.cards[1], G.jokers.cards[2], G.jokers.cards[3]
		a:set_eternal(true)
		a:set_rental(true)

		touch_tap(a)
		test:assert_eq(#G.jokers.highlighted, 1, "the touch tap should select the Joker")

		test:use_consumable("c_ankh"):assert()
		BInt._wait.stable_drain()

		test:assert_true(not a.ability.eternal, "the selected Joker should lose Eternal")
		test:assert_true(not a.ability.rental, "the selected Joker should lose Rental")
		test:assert_true(b.ability.eternal, "an eligible Joker should become Eternal")
		test:assert_true(c.ability.eternal, "an eligible Joker should become Eternal")
		test:assert_eq(#G.jokers.highlighted, 0, "using Ankh should clear the selection")
	end)
end
