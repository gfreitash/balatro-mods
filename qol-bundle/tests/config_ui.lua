-- qol-bundle/tests/config_ui.lua
-- Guard rails for the config menu: every boolean config toggle must appear in
-- exactly one tab, and every tab/section/toggle string must localize. These
-- tests intentionally avoid building UI nodes so they stay cheap and safe to
-- run outside the mod menu.

return function(T)
	--- @param value string|table|nil
	--- @return boolean
	local function contains_paperback(value)
		if type(value) == "string" then
			return value:lower():find("paperback", 1, true) ~= nil
		elseif type(value) == "table" then
			for _, line in ipairs(value) do
				if contains_paperback(line) then
					return true
				end
			end
		end
		return false
	end

	BInt.register_test("riosodu/qol_bundle/config_ui_covers_all_toggles", function(test)
		test:assert_true(
			type(QOL_BUNDLE.UI.config_tabs) == "table" and #QOL_BUNDLE.UI.config_tabs == 5,
			"the config menu should have five category tabs"
		)

		local seen = {}
		for _, key in ipairs(QOL_BUNDLE.UI.getConfigToggleKeys()) do
			test:assert_true(T.DEFAULTS[key] ~= nil,
				"config UI references an unknown config key: " .. tostring(key))
			test:assert_false(seen[key],
				"config UI lists the same toggle twice: " .. tostring(key))
			seen[key] = true
		end

		-- Compare against the shipped defaults, not the live config: users can
		-- have stale keys in their saved config from older builds.
		for key in pairs(T.DEFAULTS) do
			if key:match("_enabled$") then
				test:assert_true(seen[key],
					"config toggle is missing from the UI: " .. tostring(key))
			end
		end
	end)

	BInt.register_test("riosodu/qol_bundle/config_ui_localization_is_complete", function(test)
		for _, tab in ipairs(QOL_BUNDLE.UI.config_tabs) do
			test:assert_true(localize(tab.label) ~= "ERROR",
				"missing tab label localization: " .. tostring(tab.label))

			for _, section in ipairs(tab.sections or {}) do
				if section.label then
					test:assert_true(localize(section.label) ~= "ERROR",
						"missing section label localization: " .. tostring(section.label))
				end
				if section.short_label then
					test:assert_true(localize(section.short_label) ~= "ERROR",
						"missing section short label localization: " .. tostring(section.short_label))
				end

				for _, entry in ipairs(section.options or {}) do
					test:assert_true(localize(entry.label) ~= "ERROR",
						"missing option label localization: " .. tostring(entry.label))
					if entry.info then
						test:assert_true(localize(entry.info) ~= "ERROR",
							"missing option info localization: " .. tostring(entry.info))
					end
					if entry.info_paperback then
						test:assert_true(localize(entry.info_paperback) ~= "ERROR",
							"missing Paperback option info localization: " .. tostring(entry.info_paperback))
					end
				end
			end
		end
	end)

	BInt.register_test("riosodu/qol_bundle/config_ui_subsections_are_well_formed", function(test)
		local jokers
		for _, tab in ipairs(QOL_BUNDLE.UI.config_tabs) do
			local seen = {}
			for _, section in ipairs(tab.sections or {}) do
				if section.id then
					test:assert_true(type(section.id) == "string" and #section.id > 0,
						"section id must be a non-empty string")
					test:assert_false(seen[section.id],
						"duplicate section id in " .. tostring(tab.id) .. ": " .. tostring(section.id))
					test:assert_true(section.label ~= nil,
						"filterable section has no label: " .. tostring(section.id))
					seen[section.id] = true
				end
			end
			if tab.id == "jokers" then
				jokers = tab
			end
		end

		test:assert_true(jokers ~= nil, "missing jokers tab")
		test:assert_true(QOL_BUNDLE.UI.hasConfigSections(jokers),
			"jokers should expose subsection filters")
		test:assert_false(QOL_BUNDLE.UI.hasConfigSections(QOL_BUNDLE.UI.config_tabs[2]),
			"single-section tabs must not expose filters")

		local rarity = QOL_BUNDLE.UI.getConfigSections(jokers, "rarity")
		test:assert_true(#rarity == 1 and rarity[1].id == "rarity",
			"rarity filter should return exactly its own section")
		local keys = {}
		for _, entry in ipairs(rarity[1].options or {}) do
			keys[entry.key] = true
		end
		test:assert_true(keys.baron_uncommon_enabled,
			"rarity filter is missing Baron")
		test:assert_false(keys.eight_ball_joker_enabled,
			"rarity filter leaked a chances option")

		test:assert_true(#QOL_BUNDLE.UI.getConfigSections(jokers, nil) == 3,
			"no active section should return all joker sections")
		test:assert_true(#QOL_BUNDLE.UI.getConfigSections(jokers, "does_not_exist") == 3,
			"unknown section should fall back to all joker sections")
	end)

	BInt.register_test("riosodu/qol_bundle/config_ui_paperback_text_is_conditional", function(test)
		for _, tab in ipairs(QOL_BUNDLE.UI.config_tabs) do
			for _, section in ipairs(tab.sections or {}) do
				for _, entry in ipairs(section.options or {}) do
					if entry.info then
						local info = G.localization.misc.dictionary[entry.info]
						test:assert_false(contains_paperback(info),
							"base info must not mention Paperback: " .. tostring(entry.info))
					end
					if entry.info_paperback then
						local info = G.localization.misc.dictionary[entry.info_paperback]
						test:assert_true(info ~= nil,
							"missing Paperback info: " .. tostring(entry.info_paperback))
						-- The variant is only shown when Paperback is installed,
						-- so it must not explain that condition again.
						test:assert_false(contains_paperback(info),
							"Paperback info must not say 'if present': " .. tostring(entry.info_paperback))
					end
				end
			end
		end
	end)
end
