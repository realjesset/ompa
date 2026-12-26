--!strict
-- The model picker: omp's models by service, a search, and the thinking level. Its query lives here.
local kit = tern.kit
local parts = require("parts")
local chat = require("chat")

local picker = {}

-- The models the open picker lists, in order: its scope's, narrowed by its query.
local function matches(S: any): { any }
	local p = S.picker
	local q = string.lower(p.query)
	local out = {}
	for _, m in S.model.models do
		if (p.scope == "all" or m.provider == p.scope) and (q == "" or string.find(string.lower(m.label), q, 1, true)) then
			table.insert(out, m)
		end
	end
	return out
end

-- Keeps the highlight on a listed model.
local function keep_listed(S: any)
	local p = S.picker
	local shown = matches(S)
	for _, m in shown do
		if m.id == p.sel then
			return
		end
	end
	p.sel = if shown[1] then shown[1].id else nil
end

function picker.close(S: any, ui: any)
	if S.picker then
		S.picker = nil
		S.redraw(ui)
		S.grab(ui, chat.draft(S.model.sel))
	end
end

function picker.toggle(S: any, ui: any)
	if S.picker then
		picker.close(S, ui)
	else
		S.picker = { query = "", scope = "all", sel = S.model.bots[S.model.sel].model }
		if not S.asked then
			S.asked = true
			S.send(ui, "models", "")
		end
		S.redraw(ui)
		-- The search field exists only now: a layer can't name a node of its own as its focus when it opens.
		S.grab(ui, chat.SEARCH)
	end
end

local function use_model(S: any, ui: any, id: string?)
	if id then
		S.send(ui, "model", id)
		picker.close(S, ui)
	end
end

local function step(S: any, ui: any, by: number)
	local p = S.picker
	local shown = matches(S)
	local at = 0
	for i, m in shown do
		if m.id == p.sel then
			at = i
		end
	end
	local to = shown[math.clamp(at + by, 1, math.max(#shown, 1))]
	p.sel = if to then to.id else nil
	S.redraw(ui)
	if to then
		ui.scroll_into_view("bots/models/main/list/" .. to.key, "nearest")
	end
end

-- omp's thinking slider: a pill of moving liquid up to the level, a dot per level, and the level in a glass chip.
local function liquid(parent: any, model: any, bot: any, at: number, top: number)
	local heat = if at <= 1 then at else at - 1 -- seven levels over omp's six heats
	local box = kit.el(parent, "liquid", "div", { class = "bots-lq heat" .. heat, ["aria-hidden"] = "true", ["--v"] = tostring(at / top) })
	kit.el(box, "glow", "span", { class = "bots-lq-glow" })
	kit.el(box, "fill", "span", { class = "bots-lq-fill" })
	for i = 0, top do
		kit.el(box, "t" .. i, "i", { class = if i <= at then "bots-lq-tick lit" else "bots-lq-tick", ["--at"] = tostring(i / top) })
	end
	local chip = kit.el(box, "chip", "span", { class = "bots-lq-chip" })
	parts.effort(chip, "eff", bot.effort)
	kit.el(chip, "name", "span", { class = "bots-lq-name", text = string.lower(parts.effort_label(model, bot.effort)) })
	kit.el(chip, "id", "span", { class = "bots-lq-id", text = "· " .. (string.match(bot.model, "([^/]+)$") or bot.model_short) })
end

-- The slider's step texts are the thinking ladder's labels. One function, so the slider is drawn once.
local ladder: { any } = {}
local function level_text(x: number): string
	local e = ladder[x + 1]
	return if e then e.label else tostring(x)
end

local PICKER_KEYS = table.freeze({ up = "prev", down = "next", enter = "use" })
local PICKER_ANCHOR = table.freeze({ target = chat.COMPOSER, side = "above", gap = 22, margin = 12 })

function picker.draw(S: any, shell: any, bot: any)
	local model = S.model
	local p = S.picker
	local q = string.lower(p.query)
	local shown = matches(S)
	local count: { [string]: number } = {}
	for _, m in model.models do
		count[m.provider] = (count[m.provider] or 0) + 1
	end
	local at = 0
	for i, e in model.efforts do
		if e.id == bot.effort then
			at = i - 1
		end
	end
	local function set_level(ui: any, i: number?)
		local e = if i then model.efforts[i + 1] else nil
		-- A key reports its step and then the same step as where it ended: send each level once.
		if e and e.id ~= bot.effort then
			S.send(ui, "effort", e.id)
		end
	end
	local box = kit.el(shell, "models", "div", {
		class = "bots-picker", role = "dialog", ["aria-label"] = "Model and thinking level",
		layer = "popover", anchor = PICKER_ANCHOR, keys = PICKER_KEYS,
		on = {
			dismiss = function(ui)
				picker.close(S, ui)
			end,
			shortcut = function(ui, ev)
				if ev.value == "use" then
					use_model(S, ui, p.sel)
				else
					step(S, ui, if ev.value == "next" then 1 else -1)
				end
			end,
		},
	})

	-- Provider scopes down the left edge.
	local rail = kit.el(box, "rail", "div", { class = "bots-pk-rail", role = "tablist", ["aria-label"] = "Providers" })
	local function scope(id: string, label: string, icon: string, n: number)
		local on = p.scope == id
		local name = label .. " · " .. n .. (if n == 1 then " model" else " models")
		local b = kit.button(rail, id, {
			class = if on then "bots-pk-scope on" else "bots-pk-scope", role = "tab",
			["aria-selected"] = if on then "true" else "false", ["aria-label"] = name, title = name,
			on = { click = function(ui)
				p.scope = if on then "all" else id
				keep_listed(S)
				S.redraw(ui)
				S.grab(ui, chat.SEARCH)
			end },
		})
		parts.glyph(b, "i", icon)
	end
	scope("all", "All models", "sparkle", #model.models)
	for _, pr in model.providers do
		scope(pr.id, pr.label, pr.icon, count[pr.id] or 0)
	end

	local main = kit.el(box, "main", "div", { class = "bots-pk-main" })
	local find = kit.el(main, "find", "div", { class = "bots-pk-find" })
	parts.glyph(find, "i", "search")
	kit.field(find, "q", {
		class = "bots-pk-q", type = "search", placeholder = "Search models…", value = p.query, ["aria-label"] = "Search models",
		on = {
			input = function(ui, ev)
				p.query = ev.value
				keep_listed(S)
				S.redraw(ui)
			end,
			-- With nothing typed, ← and → have no text to move through: they set the thinking level.
			keydown = function(ui, ev)
				if p.query == "" and (ev.value == "ArrowLeft" or ev.value == "ArrowRight") then
					set_level(ui, if ev.value == "ArrowLeft" then at - 1 else at + 1)
				end
			end,
		},
	})
	kit.el(find, "n", "span", { class = "bots-pk-n", text = if #shown == #model.models then tostring(#shown) else #shown .. " of " .. #model.models })

	local list = kit.el(main, "list", "div", { class = "bots-pk-list", role = "listbox", ["aria-label"] = "Models" })
	if #shown == 0 then
		kit.el(list, "none", "div", { class = "bots-pk-none", text = if #model.models == 0 then "Asking omp for its models…" else "No models match “" .. p.query .. "”" })
	end
	local group: string? = nil
	for _, m in shown do
		if q == "" and m.provider ~= group then
			group = m.provider
			local pr = parts.find(model.providers, m.provider)
			local label = kit.el(list, "g-" .. m.provider, "div", { class = "bots-pk-group" })
			kit.el(label, "t", "span", { text = if pr then pr.label else m.provider })
			kit.el(label, "n", "span", { class = "dim", text = tostring(count[m.provider]) })
		end
		local id = m.id
		local on, current = p.sel == id, bot.model == id
		local row = kit.button(list, m.key, {
			class = "bots-pk-row" .. (if on then " on" else "") .. (if current then " current" else ""),
			role = "option", ["aria-selected"] = if current then "true" else "false", tabindex = "-1",
			on = { click = function(ui)
				use_model(S, ui, id)
			end },
		})
		parts.glyph(row, "i", m.icon)
		local name = kit.el(row, "name", "span", { class = "bots-pk-name" })
		local at = if q ~= "" then string.find(string.lower(m.label), q, 1, true) else nil
		if at then
			kit.el(name, "a", "span", { text = string.sub(m.label, 1, at - 1) })
			kit.el(name, "hit", "span", { class = "hit", text = string.sub(m.label, at, at + #q - 1) })
			kit.el(name, "b", "span", { text = string.sub(m.label, at + #q) })
		else
			kit.el(name, "a", "span", { text = m.label })
		end
		if current then
			parts.glyph(row, "check", "check", "bots-ico bots-pk-check")
		end
	end

	-- The thinking level of the selected bot: Tern's slider, unseen, over the liquid one.
	local foot = kit.el(box, "foot", "div", { class = "bots-pk-foot" })
	parts.glyph(foot, "i", "brain")
	ladder = model.efforts
	local function level(ui, ev)
		set_level(ui, tonumber(ev.value))
		S.slid(ui)
	end
	local meter = kit.el(foot, "meter", "div", { class = "bots-lq-box" })
	liquid(meter, model, bot, at, #model.efforts - 1)
	kit.el(meter, "level", "div", {
		class = "sf-slider-track bots-pk-level",
		slider = { label = "Thinking level", min = 0, max = #model.efforts - 1, step = 1, value = at, format = level_text },
		on = { step = level, change = level, pointerup = S.slid },
	})
end

return picker
