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

	local function with_state(state, fn)
		local old_state = G.STATE
		G.STATE = state
		local ok, err = pcall(fn)
		G.STATE = old_state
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

	local function with_selection(play_cards, highlighted, fn)
		local old_play = G.play
		local old_hand = G.hand
		G.play = { cards = play_cards or {} }
		G.hand = { highlighted = highlighted or {} }
		local ok, err = pcall(fn)
		G.play = old_play
		G.hand = old_hand
		if not ok then
			error(err)
		end
	end

	local function with_pareidolia(fn)
		local old_jokers = G.jokers
		G.jokers = { cards = { { ability = { name = "Pareidolia" } } } }
		local ok, err = pcall(fn)
		G.jokers = old_jokers
		if not ok then
			error(err)
		end
	end

	local function with_facing(card, facing, fn)
		local old_facing = card.facing
		local old_sprite_facing = card.sprite_facing
		card.facing = facing
		card.sprite_facing = facing
		local ok, err = pcall(fn)
		card.facing = old_facing
		card.sprite_facing = old_sprite_facing
		if not ok then
			error(err)
		end
	end

	local function fake_face_card(is_face, opts)
		opts = opts or {}
		return {
			is_face = function()
				return is_face
			end,
			facing = opts.facing or "front",
			destroyed = opts.destroyed,
			shattered = opts.shattered,
		}
	end

	local function fake_stone_card(opts)
		opts = opts or {}
		return {
			config = { center = { key = "m_stone" } },
			facing = opts.facing or "front",
			destroyed = opts.destroyed,
			shattered = opts.shattered,
		}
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

	BInt.register_test("riosodu/qol_bundle/jd_caino_preview", function(test)
		apply("caino_rework_enabled", "j_caino", F.get_ownership_joker_caino)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_caino.calc_function

		local face1 = fake_face_card(true)
		local face2 = fake_face_card(true)
		local non_face = fake_face_card(false)

		with_selection({}, { face1, face2, non_face }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
				"two selected face cards should preview X4")
		end)

		with_selection({}, {}, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3) < 1e-9,
				"no selection should keep the current X")
		end)

		with_selection({}, { face1, fake_face_card(true, { destroyed = true }), non_face }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3.5) < 1e-9,
				"destroyed face cards should not be counted")
		end)

		with_selection({}, { face1, fake_face_card(true, { shattered = true }) }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3.5) < 1e-9,
				"shattered face cards should not be counted")
		end)

		with_selection({}, { fake_face_card(nil) }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3) < 1e-9,
				"debuffed face cards should not be counted")
		end)

		with_selection({ face1, face2 }, {}, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
				"played cards should be counted while the hand is in G.play")
		end)

		with_selection({ face1 }, { face2 }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
				"cards split between G.play and the highlighted hand should both count")
		end)

		with_selection({ face1, face2 }, { face2 }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
				"a card present in both areas should only count once")
		end)

		with_selection({}, { fake_face_card(true, { facing = "back" }) }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3) < 1e-9,
				"a face-down card in hand must not reveal whether it is a face")
		end)

		with_selection({ fake_face_card(true, { facing = "back" }) }, {}, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3) < 1e-9,
				"a face-down card in play must not reveal whether it is a face")
		end)

		with_selection({}, { face1, fake_face_card(true, { facing = "back" }) }, function()
			local card = joker_card(0.5, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3.5) < 1e-9,
				"only the visible face should count")
		end)

		with_pareidolia(function()
			with_selection({}, { fake_face_card(true, { facing = "back" }) }, function()
				local card = joker_card(0.5, { caino_xmult = 3 })
				calc(card)
				test:assert_true(math.abs(card.joker_display_values.x_mult - 3.5) < 1e-9,
					"Pareidolia makes a face-down card's face status public")
			end)
		end)

		with_selection({}, { face1, face2 }, function()
			local card = joker_card(1, { caino_xmult = 3 })
			calc(card)
			test:assert_true(math.abs(card.joker_display_values.x_mult - 5) < 1e-9,
				"legacy per-face values should be respected")
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_square_preview", function(test)
		apply("square_joker_enabled", "j_square", F.get_ownership_joker_square)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_square.calc_function

		local c1, c2, c3, c4, c5 = {}, {}, {}, {}, {}

		with_state(G.STATES.SELECTING_HAND, function()
			with_selection({}, { c1, c2, c3, c4 }, function()
				local card = joker_card({ chips = 10, chip_mod = 2 })
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 12,
					"four selected cards should preview the guaranteed +2")
				test:assert_true(card.joker_display_values.is_active)
				test:assert_eq(card.joker_display_values.active_text, localize("jdis_active"))
			end)

			with_selection({}, { c1, c2, c3 }, function()
				local card = joker_card({ chips = 10, chip_mod = 2 })
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 10)
				test:assert_false(card.joker_display_values.is_active)
			end)

			with_selection({}, { c1, c2, c3, c4, c5 }, function()
				local card = joker_card({ chips = 10, chip_mod = 2 })
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 10)
				test:assert_false(card.joker_display_values.is_active)
			end)

			with_selection({}, {}, function()
				local card = joker_card({ chips = 10, chip_mod = 2 })
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 10)
				test:assert_false(card.joker_display_values.is_active)
			end)

			with_selection({}, { c1, c2, c3, c4 }, function()
				local card = joker_card({ chips = 10, chip_mod = 2 })
				card.debuff = true
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 10,
					"a debuffed Square should not preview its gain")
				test:assert_false(card.joker_display_values.is_active)
			end)
		end)

		with_state(G.STATES.HAND_PLAYED, function()
			with_selection({ c1 }, { c2, c3, c4 }, function()
				local card = joker_card({ chips = 10, chip_mod = 2 })
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 10,
					"the play transition should show current chips, not the preview")
				test:assert_true(card.joker_display_values.is_active)
			end)

			with_selection({ c1, c2, c3, c4 }, {}, function()
				local card = joker_card({ chips = 12, chip_mod = 2 })
				calc(card)
				test:assert_eq(card.joker_display_values.chips, 12,
					"the applied base gain should be shown during play")
				test:assert_true(card.joker_display_values.is_active)
			end)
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

	BInt.register_test("riosodu/qol_bundle/jd_marble_payout_formula", function(test)
		apply("marble_joker_rework_enabled", "j_marble", F.get_ownership_joker_marble)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_marble.calc_function

		with_game({ current_round = { hands_played = 0 } }, function()
			with_selection({}, {}, function()
				local card = joker_card({ dollars = 2, stones_played = 3 })
				calc(card)
				test:assert_eq(card.joker_display_values.dollars, 6)
				test:assert_eq(card.joker_display_values.progress, "3")

				local partial = joker_card({ dollars = 2, stones_played = 1 })
				calc(partial)
				test:assert_eq(partial.joker_display_values.dollars, 2)
				test:assert_eq(partial.joker_display_values.progress, "1")

				local full = joker_card({ dollars = 2, stones_played = 5 })
				calc(full)
				test:assert_eq(full.joker_display_values.dollars, 10)
				test:assert_eq(full.joker_display_values.progress, "5")

				local legacy = joker_card(1)
				calc(legacy)
				test:assert_eq(legacy.joker_display_values.dollars, 0)
				test:assert_eq(legacy.joker_display_values.progress, "0")
			end)
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_marble_preview", function(test)
		apply("marble_joker_rework_enabled", "j_marble", F.get_ownership_joker_marble)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_marble.calc_function

		local stone1 = fake_stone_card()
		local stone2 = fake_stone_card()
		local non_stone = fake_face_card(false)

		with_game({ current_round = { hands_played = 0 } }, function()
			with_state(G.STATES.SELECTING_HAND, function()
				with_selection({}, { stone1, stone2, non_stone }, function()
					local card = joker_card({ dollars = 2, stones_played = 3 })
					calc(card)
					test:assert_eq(card.joker_display_values.dollars, 10,
						"two selected Stones should preview $4 more")
					test:assert_eq(card.joker_display_values.progress, "5")
				end)

				with_selection({ stone1 }, { stone1, stone2 }, function()
					local card = joker_card({ dollars = 2, stones_played = 1 })
					calc(card)
					test:assert_eq(card.joker_display_values.dollars, 6,
						"a Stone present in both areas should only count once")
					test:assert_eq(card.joker_display_values.progress, "3")
				end)

				with_selection({}, {
					fake_stone_card({ destroyed = true }),
					fake_stone_card({ shattered = true }),
					non_stone,
				}, function()
					local card = joker_card({ dollars = 2, stones_played = 2 })
					calc(card)
					test:assert_eq(card.joker_display_values.dollars, 4,
						"destroyed, shattered and non-Stone cards should be ignored")
					test:assert_eq(card.joker_display_values.progress, "2")
				end)
			end)
		end)

		with_game({ current_round = { hands_played = 1 } }, function()
			with_state(G.STATES.SELECTING_HAND, function()
				with_selection({}, { stone2 }, function()
					local card = joker_card({ dollars = 2, stones_played = 4 })
					calc(card)
					test:assert_eq(card.joker_display_values.dollars, 10,
						"the next hand should preview its selected Stones")
					test:assert_eq(card.joker_display_values.progress, "5")
				end)
			end)
		end)
	end)

	BInt.register_test("riosodu/qol_bundle/jd_marble_no_double_count_after_play", function(test)
		apply("marble_joker_rework_enabled", "j_marble", F.get_ownership_joker_marble)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_marble.calc_function

		local stone1 = fake_stone_card()
		local stone2 = fake_stone_card()

		-- Right after the hand is played, the tally includes these cards while
		-- they are still being moved out of G.play. Selection-only previews
		-- must not add them a second time.
		with_game({ current_round = { hands_played = 1 } }, function()
			with_state(G.STATES.HAND_PLAYED, function()
				with_selection({ stone1, stone2 }, {}, function()
					local card = joker_card({
						dollars = 2,
						stones_played = 2,
					})
					calc(card)
					test:assert_eq(card.joker_display_values.dollars, 4,
						"the counted hand must not be added again while it leaves G.play")
					test:assert_eq(card.joker_display_values.progress, "2")
				end)
			end)
		end)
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

	BInt.register_test("riosodu/qol_bundle/jd_seance_null_hand_does_not_crash", function(test)
		apply("seance_rework_enabled", "j_seance", F.get_ownership_joker_seance)
		local jd = new_stub()
		INT.register(jd)
		local calc = jd.Definitions.j_seance.calc_function

		with_hands({ ["Five of a Kind"] = 1 }, function()
			-- JokerDisplay exposes get_poker_hand_info's "NULL" sentinel when
			-- nothing is highlighted; every registered hand is listed empty.
			jd.evaluate_hand = function()
				return "NULL", { ["Five of a Kind"] = {}, top = { {} } }, {}
			end
			local card = joker_card({ poker_hand = "Straight Flush" })
			local ok, err = pcall(calc, card)
			test:assert_true(ok,
				"the 'NULL' no-hand sentinel must not reach SMODS.is_poker_hand_visible: " .. tostring(err))
			test:assert_eq(card.joker_display_values.count, 0,
				"an empty selection must not trigger the reworked Seance")
			test:assert_true(card.joker_display_values.localized_text ~= "ERROR",
				"the no-hand label should localize")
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

	BInt.register_test("riosodu/qol_bundle/jd_scholar_shows_xmult", function(test)
		apply("scholar_rework_enabled", "j_scholar", F.get_ownership_joker_scholar)
		local jd = new_stub()
		local vanilla = { text = { { text = "+20 Chips" }, { text = "+4 Mult" } } }
		jd.Definitions.j_scholar = vanilla

		INT.register(jd)
		local definition = jd.Definitions.j_scholar
		test:assert_true(definition.qolb == true, "Scholar should be marked as a QoL override")

		local card = joker_card({ Xmult = 1.5, mult = 0, chips = 0 })
		definition.calc_function(card)
		test:assert_eq(card.joker_display_values.x_mult, 1.5,
			"Scholar should display its X Mult value")

		QOL_BUNDLE.config.scholar_rework_enabled = false
		INT.register(jd)
		test:assert_true(jd.Definitions.j_scholar == vanilla,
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

	BInt.register_test("riosodu/jd/jd_marble_live_preview", function(test)
		apply("marble_joker_rework_enabled", "j_marble", F.get_ownership_joker_marble)
		INT.register(JokerDisplay)
		T.start_run(test, "QOL_JD_MARBLE", 1)
		test:select_blind():assert()
		test:spawn_joker("j_marble"):assert()

		local card = G.jokers.cards[1]
		card.ability.extra.stones_played = 3
		card.ability.extra.round_number = G.GAME.round
		card:update_joker_display(true, true, "joker_display_test")
		card:calculate_joker_display()
		test:assert_eq(card.joker_display_values.dollars, 6,
			"three played Stones should preview a $6 payout")
		test:assert_eq(card.joker_display_values.progress, "3",
			"the overlay should show the number of Stones played")

		local stone_a = G.hand.cards[1]
		local stone_b = G.hand.cards[2]
		stone_a:set_ability(G.P_CENTERS.m_stone)
		stone_b:set_ability(G.P_CENTERS.m_stone)
		test:highlight({ 1, 2 }):assert()
		card:calculate_joker_display()
		test:assert_eq(card.joker_display_values.dollars, 10,
			"two selected Stones should preview the increased $10 payout")
		test:assert_eq(card.joker_display_values.progress, "5",
			"the overlay should include the selected Stones")
	end)

	BInt.register_test("riosodu/jd/jd_caino_live_preview", function(test)
		apply("caino_rework_enabled", "j_caino", F.get_ownership_joker_caino)
		INT.register(JokerDisplay)
		T.start_run(test, "QOL_JD_CANIO", 1)
		test:select_blind():assert()
		test:spawn_joker("j_caino"):assert()

		local card = G.jokers.cards[1]
		card.ability.caino_xmult = 3
		T.force_card(1, "S_K")
		T.force_card(2, "H_Q")
		test:highlight({ 1, 2 }):assert()
		card:update_joker_display(true, true, "joker_display_test")
		card:calculate_joker_display()
		test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
			"two selected face cards should preview X4")

		with_facing(G.hand.highlighted[1], "back", function()
			card:calculate_joker_display()
			test:assert_true(math.abs(card.joker_display_values.x_mult - 3.5) < 1e-9,
				"a face-down selected card must not count")
		end)
		card:calculate_joker_display()
		test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
			"restoring the card should restore the full preview")

		G.hand:unhighlight_all()
		card:calculate_joker_display()
		test:assert_true(math.abs(card.joker_display_values.x_mult - 3) < 1e-9,
			"clearing the selection should restore the current X")
	end)

	BInt.register_test("riosodu/jd/jd_caino_live_pareidolia", function(test)
		apply("caino_rework_enabled", "j_caino", F.get_ownership_joker_caino)
		INT.register(JokerDisplay)
		T.start_run(test, "QOL_JD_CANIO_PAR", 1)
		test:select_blind():assert()
		test:spawn_joker("j_caino"):assert()
		test:spawn_joker("j_pareidolia"):assert()

		local card = G.jokers.cards[1]
		card.ability.caino_xmult = 3
		T.force_card(1, "S_2")
		T.force_card(2, "H_3")
		test:highlight({ 1, 2 }):assert()
		test:assert_true(G.hand.highlighted[1]:is_face(),
			"Pareidolia should make the hidden 2 a face")
		test:assert_true(G.hand.highlighted[2]:is_face(),
			"Pareidolia should make the hidden 3 a face")

		with_facing(G.hand.highlighted[1], "back", function()
			with_facing(G.hand.highlighted[2], "back", function()
				card:update_joker_display(true, true, "joker_display_test")
				card:calculate_joker_display()
				test:assert_true(math.abs(card.joker_display_values.x_mult - 4) < 1e-9,
					"Pareidolia should count face-down cards because their face status is public")
			end)
		end)
	end)

	BInt.register_test("riosodu/jd/jd_square_live_preview", function(test)
		apply("square_joker_enabled", "j_square", F.get_ownership_joker_square)
		INT.register(JokerDisplay)
		T.start_run(test, "QOL_JD_SQUARE", 1)
		test:select_blind():assert()
		test:spawn_joker("j_square"):assert()

		local card = G.jokers.cards[1]
		card.ability.extra.chips = 10
		test:highlight({ 1, 2, 3, 4 }):assert()
		card:update_joker_display(true, true, "joker_display_test")
		card:calculate_joker_display()
		test:assert_eq(card.joker_display_values.chips, 12,
			"four selected cards should preview the guaranteed +2")
		test:assert_true(card.joker_display_values.is_active)

		G.hand:unhighlight_all()
		BInt._wait.for_condition(function()
			return card.qolb_square_juicing ~= true
		end, 5, "Timeout waiting for the Square Joker pulse to stop")
		card:calculate_joker_display()
		test:assert_eq(card.joker_display_values.chips, 10,
			"clearing the selection should restore the current chips")
		test:assert_false(card.joker_display_values.is_active)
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
