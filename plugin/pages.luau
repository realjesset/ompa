--!strict
-- The Character and Routines tabs and the New bot dialog. The SOUL.md being edited and the dialog's
-- fields live here until Save or Create sends them.
local kit = tern.kit
local parts = require("parts")

local pages = {}

-- Node keys panel.luau focuses.
pages.SOURCE = "bots/main/page/soul/doc/src"
pages.NAME = "bots/new/card/f-name/in"

-- Character ---------------------------------------------------------------------------------------------------------

local SOURCE_KEYS = table.freeze({ ["ctrl+enter"] = "save", ["cmd+enter"] = "save" })

local function card_head(card: any, meta: string, path: string?): any
	local head = kit.el(card, "head", "div", { class = "bots-card-head" })
	parts.glyph(head, "i", "markdown")
	kit.el(head, "file", "span", { class = "bots-card-title", text = "SOUL.md", title = path })
	kit.el(head, "meta", "span", { class = "bots-card-meta", text = meta })
	return kit.el(head, "end", "span", { class = "bots-card-end" })
end

local function soul(S: any, page: any, bot: any)
	local model = S.model
	local s = model.soul
	local box = kit.el(page, "soul", "div", { class = "bots-measure bots-soul" })
	if s.editing then
		local save = function(ui)
			S.send(ui, "save", S.source or "")
		end
		local card = kit.el(box, "doc", "section", {
			class = "bots-card editing", keys = SOURCE_KEYS,
			on = { shortcut = function(ui, ev)
				if ev.value == "save" then
					save(ui)
				end
			end },
		})
		local tools = card_head(card, "Editing the Markdown source", s.path)
		parts.button(tools, "cancel", "Cancel", "quiet", function(ui)
			S.send(ui, "discard", "")
		end, nil, { "esc" })
		parts.button(tools, "save", "Save", "accent", save, nil, { "⌃", "⏎" })
		kit.field(card, "src", {
			class = "bots-source", value = S.source or "", spellcheck = "false", ["aria-label"] = "SOUL.md",
			placeholder = "## Identity\nWho is this bot, and what is its one job?",
			on = { input = function(_ui, ev)
				S.source = ev.value
			end },
		}, true)
	elseif s.error or not s.text then
		local none = kit.el(box, "none", "div", { class = "bots-empty", role = "status" })
		parts.glyph(none, "i", "warn")
		kit.el(none, "t", "div", { class = "bots-empty-title", text = "No character to show" })
		kit.el(none, "d", "div", { class = "bots-empty-text", text = s.error or "This bot has no SOUL.md yet." })
	else
		local card = kit.el(box, "doc", "section", { class = "bots-card" })
		local tools = card_head(card,
			bot.name .. "'s character · " .. bot.access .. " · " .. parts.effort_label(model, bot.effort) .. " thinking", s.path)
		parts.button(tools, "edit", "Edit", "", function(ui)
			S.send(ui, "edit", "")
		end, "pen")
		-- A new node for each text the file has had: the leaf is read once, when it is embedded.
		kit.el(card, "text-" .. model.sel .. "-" .. S.soul_rev, "div", { class = "bots-md bots-card-body", embed = { kind = "native", value = "soul" } })
	end
	if bot.live and not s.editing then
		local how = kit.el(box, "how", "section", { class = "bots-card bots-how" })
		local head = kit.el(how, "head", "div", { class = "bots-card-head" })
		parts.glyph(head, "i", "sliders")
		kit.el(head, "t", "span", { class = "bots-card-title", text = "How it works" })
		kit.el(head, "meta", "span", { class = "bots-card-meta", text = "Where " .. bot.name .. " gets work done" })
		parts.modes(S, how, "modes", bot.mode)
	end
end

-- A group has no SOUL.md: its members answer in their own voices.
local function members(S: any, page: any, bot: any)
	local model = S.model
	local box = kit.el(page, "members", "div", { class = "bots-measure bots-members" })
	kit.el(box, "note", "div", { class = "bots-note", text = "A group has no character of its own. Each member answers in its own voice." })
	for _, id in bot.members or {} do
		local b = model.bots[id]
		local row = kit.button(box, "r-" .. id, {
			class = "bots-row", ["aria-label"] = "Open " .. b.name .. "'s character",
			on = { click = function(ui)
				S.send(ui, "character", id)
			end },
		})
		parts.avatar(row, "av", b.name, "md", false, b.status)
		local txt = kit.el(row, "txt", "span", { class = "bots-row-txt" })
		kit.el(txt, "n", "span", { class = "bots-row-name", text = b.name })
		kit.el(txt, "r", "span", { class = "bots-row-last", text = parts.meta(model, b) })
		parts.glyph(row, "go", "chev-r")
	end
end

function pages.character(S: any, col: any, bot: any)
	local page = kit.el(col, "page", "div", { class = "bots-page" })
	if bot.group then
		members(S, page, bot)
	else
		soul(S, page, bot)
	end
end

-- Routines ----------------------------------------------------------------------------------------------------------

function pages.routines(S: any, col: any, bot: any)
	local model = S.model
	local page = kit.el(col, "page", "div", { class = "bots-page" })
	local box = kit.el(page, "routines", "div", { class = "bots-measure bots-routines" })
	local rows, paused = {}, 0
	for _, r in model.routines do
		if if bot.group then table.find(bot.members or {}, r.bot) ~= nil else r.bot == model.sel then
			table.insert(rows, r)
			if not r.on then
				paused += 1
			end
		end
	end
	local note = kit.el(box, "note", "div", { class = "bots-note" })
	kit.el(note, "n", "span", { class = "strong", text = if #rows == 1 then "1 routine" else #rows .. " routines" })
	kit.el(note, "d", "span", { text = (if paused > 0 then " · " .. paused .. " paused" else "")
		.. " · Routines wake " .. (if bot.group then "a member" else bot.name) .. " on a schedule." })

	local tbl = kit.el(box, "list", "div", { class = if bot.group then "bots-table group" else "bots-table", role = "table" })
	local head = kit.el(tbl, "head", "div", { class = "bots-tr head", role = "row" })
	kit.el(head, "what", "span", { role = "columnheader", text = "Routine" })
	if bot.group then
		kit.el(head, "bot", "span", { role = "columnheader", text = "Bot" })
	end
	kit.el(head, "when", "span", { role = "columnheader", text = "When" })
	kit.el(head, "last", "span", { role = "columnheader", text = "Last run" })
	kit.el(head, "on", "span", { role = "columnheader", ["aria-label"] = "Pause or resume" })
	if #rows == 0 then
		kit.el(tbl, "none", "div", { class = "bots-table-none", text = bot.name .. " has no routines yet" })
	end
	for _, r in rows do
		local id = r.id
		local row = kit.el(tbl, id, "div", { class = if r.on then "bots-tr" else "bots-tr paused", role = "row" })
		kit.el(row, "what", "span", { class = "bots-td-what", role = "cell", text = r.what })
		if bot.group then
			kit.el(row, "bot", "span", { role = "cell", text = model.bots[r.bot].name })
		end
		local when = kit.el(row, "when", "span", { class = "bots-td-when", role = "cell" })
		if not r.on then
			parts.glyph(when, "i", "pause")
			kit.el(when, "p", "span", { text = "Paused" })
			kit.el(when, "t", "span", { class = "dim", text = " · " .. r.when })
		else
			kit.el(when, "t", "span", { text = r.when })
		end
		local last = kit.el(row, "last", "span", { class = "bots-td-last", role = "cell" })
		kit.el(last, "dot", "span", { class = "bots-tone " .. r.tone, ["aria-hidden"] = "true" })
		kit.el(last, "t", "span", { text = r.last })
		local cell = kit.el(row, "on", "span", { class = "bots-td-on", role = "cell" })
		parts.button(cell, "flip", if r.on then "Pause" else "Resume", "sm", function(ui)
			S.send(ui, "flip", id)
		end, if r.on then "pause" else "play")
	end
end

-- New bot -----------------------------------------------------------------------------------------------------------

local ESCAPES: { [string]: string } = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function quoted(s: string): string
	s = string.gsub(s, '[%c"\\]', function(c)
		return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
	end)
	return '"' .. s .. '"'
end

-- The form as the JSON object `create` takes.
local function payload(f: any): string
	return "{" .. table.concat({
		'"name":' .. quoted(f.name),
		'"job":' .. quoted(f.job),
		'"voice":' .. quoted(f.voice),
		'"model":' .. quoted(f.model),
		'"access":' .. quoted(f.access),
		'"mode":' .. quoted(f.mode),
	}, ",") .. "}"
end

local FIELD_KEYS = table.freeze({ enter = "create" })
-- No `focus` here: the name field does not exist yet when the layer opens. panel.luau focuses it after the pass.
local DIALOG_LAYER = table.freeze({ tier = "modal", trap = "stage" })

function pages.dialog(S: any, shell: any)
	local model = S.model
	local f = S.form
	local function create(ui)
		S.send(ui, "create", payload(f))
	end
	local function cancel(ui)
		S.send(ui, "cancel", "")
	end
	-- The scrim covers the panel, not the toolbar: a press on it, outside the card, closes the dialog.
	local scrim = kit.el(shell, "new", "div", {
		class = "bots-scrim", layer = DIALOG_LAYER,
		on = {
			dismiss = cancel,
			click = function(ui, ev)
				if ev.target == "bots/new" then
					cancel(ui)
				end
			end,
		},
	})
	local card = kit.el(scrim, "card", "div", { class = "bots-dialog", role = "dialog", ["aria-label"] = "New bot" })
	local head = kit.el(card, "head", "div", { class = "bots-dialog-head" })
	parts.glyph(head, "i", "users")
	kit.el(head, "t", "span", { text = "New bot" })

	local function field(key: string, label: string, hint: string?, err: string?): (any, () -> ())
		local box = kit.el(card, "f-" .. key, "label", { class = "bots-field" })
		kit.el(box, "l", "span", { class = "bots-field-label", text = label })
		return box, function()
			if err then
				kit.el(box, "e", "span", { class = "bots-field-error", role = "alert", text = err })
			elseif hint then
				kit.el(box, "h", "span", { class = "bots-field-hint", text = hint })
			end
		end
	end
	local function text(key: string, label: string, placeholder: string, hint: string?, err: string?)
		local box, foot = field(key, label, hint, err)
		kit.field(box, "in", {
			class = if err then "bots-input bad" else "bots-input", value = f[key], placeholder = placeholder,
			["aria-invalid"] = err ~= nil, keys = FIELD_KEYS,
			on = {
				input = function(_ui, ev)
					f[key] = ev.value
				end,
				shortcut = function(ui, ev)
					if ev.value == "create" then
						create(ui)
					end
				end,
			},
		})
		foot()
	end
	text("name", "Name", "Patch", nil, model.form.error)
	text("job", "Its one job", "Fix bugs and add tests", "One job per bot works best.")
	text("voice", "Voice", "Terse. Cause first, then the fix.", "How it talks to you. Starts its SOUL.md; edit it later under Character.")

	-- Tern's menus take 64 rows. The list starts with the group of omp's default model, newest first.
	local options = {}
	for k = 1, math.min(#model.models, 40) do
		local m = model.models[k]
		table.insert(options, { id = m.id, label = m.label, icon = m.icon })
	end
	if #options == 0 then
		options[1] = { id = "", label = "omp's default model" }
	end
	local mbox, mfoot = field("model", "Model")
	parts.select(mbox, "in", S.menu_props("bots-select", "Model"), options, f.model, function(ui, id)
		f.model = id
		S.redraw(ui)
	end)
	mfoot()
	local ways = {}
	for _, m in model.modes do
		table.insert(ways, { id = m.id, label = m.label, icon = m.icon })
	end
	local wbox, wfoot = field("mode", "How it works", parts.find(model.modes, f.mode).detail)
	kit.select(wbox, "in", S.menu_props("bots-select", "How it works"), ways, f.mode, function(ui, id)
		f.mode = id
		S.redraw(ui)
	end)
	wfoot()
	local levels = {}
	for _, a in model.access do
		table.insert(levels, { id = a, label = a })
	end
	local abox, afoot = field("access", "Permissions", "Bots work across your whole machine, so risky steps ask you first.")
	kit.select(abox, "in", S.menu_props("bots-select", "Permissions"), levels, f.access, function(ui, id)
		f.access = id
		S.redraw(ui)
	end)
	afoot()

	local foot = kit.el(card, "foot", "div", { class = "bots-dialog-foot" })
	parts.button(foot, "cancel", "Cancel", "quiet", cancel, nil, { "esc" })
	parts.button(foot, "create", "Create bot", "accent", create, nil, { "⏎" })
end

-- What an opened dialog starts with.
function pages.blank(model: any): any
	local chosen = model.settings
	local model_id = if chosen.bot_model ~= "" then chosen.bot_model else model.default_model or (if model.models[1] then model.models[1].id else "")
	return { name = "", job = "", voice = "", model = model_id, access = chosen.bot_access, mode = chosen.bot_mode }
end

return pages
