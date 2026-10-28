-- qol-bundle/tests/spectral_reworks.lua
-- Wraith / Ankh / Hex beta reworks (all default off).
--
-- Wraith: duplicates a random Joker and makes every other Joker Perishable
--         (Eternal Jokers are skipped, money is untouched, no Rare Joker).
-- Ankh:   strips the vanilla run stickers (Eternal, Perishable, Rental) from
--         every Joker, then up to two random Eternal-compatible Jokers become
--         Eternal. Modded stickers and Pinned are intentionally untouched.
-- Hex:    gives Polychrome AND one random applicable sticker to the same
--         random Joker; no other Joker is destroyed or modified.

return function(T)
	local F = QOL_BUNDLE.funcs

	local function setup(test, seed, config_key, center_key, getter)
		T.apply_feature(config_key, center_key, getter)
		T.start_run(test, seed, 1)
		test:select_blind():assert()
	end

	local function count_eternal()
		local n = 0
		for _, joker in ipairs(G.jokers.cards) do
			if joker.ability.eternal then
				n = n + 1
			end
		end
		return n
	end

	-- === Wraith ==========================================================

	BInt.register_test("riosodu/qol_bundle/beta_wraith_duplicates_and_perishables", function(test)
		setup(test, "QOL_BETA_WRAITH_1", "wraith_rework_enabled", "c_wraith",
			F.get_ownership_spectral_wraith)
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_joker("j_misprint"):assert()
		test:spawn_consumable("c_wraith"):assert()

		local eternal = G.jokers.cards[1]
		eternal:set_eternal(true)
		test:assert_true(eternal.ability.eternal, "precondition: the first Joker is Eternal")

		local dollars_before = G.GAME.dollars
		local jokers_before = #G.jokers.cards

		-- Chosen Joker: index 2 in G.jokers.cards.
		test:mock("pseudorandom_element", 2)
		test:use_consumable("c_wraith"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		test:assert_eq(#G.jokers.cards, jokers_before + 1, "Wraith should add exactly one copy")
		test:assert_eq(G.GAME.dollars, dollars_before, "Wraith must not set money to $0")

		local chosen = G.jokers.cards[2]
		local copy = G.jokers.cards[#G.jokers.cards]
		test:assert_eq(copy.config.center.key, chosen.config.center.key,
			"the new Joker should be a copy of the chosen Joker")
		test:assert_true(not chosen.ability.perishable, "the chosen Joker must not become Perishable")
		test:assert_true(not copy.ability.perishable, "the copy must not become Perishable")
		test:assert_true(not eternal.ability.perishable, "Eternal Jokers must not become Perishable")
		test:assert_true(G.jokers.cards[3].ability.perishable == true,
			"every other Joker should become Perishable")
		test:assert_eq(G.jokers.cards[3].ability.perish_tally, G.GAME.perishable_rounds,
			"a newly Perishable Joker should get a fresh timer")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_wraith_single_joker", function(test)
		setup(test, "QOL_BETA_WRAITH_2", "wraith_rework_enabled", "c_wraith",
			F.get_ownership_spectral_wraith)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_wraith"):assert()

		test:mock("pseudorandom_element", 1)
		test:use_consumable("c_wraith"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		test:assert_eq(#G.jokers.cards, 2, "a single Joker should be duplicated")
		test:assert_true(not G.jokers.cards[1].ability.perishable,
			"the single source Joker must not become Perishable")
		test:assert_true(not G.jokers.cards[2].ability.perishable,
			"the copy must not become Perishable")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_wraith_accelerates_perishable_timer", function(test)
		setup(test, "QOL_BETA_WRAITH_TIMER", "wraith_rework_enabled", "c_wraith",
			F.get_ownership_spectral_wraith)
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_joker("j_misprint"):assert()
		test:spawn_joker("j_abstract"):assert()
		test:spawn_consumable("c_wraith"):assert()

		local source, three, last, expired = G.jokers.cards[1], G.jokers.cards[2],
			G.jokers.cards[3], G.jokers.cards[4]

		source:set_perishable(true)
		source.ability.perish_tally = 4

		three:set_perishable(true)
		three.ability.perish_tally = 3

		last:set_perishable(true)
		last.ability.perish_tally = 1

		expired:set_perishable(true)
		expired.ability.perish_tally = 0
		expired:set_debuff(true)
		test:assert_true(expired.debuff, "precondition: the expired Joker is disabled")

		-- Chosen Joker: index 1.
		test:mock("pseudorandom_element", 1)
		test:use_consumable("c_wraith"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		test:assert_eq(source.ability.perish_tally, 4,
			"the chosen Joker's timer must not change")
		test:assert_eq(G.jokers.cards[#G.jokers.cards].ability.perish_tally, 4,
			"the copy must inherit the timer without advancing it")
		test:assert_eq(three.ability.perish_tally, 2,
			"an existing Perishable timer should advance by one round")
		test:assert_eq(last.ability.perish_tally, 0,
			"a Joker on its last round should expire")
		test:assert_true(last.debuff, "the expiring Joker should be disabled immediately")
		test:assert_eq(expired.ability.perish_tally, 0,
			"an already expired timer must not be reset or go negative")
		test:assert_true(expired.debuff, "an already expired Joker should stay disabled")
	end)

	-- === Ankh ============================================================

	BInt.register_test("riosodu/qol_bundle/beta_ankh_strips_selected_and_eternalizes_two", function(test)
		setup(test, "QOL_BETA_ANKH_1", "ankh_rework_enabled", "c_ankh",
			F.get_ownership_spectral_ankh)
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_joker("j_ice_cream"):assert()
		test:spawn_joker("j_misprint"):assert()
		test:spawn_joker("j_abstract"):assert()
		test:spawn_consumable("c_ankh"):assert()

		local a, b, c, d, e = G.jokers.cards[1], G.jokers.cards[2], G.jokers.cards[3],
			G.jokers.cards[4], G.jokers.cards[5]
		local a_cost, a_sell_cost = a.cost, a.sell_cost

		-- Selected Joker: Eternal + Rental + Pinned. Eternal makes it ineligible
		-- for the random Eternal pool before the strip.
		a:set_eternal(true)
		a:set_rental(true)
		a:add_sticker("pinned", true)
		b:set_eternal(true)

		-- d is eligible despite being Perishable; it must be cleansed before
		-- receiving Eternal. Make it expired to exercise the debuff cleanup.
		d:set_perishable(true)
		d.ability.perish_tally = 0
		d:set_debuff(true)

		test:assert_eq(a.cost, 1, "precondition: Rental sets the Joker price to $1")
		test:assert_true(a.pinned, "precondition: a Pinned sticker is present")
		test:assert_true(d.debuff, "precondition: the expired Perishable Joker is disabled")

		G.jokers:add_to_highlighted(a, true)
		test:assert_eq(#G.jokers.highlighted, 1, "precondition: exactly one selected Joker")

		test:use_consumable("c_ankh"):assert()
		BInt._wait.stable_drain()

		test:assert_eq(#G.jokers.cards, 5, "Ankh must not destroy or copy Jokers")
		test:assert_eq(#G.jokers.highlighted, 0, "using Ankh should clear the selection")

		-- Selected Joker loses the three run stickers; Pinned survives.
		test:assert_true(not a.ability.eternal, "the selected Joker should lose Eternal")
		test:assert_true(not a.ability.perishable, "the selected Joker should not be Perishable")
		test:assert_true(a.ability.perish_tally == nil, "the selected Joker should lose the tally")
		test:assert_true(not a.ability.rental, "the selected Joker should lose Rental")
		test:assert_true(a.pinned, "Pinned is intentionally out of scope and should survive")
		test:assert_eq(a.cost, a_cost, "removing Rental should restore the Joker's cost")
		test:assert_eq(a.sell_cost, a_sell_cost, "removing Rental should restore the sell cost")

		-- Existing Eternal and incompatible Jokers stay untouched.
		test:assert_true(b.ability.eternal, "an existing Eternal Joker should stay Eternal")
		test:assert_true(not c.ability.eternal, "an eternal-incompatible Joker must not gain Eternal")

		-- d/e are the only eligible Jokers, so both become Eternal. d is also
		-- cleansed of Perishable and its expired debuff before becoming Eternal.
		test:assert_true(d.ability.eternal, "the Perishable eligible Joker should become Eternal")
		test:assert_true(not d.ability.perishable, "the random target should lose Perishable")
		test:assert_true(d.ability.perish_tally == nil, "the random target should lose the tally")
		test:assert_true(not d.debuff, "the expired Perishable target should be re-enabled")
		test:assert_true(d.added_to_deck, "the re-enabled target should be back in the deck")
		test:assert_true(e.ability.eternal, "the clean eligible Joker should become Eternal")

		-- a was Eternal before use, so it is not randomly re-Eternalized.
		test:assert_eq(count_eternal(), 3,
			"only the existing Eternal and the two eligible Jokers should be Eternal")
		test:assert_true(not a.ability.eternal, "the selected Eternal Joker must not be re-Eternalized")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_ankh_requires_selection", function(test)
		setup(test, "QOL_BETA_ANKH_SELECT", "ankh_rework_enabled", "c_ankh",
			F.get_ownership_spectral_ankh)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_ankh"):assert()

		local ankh = G.consumeables.cards[#G.consumeables.cards]
		test:assert_false(ankh:can_use_consumeable(), "Ankh needs a selected Joker")

		G.jokers.cards[1]:click()
		test:assert_eq(#G.jokers.highlighted, 1, "clicking a Joker should select it")
		test:assert_true(ankh:can_use_consumeable(), "one selected Joker should enable Ankh")
		G.jokers:unhighlight_all()
	end)

	BInt.register_test("riosodu/qol_bundle/beta_ankh_single_expired_perishable_becomes_eternal", function(test)
		setup(test, "QOL_BETA_ANKH_EXPIRED", "ankh_rework_enabled", "c_ankh",
			F.get_ownership_spectral_ankh)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_ankh"):assert()

		local joker = G.jokers.cards[1]
		joker:set_perishable(true)
		joker.ability.perish_tally = 0
		joker:set_debuff(true)
		test:assert_true(joker.debuff, "precondition: the expired Perishable Joker is disabled")

		G.jokers:add_to_highlighted(joker, true)
		test:use_consumable("c_ankh"):assert()
		BInt._wait.stable_drain()

		test:assert_true(not joker.ability.perishable, "the expired Perishable sticker should be removed")
		test:assert_true(joker.ability.perish_tally == nil, "the Perishable tally should be cleared")
		test:assert_true(not joker.debuff, "removing an expired Perishable should re-enable the Joker")
		test:assert_true(joker.added_to_deck, "the re-enabled Joker should be back in the deck")
		test:assert_true(joker.ability.eternal,
			"a single eligible Joker should become Eternal after being cleansed")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_ankh_controller_selects_joker", function(test)
		setup(test, "QOL_BETA_ANKH_CONTROLLER", "ankh_rework_enabled", "c_ankh",
			F.get_ownership_spectral_ankh)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_ankh"):assert()

		local joker = G.jokers.cards[1]
		local ankh = G.consumeables.cards[#G.consumeables.cards]
		local old_controller = G.CONTROLLER.HID.controller

		local ok, err = pcall(function()
			G.CONTROLLER.HID.controller = true
			joker:click()
			G.jokers:update(0)
		end)
		G.CONTROLLER.HID.controller = old_controller
		if not ok then
			error(err)
		end

		test:assert_eq(#G.jokers.highlighted, 1,
			"a controller click should select exactly one Joker")
		test:assert_true(G.jokers.highlighted[1] == joker,
			"the controller-selected Joker should stay highlighted across updates")
		test:assert_true(ankh:can_use_consumeable(),
			"the controller-selected Joker should enable Ankh")
		G.jokers:unhighlight_all()
	end)

	-- === Hex =============================================================

	BInt.register_test("riosodu/qol_bundle/beta_hex_polychrome_and_sticker_on_one_joker", function(test)
		setup(test, "QOL_BETA_HEX_1", "hex_rework_enabled", "c_hex",
			F.get_ownership_spectral_hex)
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_joker("j_misprint"):assert()
		test:spawn_consumable("c_hex"):assert()

		local jokers_before = #G.jokers.cards

		-- Target: index 2. Sticker: index 2 of the candidate list (Perishable,
		-- since the target has no incompatible stickers).
		test:mock("pseudorandom_element", 2)
		test:mock("pseudorandom_element", 2)
		test:use_consumable("c_hex"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		local target = G.jokers.cards[2]
		test:assert_eq(#G.jokers.cards, jokers_before, "Hex must not destroy any Joker")
		test:assert_true(target.edition and target.edition.polychrome,
			"the target Joker should gain Polychrome")
		test:assert_true(target.ability.perishable == true,
			"the same Joker should gain the rolled sticker")
		for i, joker in ipairs(G.jokers.cards) do
			if i ~= 2 then
				test:assert_true(not joker.edition, "other Jokers must not gain an edition")
				test:assert_true(not joker.ability.eternal and not joker.ability.perishable
					and not joker.ability.rental, "other Jokers must not gain a sticker")
			end
		end
	end)

	BInt.register_test("riosodu/qol_bundle/beta_hex_never_perishable_on_eternal", function(test)
		setup(test, "QOL_BETA_HEX_2", "hex_rework_enabled", "c_hex",
			F.get_ownership_spectral_hex)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_hex"):assert()

		local target = G.jokers.cards[1]
		target:set_eternal(true)
		test:assert_true(target.ability.eternal, "precondition: the target is Eternal")

		-- The Perishable slot in the candidate list no longer exists once the
		-- target is Eternal: the only applicable sticker left is Rental.
		test:mock("pseudorandom_element", 1)
		test:mock("pseudorandom_element", 1)
		test:use_consumable("c_hex"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		test:assert_true(target.edition and target.edition.polychrome,
			"the Eternal Joker should still gain Polychrome")
		test:assert_true(not target.ability.perishable,
			"an Eternal Joker must never become Perishable")
		test:assert_true(target.ability.rental == true,
			"the fallback sticker should come from the filtered candidate list")
	end)
end
