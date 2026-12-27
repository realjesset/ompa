--!strict
-- The Character (or Members) and Routines tabs, and the dialog for a new bot or group. The SOUL.md being edited and the dialog's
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

-- A group has no SOUL.md: its members answer in their own voices. Below them, who could join.
local function members(S: any, page: any, bot: any)
	local model = S.model
	local box = kit.el(page, "members", "div", { class = "bots-measure bots-members" })
	kit.el(box, "note", "div", { class = "bots-note", text = (if bot.topic and bot.topic ~= "" then bot.topic .. ". " else "")
		.. "Each member answers in its own voice, and remembers the group in its own chat." })
	local function row(id: string, joined: boolean)
		local b = model.bots[id]
		local line = kit.el(box, "m-" .. id, "div", { class = "bots-member" })
		local open = kit.button(line, "r", {
			class = "bots-row", ["aria-label"] = "Open " .. b.name .. "'s character",
			on = { click = function(ui)
				S.send(ui, "character", id)
			end },
		})
		parts.avatar(open, "av", b.name, "md", nil, b.status)
		local txt = kit.el(open, "txt", "span", { class = "bots-row-txt" })
		kit.el(txt, "n", "span", { class = "bots-row-name", text = b.name })
		kit.el(txt, "r", "span", { class = "bots-row-last", text = parts.meta(model, b) })
		if bot.live and not (joined and #bot.members == 1) then
			parts.button(line, "act", if joined then "Remove" else "Add", if joined then "quiet sm" else "sm", function(ui)
				S.send(ui, "member", id)
			end)
		end
	end
	for _, id in bot.members or {} do
		row(id, true)
	end
	local others = {}
	for _, id in if bot.live then model.order else {} do
		local b = model.bots[id]
		if b.live and not b.group and not table.find(bot.members, id) then
			table.insert(others, id)
		end
	end
	if #others > 0 then
		kit.el(box, "more", "div", { class = "bots-side-label", text = "Not in this group" })
		for _, id in others do
			row(id, false)
		end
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

local ESCAPES: { [string]: string } = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function quoted(s: string): string
	s = string.gsub(s, '[%c"\\]', function(c)
		return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
	end)
	return '"' .. s .. '"'
end

pages.ROUTINE = "bots/main/page/routines/form/what"

local DAY_NAMES = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local STEPS = { 15, 30, 60, 120, 180, 240, 360, 720 } -- minutes
local ROUTINE_KEYS = table.freeze({ ["ctrl+enter"] = "save", ["cmd+enter"] = "save" })

local function every_label(minutes: number): string
	if minutes % 60 ~= 0 then
		return "Every " .. minutes .. " minutes"
	end
	return if minutes == 60 then "Every hour" else "Every " .. minutes // 60 .. " hours"
end

-- What the form starts with: a new routine, or the row `r`.
local function draft(r: any?): any
	local spec = if r then r.spec else {}
	return { id = if r then r.id else nil, what = if r then r.what else "", kind = if spec.every then "every" else "at",
		at = spec.at or "09:00", days = spec.days or "12345", every = spec.every or 120 }
end

local function routine_form(S: any, box: any)
	local f = S.routine
	local time_ok = string.match(f.at, "^[01]?%d:[0-5]%d$") ~= nil or string.match(f.at, "^2[0-3]:[0-5]%d$") ~= nil
	local ready = string.find(f.what, "%S") ~= nil and (f.kind == "every" or (time_ok and f.days ~= ""))
	local function save(ui: any)
		if not ready then
			return
		end
		local when = if f.kind == "every" then '{"every":' .. f.every .. "}" else '{"at":' .. quoted(f.at) .. ',"days":' .. quoted(f.days) .. "}"
		S.routine = nil
		S.send(ui, "routine", "{" .. (if f.id then '"id":' .. quoted(f.id) .. "," else "") .. '"what":' .. quoted(f.what) .. ',"when":' .. when .. "}")
	end
	local card = kit.el(box, "form", "section", { class = "bots-card bots-rt-form", ["aria-label"] = "Routine", keys = ROUTINE_KEYS,
		on = { shortcut = function(ui, ev)
			if ev.value == "save" then
				save(ui)
			end
		end } })
	kit.field(card, "what", { class = "bots-rt-what", value = f.what, ["aria-label"] = "What it should do",
		placeholder = "What should it do? For example: check every project for failing tests and tell me which broke",
		on = { input = function(ui, ev)
			f.what = ev.value
			S.redraw(ui)
		end } }, true)
	local when = kit.el(card, "when", "div", { class = "bots-rt-when" })
	kit.segmented(when, "kind", { class = "bots-tabs", ["aria-label"] = "When" }, {
		{ id = "at", label = "At a time" },
		{ id = "every", label = "Every so often" },
	}, f.kind, function(ui, id)
		f.kind = id
		S.redraw(ui)
	end)
	if f.kind == "every" then
		local options, known = {}, false
		for _, n in STEPS do
			known = known or n == f.every
			table.insert(options, { id = tostring(n), label = every_label(n) })
		end
		if not known then
			table.insert(options, 1, { id = tostring(f.every), label = every_label(f.every) })
		end
		kit.select(when, "every", S.menu_props("bots-select bots-rt-every", "How often"), options, tostring(f.every), function(ui, id)
			f.every = tonumber(id)
			S.redraw(ui)
		end)
	else
		kit.field(when, "at", { class = if time_ok then "bots-input bots-rt-at" else "bots-input bots-rt-at bad", value = f.at, placeholder = "09:00", ["aria-label"] = "Time",
			["aria-invalid"] = not time_ok, on = { input = function(ui, ev)
				f.at = ev.value
				S.redraw(ui)
			end } })
		local days = kit.el(when, "days", "div", { class = "bots-rt-days", role = "group", ["aria-label"] = "Days" })
		for d, name in DAY_NAMES do
			local mark = tostring(d)
			local on = string.find(f.days, mark, 1, true) ~= nil
			kit.button(days, "d" .. d, { class = if on then "bots-rt-day on" else "bots-rt-day", ["aria-pressed"] = if on then "true" else "false", text = name,
				on = { click = function(ui)
					f.days = if on then (string.gsub(f.days, mark, "")) else f.days .. mark
					S.redraw(ui)
				end } })
		end
	end
	local foot = kit.el(card, "foot", "div", { class = "bots-rt-foot" })
	kit.el(foot, "hint", "span", { class = "bots-field-hint", text = "Runs while this Mac is awake, also with Tern's window closed." })
	parts.button(foot, "cancel", "Cancel", "quiet", function(ui)
		S.routine = nil
		S.redraw(ui)
	end, nil, { "esc" })
	parts.button(foot, "save", if f.id then "Save" else "Add routine", if ready then "accent" else "off", save)
end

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
	local note = kit.el(box, "note", "div", { class = "bots-note bots-rt-note" })
	kit.el(note, "n", "span", { class = "strong", text = if #rows == 1 then "1 routine" else #rows .. " routines" })
	kit.el(note, "d", "span", { class = "bots-grow", text = (if paused > 0 then paused .. " paused · " else "")
		.. "Routines wake " .. (if bot.group then "a member" else bot.name) .. " on a schedule." .. (if bot.live then " You can also ask for one in the chat." else "") })
	if bot.live and not S.routine then
		parts.button(note, "new", "New routine", "sm", function(ui)
			S.routine = draft()
			S.redraw(ui)
			S.grab(ui, pages.ROUTINE)
		end, "plus")
	end
	if S.routine then
		routine_form(S, box)
	end

	local tbl = kit.el(box, "list", "div", { class = if bot.group then "bots-table group" else "bots-table", role = "table" })
	local head = kit.el(tbl, "head", "div", { class = "bots-tr head", role = "row" })
	kit.el(head, "what", "span", { role = "columnheader", text = "Routine" })
	if bot.group then
		kit.el(head, "bot", "span", { role = "columnheader", text = "Bot" })
	end
	kit.el(head, "when", "span", { role = "columnheader", text = "When" })
	kit.el(head, "last", "span", { role = "columnheader", text = "Last run" })
	kit.el(head, "on", "span", { role = "columnheader", ["aria-label"] = "Actions" })
	if #rows == 0 then
		kit.el(tbl, "none", "div", { class = "bots-table-none", text = bot.name .. " has no routines yet" })
	end
	for _, r in rows do
		local id = r.id
		local row = kit.el(tbl, id, "div", { class = if r.on then "bots-tr" else "bots-tr paused", role = "row" })
		kit.el(row, "what", "span", { class = "bots-td-what", role = "cell", text = r.what, title = r.what })
		if bot.group then
			kit.el(row, "bot", "span", { role = "cell", text = model.bots[r.bot].name })
		end
		local when = kit.el(row, "when", "span", { class = "bots-td-when", role = "cell" })
		if not r.on then
			parts.glyph(when, "i", "pause")
			kit.el(when, "p", "span", { text = "Paused" })
			kit.el(when, "t", "span", { class = "dim", text = " · " .. r.when })
		else
			kit.el(when, "t", "span", { text = r.when, title = r.next })
		end
		local last = kit.el(row, "last", "span", { class = "bots-td-last", role = "cell" })
		kit.el(last, "dot", "span", { class = "bots-tone " .. r.tone, ["aria-hidden"] = "true" })
		kit.el(last, "t", "span", { text = r.last })
		local cell = kit.el(row, "on", "span", { class = "bots-td-on", role = "cell" })
		if not r.spec then
			parts.button(cell, "flip", if r.on then "Pause" else "Resume", "sm", function(ui)
				S.send(ui, "flip", id)
			end, if r.on then "pause" else "play")
			continue
		elseif S.sure == id then
			parts.button(cell, "no", "Keep", "quiet sm", function(ui)
				S.sure = nil
				S.redraw(ui)
			end)
			parts.button(cell, "yes", "Delete", "sm danger", function(ui)
				S.sure = nil
				S.send(ui, "routine_remove", id)
			end)
			continue
		end
		parts.icon_button(cell, "now", "play", "Run now", function(ui)
			S.send(ui, "routine_now", id)
		end)
		if not r.spec.once then
			parts.icon_button(cell, "edit", "pen", "Edit", function(ui)
				S.routine = draft(r)
				S.redraw(ui)
				S.grab(ui, pages.ROUTINE)
			end)
		end
		parts.icon_button(cell, "flip", if r.on then "pause" else "repeat", if r.on then "Pause" else "Resume", function(ui)
			S.send(ui, "flip", id)
		end)
		parts.icon_button(cell, "delete", "x", "Delete", function(ui)
			S.sure = id
			S.redraw(ui)
		end)
	end
end

-- New bot or group --------------------------------------------------------------------------------------------------

-- The form as the JSON object `create` takes.
local function payload(S: any, f: any): string
	local members = {}
	for _, id in S.model.order do
		if f.members[id] then
			table.insert(members, quoted(id))
		end
	end
	return "{" .. table.concat({
		'"kind":' .. quoted(f.kind),
		'"members":[' .. table.concat(members, ",") .. "]",
		'"name":' .. quoted(f.name),
		'"job":' .. quoted(f.job),
		'"voice":' .. quoted(f.voice),
		'"model":' .. quoted(f.model),
		'"access":' .. quoted(f.access),
		'"mode":' .. quoted(f.mode),
		'"place":' .. quoted(f.place),
	}, ",") .. "}"
end

local FIELD_KEYS = table.freeze({ enter = "create" })
-- No `focus` here: the name field does not exist yet when the layer opens. panel.luau focuses it after the pass.
local DIALOG_LAYER = table.freeze({ tier = "modal", trap = "stage" })

function pages.dialog(S: any, shell: any)
	local model = S.model
	local f = S.form
	local function create(ui)
		S.send(ui, "create", payload(S, f))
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
	local card = kit.el(scrim, "card", "div", { class = "bots-dialog", role = "dialog", ["aria-label"] = if f.kind == "group" then "New group" else "New bot" })
	local head = kit.el(card, "head", "div", { class = "bots-dialog-head" })
	parts.glyph(head, "i", "users")
	kit.el(head, "t", "span", { class = "bots-grow", text = if f.kind == "group" then "New group" else "New bot" })
	kit.segmented(head, "kind", { class = "bots-tabs", ["aria-label"] = "What to add" }, { { id = "bot", label = "Bot" }, { id = "group", label = "Group" } }, f.kind, function(ui, id)
		f.kind = id
		S.redraw(ui)
		S.grab(ui, pages.NAME)
	end)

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
	local function foot_of(label: string)
		local foot = kit.el(card, "foot", "div", { class = "bots-dialog-foot" })
		parts.button(foot, "cancel", "Cancel", "quiet", cancel, nil, { "esc" })
		parts.button(foot, "create", label, "accent", create, nil, { "⏎" })
	end
	text("name", "Name", if f.kind == "group" then "Launch room" else "Patch", nil, model.form.error)
	if f.kind == "group" then
		text("job", "What it is for", "Get the launch out", "Every member is told.")
		local pick, done = field("members", "Members", "You are in it too. Write to all of them, or call one with @.")
		local list = kit.el(pick, "list", "div", { class = "bots-pick-list", role = "group", ["aria-label"] = "Members" })
		for _, id in model.order do
			local b = model.bots[id]
			if b.live and not b.group then
				local on = f.members[id] == true
				local row = kit.button(list, id, { class = if on then "bots-pick-row on" else "bots-pick-row", role = "checkbox", ["aria-checked"] = if on then "true" else "false", ["aria-label"] = b.name,
					on = { click = function(ui)
						f.members[id] = if on then nil else true
						S.redraw(ui)
					end } })
				parts.avatar(row, "av", b.name, "xs")
				kit.el(row, "n", "span", { class = "strong", text = b.name })
				kit.el(row, "r", "span", { class = "bots-tags-about", text = b.role })
				if on then
					parts.glyph(row, "ok", "check", "bots-ico bots-mode-check")
				end
			end
		end
		done()
		foot_of("Create group")
		return
	end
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
	local places = {}
	for _, p in model.places do
		table.insert(places, { id = p.id, label = p.label, icon = p.icon })
	end
	local pbox, pfoot = field("place", "Where it works", parts.find(model.places, f.place).detail .. ".")
	kit.select(pbox, "in", S.menu_props("bots-select", "Where it works"), places, f.place, function(ui, id)
		f.place = id
		S.redraw(ui)
	end)
	pfoot()
	local ways = {}
	for _, m in model.modes do
		table.insert(ways, { id = m.id, label = m.label, icon = m.icon })
	end
	local wbox, wfoot = field("mode", "Bigger work", parts.find(model.modes, f.mode).detail)
	kit.select(wbox, "in", S.menu_props("bots-select", "Bigger work"), ways, f.mode, function(ui, id)
		f.mode = id
		S.redraw(ui)
	end)
	wfoot()
	local levels = {}
	for _, a in model.access do
		table.insert(levels, { id = a, label = a })
	end
	local abox, afoot = field("access", "Permissions", if f.place == "mac" then "What it may do on your Mac without asking." else "In its own space it does what it likes; what leaves it always asks.")
	kit.select(abox, "in", S.menu_props("bots-select", "Permissions"), levels, f.access, function(ui, id)
		f.access = id
		S.redraw(ui)
	end)
	afoot()

	foot_of("Create bot")
end

-- What an opened dialog starts with.
function pages.blank(model: any): any
	local chosen = model.settings
	local model_id = if chosen.bot_model ~= "" then chosen.bot_model else model.default_model or (if model.models[1] then model.models[1].id else "")
	return { kind = "bot", members = {}, name = "", job = "", voice = "", model = model_id, access = chosen.bot_access, mode = chosen.bot_mode, place = chosen.bot_place }
end

return pages
