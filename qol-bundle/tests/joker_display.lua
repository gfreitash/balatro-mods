-- qol-bundle/tests/joker_display.lua
-- Joker Display integration: definition registration, ownership gating and
-- formula coverage. Stub tests run in every mode; real-Joker-Display tests
-- register only in JD mode.

return function(T)
	local INT = QOL_BUNDLE.integrations and QOL_BUNDLE.integrations.joker_display
	local F = QOL_BUNDLE.funcs

	local function new_stub()
		return {
			Definitions = {},
			evaluate_hand = function()
				return "Unknown", {}, {}
			end,
			calculate_card_triggers = function()
				return 1
			end,
		}
	end

	local function joker_card(extra, ability)
		local card = {
			ability = { extra = extra },
			joker_display_values = {},
		}
		for key, value in pairs(ability or {}) do
			card.ability[key] = value
		end
		return card
	end

	local function apply(config_key, center_key, getter)
		T.apply_feature(config_key, center_key, getter)
		QOL_BUNDLE.config.joker_display_support_enabled = true
	end

	local function with_game(game, fn)
		local old_game = G.GAME
		G.GAME = game
		local ok, err = pcall(fn)
		G.GAME = old_game
		if not ok then
			error(err)
		end
	end

	local function with_deck(starting, deck_size, fn)
		with_game({ starting_deck_size = starting }, function()
			local old_deck = G.playing_cards
			G.playing_cards = {}
			for i = 1, deck_size do
				G.playing_cards[i] = {}
			end
			local ok, err = pcall(fn)
			G.playing_cards = old_deck
			if not ok then
				error(err)
			end
		end)
	end

	local SECRET_HANDS = {
		["Five of a Kind"] = true,
		["Flush Five"] = true,
		["Flush House"] = true,
	}

	local function with_hands(levels, fn)
		local hands = {}
		for hand, level in pairs(levels) do
			hands[hand] = { level = level, visible = not SECRET_HANDS[hand] }
		end
		with_game({ hands = hands }, fn)
	end

	local function with_castle_group(group, suit, fn)
		with_game({
			current_round = {
				castle_card_group = group,
				castle_card = { suit = suit },
			},
		}, fn)
	end

	local function with_matador_state(boss, hands_played, fn)
		with_game({
			blind = { boss = boss },
			current_round = { hands_played = hands_played },
		}, fn)
	end

	local function fake_playing_card(suit, wild)
		return {
			base = { suit = suit },
			ability = { name = wild and "Wild Card" or nil },
			config = { center = { key = wild and "m_wild" or "m_plain" } },
			is_suit = function(self, target)
				return self.base.suit == target
			end,
		}
	end

	-- === Stub registration and gating =====================================

	BInt.register_test("riosodu/qol_bundle/jd_register_requires_definitions", function(test)
		test:assert_true(type(INT) == "table", "the integration namespace should exist")
		test:assert_true(type(INT.register) == "function", "register should be callable")
		INT.register(nil)
		INT.register({})
		INT.register({ Definitions = {} })
	end)

	BInt.register_test("riosodu/qol_bundle/jd_support_flag_gates_definitions", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)

		local jd = new_stub()
		QOL_BUNDLE.config.joker_display_support_enabled = false
		INT.register(jd)
		test:assert_true(jd.Definitions.j_erosion == nil,
			"the support flag should keep the original definition untouched")

		QOL_BUNDLE.config.joker_display_support_enabled = true
		INT.register(jd)
		test:assert_true(jd.Definitions.j_erosion ~= nil
			and jd.Definitions.j_erosion.qolb == true,
			"the support flag should install QoL definitions")
	end)

	BInt.register_test("riosodu/qol_bundle/jd_register_is_idempotent", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)
		local jd = new_stub()
		INT.register(jd)
		local first = jd.Definitions.j_erosion
		INT.register(jd)
		test:assert_true(first == jd.Definitions.j_erosion,
			"reconciling twice should keep the same installed definition")
	end)

	BInt.register_test("riosodu/qol_bundle/jd_does_not_clobber_foreign_definition", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)
		local jd = new_stub()
		INT.register(jd)
		test:assert_true(jd.Definitions.j_erosion.qolb == true,
			"precondition: QoL owns the definition")

		local foreign = { text = { { text = "FOREIGN" } } }
		jd.Definitions.j_erosion = foreign
		INT.register(jd)
		test:assert_true(jd.Definitions.j_erosion == foreign,
			"a definition installed by another mod after ours must win")
	end)

	BInt.register_test("riosodu/qol_bundle/jd_restores_when_ownership_is_lost", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)
		local jd = new_stub()
		local vanilla = { text = { { text = "+" } } }
		jd.Definitions.j_erosion = vanilla
		INT.register(jd)
		test:assert_true(jd.Definitions.j_erosion.qolb == true,
			"precondition: QoL owns the definition")

		G.P_CENTERS.j_erosion.calculate = function() end
		INT.register(jd)
		test:assert_true(jd.Definitions.j_erosion == vanilla,
			"a later takeover should restore the original definition")
	end)

	-- === Formula coverage =================================================

	BInt.register_test("riosodu/qol_bundle/jd_erosion_formula", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_erosion.calc_function

		with_deck(10, 3, function()
			local card = joker_card(0.175)
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 2.225) < 1e-9,
				"7 missing cards should give X2.225")

			local legacy = joker_card(4)
			calc(legacy)
			test:assert_true(math.abs(legacy.joker_display_values.x_mult - 29) < 1e-9,
				"legacy Erosion cards should use their saved per-card value")
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_stone_formula", function(test)
		apply("stone_joker_mult_enabled", "j_stone", F.get_ownership_joker_stone)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_stone.calc_function

		local card = joker_card(4, { stone_tally = 5 })
		calc(card)
		test:assert_eq(card.joker_display_values.mult, 20)

		local legacy = joker_card(25, { stone_tally = 2 })
		calc(legacy)
		test:assert_eq(legacy.joker_display_values.mult, 50)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_marble_formula", function(test)
		apply("marble_joker_xchips_enabled", "j_marble", F.get_ownership_joker_marble)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_marble.calc_function

		local card = joker_card({ xchips = 1.3 })
		calc(card)
		test:assert_eq(card.joker_display_values.xchips, 1.3)

		local legacy = joker_card(1)
		calc(legacy)
		test:assert_eq(legacy.joker_display_values.xchips, 1)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_loyalty_formula", function(test)
		apply("loyalty_card_scaling_enabled", "j_loyalty_card", F.get_ownership_loyalty_card)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_loyalty_card.calc_function

		local card = joker_card({ Xmult = 2.5 })
		calc(card)
		test:assert_eq(card.joker_display_values.x_mult, 2.5)
		test:assert_eq(card.joker_display_values.localized_text, localize("qolb_jd_per_blind"))

		local fresh = joker_card({})
		calc(fresh)
		test:assert_eq(fresh.joker_display_values.x_mult, 1)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_satellite_formula", function(test)
		apply("satellite_joker_enabled", "j_satellite", F.get_ownership_joker_satellite)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_satellite.calc_function

		with_hands({ Flush = 7, Pair = 3, High = 1 }, function()
			local card = joker_card(1)
			calc(card)
			test:assert_eq(card.joker_display_values.dollars, 4,
				"highest hand level 7 should pay $4")
		end)

		with_hands({ Flush = 1 }, function()
			local card = joker_card(1)
			calc(card)
			test:assert_eq(card.joker_display_values.dollars, 1,
				"level 1 should still round up to $1")
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_castle_group", function(test)
		apply("castle_checkered_enabled", "j_castle", F.get_ownership_joker_castle)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_castle.calc_function

		with_castle_group("light", "Hearts", function()
			local card = joker_card({ chips = 0, chip_mod = 3 })
			calc(card)
			if T.PB then
				test:assert_true(card.joker_display_values.castle_group == localize({
					type = "name_text", set = "Other", key = "paperback_light_suits",
				}), "Paperback should use its light-suit group name")
			else
				test:assert_eq(card.joker_display_values.castle_group,
					localize("Hearts", "suits_plural") .. " / " .. localize("Diamonds", "suits_plural"))
			end
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_flower_pot_conditions", function(test)
		apply("flower_pot_wildcard_enabled", "j_flower_pot", F.get_ownership_joker_flower_pot)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_flower_pot.calc_function

		local wild = fake_playing_card("Spades", true)
		local spade = fake_playing_card("Spades", false)
		jd.evaluate_hand = function()
			return "Flush", {}, { wild, spade }
		end
		local wild_card = joker_card(3)
		calc(wild_card)
		test:assert_eq(wild_card.joker_display_values.x_mult, 3,
			"a Wild Card should activate the reworked Flower Pot")
		test:assert_true(wild_card.joker_display_values.condition_text ~= "ERROR",
			"the Wild Card condition text should localize")

		jd.evaluate_hand = function()
			return "Flush", {}, {
				fake_playing_card("Hearts"),
				fake_playing_card("Diamonds"),
				fake_playing_card("Spades"),
				fake_playing_card("Clubs"),
			}
		end
		local four_suits = joker_card(3)
		calc(four_suits)
		test:assert_eq(four_suits.joker_display_values.x_mult, 3,
			"the vanilla four-suit fallback must still activate")
		test:assert_true(type(four_suits.joker_display_values.condition_text) == "string"
			and four_suits.joker_display_values.condition_text ~= "ERROR",
			"the all-suits condition text should localize or use its fallback")

		jd.evaluate_hand = function()
			return "Flush", {}, { fake_playing_card("Hearts"), fake_playing_card("Hearts") }
		end
		local inert = joker_card(3)
		calc(inert)
		test:assert_eq(inert.joker_display_values.x_mult, 1,
			"a hand without Wild Cards or all four suits should stay inert")
	end)

	BInt.register_test("riosodu/qol_bundle/jd_seance_secret_hands", function(test)
		apply("seance_rework_enabled", "j_seance", F.get_ownership_joker_seance)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_seance.calc_function

		with_hands({ ["Five of a Kind"] = 1, Flush = 1 }, function()
			jd.evaluate_hand = function()
				return "Five of a Kind", { ["Five of a Kind"] = { {} } }, {}
			end
			local secret = joker_card({ poker_hand = "Straight Flush" })
			calc(secret)
			test:assert_eq(secret.joker_display_values.count, 1,
				"a secret hand should trigger the reworked Seance")
			test:assert_true(secret.joker_display_values.localized_text ~= "ERROR",
				"the secret hand name should localize")

			jd.evaluate_hand = function()
				return "Flush", { Flush = { {} } }, {}
			end
			local normal = joker_card({ poker_hand = "Straight Flush" })
			calc(normal)
			test:assert_eq(normal.joker_display_values.count, 0,
				"a normal hand should not trigger Seance")
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_matador_payout", function(test)
		apply("matador_rework_enabled", "j_matador", F.get_ownership_joker_matador)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_matador.calc_function

		with_matador_state(true, 3, function()
			local card = joker_card(5)
			calc(card)
			test:assert_eq(card.joker_display_values.dollars, 15,
				"three boss hands should pay $15")
			test:assert_true(card.joker_display_values.is_active,
				"a boss blind should mark Matador active")
			test:assert_eq(card.joker_display_values.active_text, localize("jdis_active"))
		end)

		with_matador_state(false, 3, function()
			local card = joker_card(5)
			calc(card)
			test:assert_eq(card.joker_display_values.dollars, 0)
			test:assert_false(card.joker_display_values.is_active)
			test:assert_eq(card.joker_display_values.active_text, localize("jdis_inactive"))
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_mr_bones_is_always_active", function(test)
		apply("mr_bones_rework_enabled", "j_mr_bones", F.get_ownership_joker_mr_bones)
		local jd = new_stub()
		INT.register(jd)

		local definition = jd.Definitions.j_mr_bones
		test:assert_true(definition ~= nil, "Mr. Bones should have an override")
		test:assert_eq(definition.extra, nil, "Mr. Bones should not add narrative extra text")

		local card = joker_card(nil)
		definition.calc_function(card)
		test:assert_eq(card.joker_display_values.active_text, localize("jdis_active"))
	end)

	BInt.register_test("riosodu/qol_bundle/jd_onyx_is_suppressed", function(test)
		apply("onyx_agate_enabled", "j_onyx_agate", F.get_ownership_joker_onyx_agate)
		local jd = new_stub()
		local vanilla = { text = { { text = "+7" } } }
		jd.Definitions.j_onyx_agate = vanilla

		INT.register(jd)
		local definition = jd.Definitions.j_onyx_agate
		test:assert_true(definition.qolb == true, "Onyx should be marked as a QoL override")
		test:assert_eq(definition.text, nil, "Onyx should not show a misleading flat Mult")
		test:assert_eq(definition.reminder_text, nil)
		test:assert_eq(definition.calc_function, nil)

		QOL_BUNDLE.config.onyx_agate_enabled = false
		INT.register(jd)
		test:assert_true(jd.Definitions.j_onyx_agate == vanilla,
			"disabling the rework should restore the vanilla display")
	end)

	BInt.register_test("riosodu/qol_bundle/jd_localization_keys", function(test)
		test:assert_true(localize("qolb_jd_per_blind") ~= "ERROR",
			"the per-blind reminder should localize")
		test:assert_true(localize("qolb_joker_display_support_label") ~= "ERROR",
			"the support toggle label should localize")
		test:assert_true(localize("qolb_joker_display_support_info") ~= "ERROR",
			"the support toggle info should localize")
	end)

	-- === Real Joker Display (JD mode only) ================================

	if not T.JD then
		return
	end

	BInt.register_test("riosodu/jd/jd_loaded", function(test)
		test:assert_true(JokerDisplay ~= nil, "Joker Display should be loaded in JD mode")
		test:assert_true(type(JokerDisplay.Definitions) == "table",
			"Joker Display should expose its definitions")
	end)

	BInt.register_test("riosodu/jd/jd_reconciles_definitions", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)
		apply("onyx_agate_enabled", "j_onyx_agate", F.get_ownership_joker_onyx_agate)
		INT.register(JokerDisplay)

		test:assert_true(JokerDisplay.Definitions.j_erosion.qolb == true,
			"Erosion should use the QoL definition")
		test:assert_true(JokerDisplay.Definitions.j_onyx_agate.qolb == true,
			"Onyx should use the empty QoL definition")

		QOL_BUNDLE.config.joker_display_support_enabled = false
		INT.register(JokerDisplay)
		test:assert_true(not (JokerDisplay.Definitions.j_erosion
			and JokerDisplay.Definitions.j_erosion.qolb),
			"disabling support should restore the original Erosion definition")
		test:assert_true(not (JokerDisplay.Definitions.j_onyx_agate
			and JokerDisplay.Definitions.j_onyx_agate.qolb),
			"disabling support should restore the original Onyx definition")

		QOL_BUNDLE.config.joker_display_support_enabled = true
		INT.register(JokerDisplay)
	end)

	BInt.register_test("riosodu/jd/jd_erosion_live", function(test)
		apply("erosion_xmult_enabled", "j_erosion", F.get_ownership_joker_erosion)
		INT.register(JokerDisplay)
		T.start_run(test, "QOL_JD_EROSION", 1)
		test:select_blind():assert()
		test:spawn_joker("j_erosion"):assert()

		local card = G.jokers.cards[1]
		card:update_joker_display(true, true, "joker_display_test")
		local old_starting = G.GAME.starting_deck_size
		G.GAME.starting_deck_size = #G.playing_cards + 4
		local ok, err = pcall(function()
			card:calculate_joker_display()
			test:assert_true(math.abs(card.joker_display_values.x_mult - 1.7) < 1e-9,
				"live Erosion should show X1.7 for four missing cards")
		end)
		G.GAME.starting_deck_size = old_starting
		if not ok then
			error(err)
		end
	end)

	BInt.register_test("riosodu/jd/jd_onyx_live_is_empty", function(test)
		apply("onyx_agate_enabled", "j_onyx_agate", F.get_ownership_joker_onyx_agate)
		INT.register(JokerDisplay)
		T.start_run(test, "QOL_JD_ONYX", 1)
		test:select_blind():assert()
		test:spawn_joker("j_onyx_agate"):assert()

		local card = G.jokers.cards[1]
		card:update_joker_display(true, true, "joker_display_test")
		test:assert_false(card:joker_display_has_info(),
			"the suppressed Onyx display should have no visible content")
	end)
end
