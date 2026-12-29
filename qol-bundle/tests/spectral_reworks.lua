-- qol-bundle/tests/spectral_reworks.lua
-- Wraith (default on) / Ankh and Hex (beta, default off) reworks.
--
-- Wraith: duplicates a random Joker and makes every other Joker Perishable
--         (Eternal Jokers are skipped, money is untouched, no Rare Joker).
-- Ankh:   strips the vanilla run stickers (Eternal, Perishable, Rental) from
--         every Joker, then up to two random Eternal-compatible Jokers become
--         Eternal. Modded stickers and Pinned are intentionally untouched.
-- Hex:    gives Polychrome AND one random Eternal, Perishable or Rental to
--         the same random Joker; no other Joker is destroyed or modified.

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

	BInt.register_test("riosodu/qol_bundle/wraith_duplicates_and_perishables", function(test)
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

	BInt.register_test("riosodu/qol_bundle/wraith_single_joker", function(test)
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

	BInt.register_test("riosodu/qol_bundle/wraith_accelerates_perishable_timer", function(test)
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

	BInt.register_test("riosodu/qol_bundle/wraith_copies_without_free_slot", function(test)
		setup(test, "QOL_BETA_WRAITH_FULL", "wraith_rework_enabled", "c_wraith",
			F.get_ownership_spectral_wraith)
		local limit = G.jokers.config.card_limit
		for _ = 1, limit do
			test:spawn_joker("j_joker"):assert()
		end
		test:spawn_consumable("c_wraith"):assert()
		test:assert_eq(#G.jokers.cards, limit, "precondition: every Joker slot is full")

		local wraith = G.consumeables.cards[#G.consumeables.cards]
		test:assert_true(wraith:can_use_consumeable(),
			"reworked Wraith should be usable with no free Joker slot")
		test:assert_eq(G.jokers.config.card_limit, limit,
			"the usability check must restore the Joker limit")

		test:mock("pseudorandom_element", 1)
		test:use_consumable("c_wraith"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		test:assert_eq(#G.jokers.cards, limit + 1,
			"Wraith should add its copy even when the Joker row is full")
		local chosen = G.jokers.cards[1]
		local copy = G.jokers.cards[#G.jokers.cards]
		test:assert_eq(copy.config.center.key, chosen.config.center.key,
			"the new Joker should be a copy of the chosen Joker")
		test:assert_true(not chosen.ability.perishable, "the chosen Joker must not become Perishable")
		test:assert_true(not copy.ability.perishable, "the copy must not become Perishable")
		for i = 2, limit do
			test:assert_true(G.jokers.cards[i].ability.perishable,
				"every other pre-existing Joker should become Perishable")
		end
	end)

	BInt.register_test("riosodu/qol_bundle/wraith_requires_a_joker", function(test)
		setup(test, "QOL_BETA_WRAITH_EMPTY", "wraith_rework_enabled", "c_wraith",
			F.get_ownership_spectral_wraith)
		test:spawn_consumable("c_wraith"):assert()

		local wraith = G.consumeables.cards[#G.consumeables.cards]
		test:assert_false(wraith:can_use_consumeable(),
			"reworked Wraith needs at least one Joker to copy")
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

	--- Snapshot the current Joker references so a test can prove that using
	--- Hex did not destroy (or replace) any of them.
	local function snapshot_jokers()
		local refs = {}
		for i, joker in ipairs(G.jokers.cards) do
			refs[i] = joker
		end
		return refs
	end

	local function assert_same_jokers(test, refs)
		test:assert_eq(#G.jokers.cards, #refs, "Hex must not destroy or create Jokers")
		for i, joker in ipairs(refs) do
			test:assert_true(G.jokers.cards[i] == joker,
				"Joker " .. i .. " must still be the same card after Hex")
		end
	end

	local function has_run_sticker(joker)
		return joker.ability.eternal or joker.ability.perishable or joker.ability.rental
	end

	--- create_card() polls a random edition for every spawned Joker, even when
	--- a key is forced. Strip them so the target pool and index mocks are
	--- deterministic.
	local function clear_editions()
		for _, joker in ipairs(G.jokers.cards) do
			if joker.edition then
				joker:set_edition(nil, true, true)
			end
		end
	end

	BInt.register_test("riosodu/qol_bundle/beta_hex_polychrome_and_sticker_on_one_joker", function(test)
		setup(test, "QOL_BETA_HEX_1", "hex_rework_enabled", "c_hex",
			F.get_ownership_spectral_hex)
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_joker("j_misprint"):assert()
		test:spawn_consumable("c_hex"):assert()

		clear_editions()
		local refs = snapshot_jokers()

		-- The SMODS takeover must actually be installed on the live center:
		-- issue #11 reported vanilla Hex behavior, i.e. the custom use was
		-- missing at use time.
		test:assert_true(type(G.P_CENTERS.c_hex.use) == "function",
			"the c_hex takeover should install a custom use")
		test:assert_true(G.P_CENTERS.c_hex.taken_ownership == true,
			"c_hex should be marked as taken over")

		-- Target: index 2. Sticker: index 2 of the candidate list (Perishable,
		-- since the target has no incompatible stickers).
		test:mock("pseudorandom_element", 2)
		test:mock("pseudorandom_element", 2)
		test:use_consumable("c_hex"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		local target = refs[2]
		assert_same_jokers(test, refs)
		test:assert_true(target.edition and target.edition.polychrome,
			"the target Joker should gain Polychrome")
		test:assert_eq(target.edition.key, "e_polychrome",
			"the edition key should be SMODS' e_polychrome")
		test:assert_true(target.ability.perishable == true,
			"the same Joker should gain the rolled sticker")
		test:assert_eq(target.ability.perish_tally, G.GAME.perishable_rounds,
			"a newly Perishable Joker should get a fresh timer")
		for i, joker in ipairs(refs) do
			if i ~= 2 then
				test:assert_true(not joker.edition, "other Jokers must not gain an edition")
				test:assert_true(not has_run_sticker(joker),
					"only the Polychromed Joker may gain the rolled modifier")
			end
		end
	end)

	BInt.register_test("riosodu/qol_bundle/beta_hex_never_perishable_on_eternal", function(test)
		setup(test, "QOL_BETA_HEX_2", "hex_rework_enabled", "c_hex",
			F.get_ownership_spectral_hex)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_hex"):assert()

		clear_editions()
		local refs = snapshot_jokers()
		local target = refs[1]
		target:set_eternal(true)
		test:assert_true(target.ability.eternal, "precondition: the target is Eternal")

		-- The Perishable slot in the candidate list no longer exists once the
		-- target is Eternal: the only applicable sticker left is Rental.
		test:mock("pseudorandom_element", 1)
		test:mock("pseudorandom_element", 1)
		test:use_consumable("c_hex"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		assert_same_jokers(test, refs)
		test:assert_true(target.edition and target.edition.polychrome,
			"the Eternal Joker should still gain Polychrome")
		test:assert_eq(target.edition.key, "e_polychrome",
			"the edition key should be e_polychrome")
		test:assert_true(not target.ability.perishable,
			"an Eternal Joker must never become Perishable")
		test:assert_true(target.ability.rental == true,
			"the fallback sticker should come from the filtered candidate list")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_hex_skips_editioned_jokers", function(test)
		setup(test, "QOL_BETA_HEX_EDITIONED", "hex_rework_enabled", "c_hex",
			F.get_ownership_spectral_hex)
		for _ = 1, 4 do
			test:spawn_joker("j_joker"):assert()
		end
		test:spawn_consumable("c_hex"):assert()

		clear_editions()
		local refs = snapshot_jokers()
		test:assert_true(refs[1] ~= refs[2] and refs[2] ~= refs[3] and refs[3] ~= refs[4],
			"precondition: the spawned Jokers should be distinct cards")
		test:assert_true(not refs[2].edition and not refs[3].edition and not refs[4].edition,
			"precondition: the other Jokers should start editionless")
		local editioned = refs[1]
		editioned:set_edition("e_foil", true, true)
		test:assert_true(not refs[2].edition,
			"setting Foil on one Joker must not leak to another")
		test:assert_eq(editioned.edition and editioned.edition.key, "e_foil",
			"precondition: the first Joker is Foil")

		-- The target pool is {2, 3, 4}; index 2 selects the third Joker.
		-- Sticker index 3 is Rental on a clean target.
		test:mock("pseudorandom_element", 2)
		test:mock("pseudorandom_element", 3)
		test:use_consumable("c_hex"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		local target = refs[3]
		assert_same_jokers(test, refs)
		local function describe(joker)
			return (joker.edition and joker.edition.key or "no-edition")
				.. "/rental:" .. tostring(joker.ability.rental == true)
				.. "/perishable:" .. tostring(joker.ability.perishable == true)
				.. "/eternal:" .. tostring(joker.ability.eternal == true)
		end
		test:assert_eq(editioned.edition and editioned.edition.key, "e_foil",
			"an editioned Joker must be skipped and keep its edition")
		test:assert_true(not has_run_sticker(editioned),
			"the skipped Joker must not gain a sticker")
		test:assert_true(target.edition and target.edition.polychrome,
			"the chosen editionless Joker should gain Polychrome: "
				.. describe(refs[1]) .. " | " .. describe(refs[2]) .. " | "
				.. describe(refs[3]) .. " | " .. describe(refs[4]))
		test:assert_true(target.ability.rental == true,
			"the same Joker should gain the rolled modifier")
		test:assert_true(not refs[2].edition and not refs[4].edition,
			"untouched Jokers must not gain an edition")
		test:assert_true(not has_run_sticker(refs[2]) and not has_run_sticker(refs[4]),
			"untouched Jokers must not gain a sticker")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_hex_only_rolls_vanilla_stickers", function(test)
		setup(test, "QOL_BETA_HEX_MODDED_STICKER", "hex_rework_enabled", "c_hex",
			F.get_ownership_spectral_hex)
		test:spawn_joker("j_joker"):assert()
		test:spawn_consumable("c_hex"):assert()

		clear_editions()
		local target = G.jokers.cards[1]
		local fake_key = "qolb_test_hex_sticker"
		SMODS.Stickers[fake_key] = {
			key = fake_key,
			apply = function(self, card, val)
				card.ability[self.key] = val
			end,
		}
		table.insert(SMODS.Sticker.obj_buffer, fake_key)

		-- Index 4 only exists if the fake modded sticker is considered.
		test:mock("pseudorandom_element", 1)
		test:mock("pseudorandom_element", 4)
		local ok, err = pcall(function()
			test:use_consumable("c_hex"):assert()
			BInt._wait.stable_drain()
		end)

		SMODS.Stickers[fake_key] = nil
		for i, key in ipairs(SMODS.Sticker.obj_buffer) do
			if key == fake_key then
				table.remove(SMODS.Sticker.obj_buffer, i)
				break
			end
		end
		test:clear_all_mocks()

		if not ok then
			error(err)
		end
		test:assert_true(target.edition and target.edition.polychrome,
			"the target should still gain Polychrome")
		test:assert_true(not target.ability[fake_key],
			"a modded sticker must never be applied by the Hex rework")
		test:assert_true(not has_run_sticker(target),
			"an out-of-range sticker roll should skip the sticker")
	end)

	BInt.register_test("riosodu/qol_bundle/beta_hex_survives_prototype_rebuild", function(test)
		T.apply_feature("hex_rework_enabled", "c_hex", F.get_ownership_spectral_hex)
		local installed = G.P_CENTERS.c_hex.use
		test:assert_true(type(installed) == "function",
			"precondition: the takeover installed our use")

		G:init_item_prototypes()
		test:assert_true(type(G.P_CENTERS.c_hex.use) == "function",
			"the custom use should survive Game:init_item_prototypes")
		test:assert_true(G.P_CENTERS.c_hex.use == installed,
			"the same takeover should be re-injected after a rebuild")
		test:assert_true(QOL_BUNDLE.utils.is_owned("hex_rework_enabled", "c_hex"),
			"ownership should survive Game:init_item_prototypes")

		T.start_run(test, "QOL_BETA_HEX_REBUILD", 1)
		test:select_blind():assert()
		test:spawn_joker("j_joker"):assert()
		test:spawn_joker("j_greedy_joker"):assert()
		test:spawn_consumable("c_hex"):assert()

		clear_editions()
		local refs = snapshot_jokers()
		test:mock("pseudorandom_element", 1)
		test:mock("pseudorandom_element", 1)
		test:use_consumable("c_hex"):assert()
		test:clear_all_mocks()
		BInt._wait.stable_drain()

		assert_same_jokers(test, refs)
		test:assert_true(refs[1].edition and refs[1].edition.polychrome,
			"Polychrome should apply after a prototype rebuild")
		test:assert_true(refs[1].ability.eternal == true,
			"the sticker should apply after a prototype rebuild")
		test:assert_true(not has_run_sticker(refs[2]),
			"the other Joker must not gain the rolled modifier")
	end)
end
