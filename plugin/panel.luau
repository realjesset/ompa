--!strict
-- The team list the toolbar's Bots button slides in beside the terminals, and the screen a bot opens over them.
-- host.luau owns the team and window.luau hands this bundle its model; what you type (the draft, the picker's query,
-- the SOUL.md being edited, the New bot and routine fields) stays here and reaches the controller only when sent.
local kit = tern.kit
-- Loaded one at a time (`load`), most of them when a bot's screen first opens. Tern gives each call here 50 ms by the
-- clock and stops the panel past that, which loading all of them at once can outlast while the machine is busy.
local shots: any, parts: any
local history: any, chat: any, picker: any, composer: any, pages: any, tagger: any
local prefs: any

local ROOT = "bots"
-- An unseen field, for screens with nothing to type in: focus holds only on a field, and without it what is typed there
-- would go to the terminal behind.
local SINK = "bots/sink"
local IDLE_MS = 60000 -- a screen closed this long is taken down
local view = kit.view()

-- What this instance keeps for itself. `model` is the controller's last word.
local S: any = {
	view = view,
	model = nil,
	logs = {}, -- [bot id] = the messages held and drawn (history.luau); only the open bot's
	fixed = {}, -- the part of the model that is sent only when it changes
	asked = false, -- the model list was asked for
	greeted = false, -- the controller was told that this panel is new
	scrolling = false, -- the transcript is moving
	filling = nil, -- the timer that draws older messages
	drafts = {}, -- [bot id] = the unsent message
	answers = {}, -- [bot id, newline, question id] = what is typed in the question's field
	picks = {}, -- the same = the options ticked, by their places
	back = 0, -- the last message that came back unsent
	pics = {}, -- [bot id] = the ids of the pictures its draft names, in order (shots.luau)
	gone = {}, -- [picture id] = sent or removed, though a model on its way may still list it
	caret = {}, -- [bot id] = where typing was in the draft, in bytes
	picker = nil, -- the open model picker: { query, scope, sel }
	source = nil, -- the SOUL.md text being edited
	soul_rev = 0, -- counts the texts the Character card has shown
	form = nil, -- the New bot fields
	routine = nil, -- the routine being written (pages.luau)
	sure = nil, -- the routine whose Delete waits for a second click
	prefs = nil, -- the open settings: { page, query, sure }
	entering = false, -- Enter went down in the composer
	cast = nil, -- the names faces were last given to
	tags = {}, -- [tag] = the bot or group it calls
	tagging = nil, -- the open `@` menu: { at, query, sel } (tagger.luau)
	untagged = nil, -- where the `@` is whose menu was closed
	focus = nil, -- the node that last held focus, as `focusin` said
	out = true, -- focus is outside the panel
	pressed = false, -- a press or click in the panel was just seen
	expiry = nil, -- the timer that ends `pressed`
	menu = false, -- one of Tern's menus is open for a select of ours
	cheer = nil, -- the bot whose step was just allowed: its row throws sparks once
	context = nil, -- the bot whose context `/context` is showing
	folded = {}, -- [bot id] = its strip of many workers is folded away
	leaving = nil, -- the timer that ends the team list's way out
	drawn = false, -- the bot's screen is built: from when it first opens until it has been closed for a while
	idle = nil, -- the timer that takes it down
}

function S.send(ui: any, name: string, value: string)
	ui.send(ROOT, name, value)
end

-- While open, the panel is a layer that traps the stage: keys and focus stay in it, never in a terminal behind,
-- and the toolbar and tabs stay live. Hiding it gives focus back to where it was.
local LAYER = table.freeze({ tier = "sheet", trap = "stage", focus = ROOT })
local KEYS = table.freeze({ escape = "back", ["ctrl+n"] = "new", ["ctrl+l"] = "side", ["cmd+up"] = "earlier", ["cmd+down"] = "later" })

-- The header -------------------------------------------------------------------------------------------------------

local function head(col: any, bot: any)
	local model = S.model
	local box = kit.el(col, "head", "header", { class = "bots-measure bots-head" })
	local meta = parts.meta(model, bot)
	local sig = {
		model.sel, bot.name, bot.status or "", if bot.working ~= nil then "1" else "0",
		meta, model.tab, if model.side then "1" else "0", if bot.group then "1" else "0",
		S.cast or "",
	}
	for _, id in model.order do
		local b = model.bots[id]
		table.insert(sig, id .. ":" .. b.name .. ":" .. (if b.group then "g" else "b") .. ":" .. (if parts.needs_you(b) then "!" else ""))
	end
	if kit.memo(box, table.concat(sig, "\1")) then
		return
	end
	local who = kit.el(box, "who", "div", { class = "bots-who" })
	parts.avatar(who, "av", bot.name, "lg", parts.faces(model, bot), bot.status, bot.working ~= nil)
	local txt = kit.el(who, "txt", "div", { class = "bots-who-txt" })
	kit.el(txt, "name", "h1", { class = "bots-name", text = bot.name })
	-- With the bot list hidden or no room for it, the name is the way to another bot (ompa.css swaps the two).
	local options: { any } = {}
	local grouped = false
	for _, id in model.order do
		local b = model.bots[id]
		if b.group and not grouped then
			grouped = true
			table.insert(options, "-")
		end
		table.insert(options, { id = id, label = b.name, keys = if parts.needs_you(b) then "Needs you" else nil })
	end
	kit.select(txt, "pick", S.menu_props("bots-pick", "Bot"), options, model.sel, function(ui, id)
		S.send(ui, "open", id)
	end)
	kit.el(txt, "meta", "div", { class = "bots-who-meta", text = meta })

	local views = { { id = "chat", label = "Chat" }, { id = "soul", label = if bot.group then "Members" else "Character" } }
	if not bot.group then
		table.insert(views, { id = "routines", label = "Routines" })
	end
	kit.segmented(box, "tabs", { class = "bots-tabs", ["aria-label"] = "View" }, views, model.tab, function(ui, id)
		S.send(ui, "tab", id)
	end)

	kit.el(box, "gap", "span", { class = "bots-grow" })
	local tools = kit.el(box, "tools", "div", { class = "bots-head-tools" })
	parts.icon_button(tools, "settings", "sliders", "Settings", function(ui)
		S.send(ui, "settings", "")
	end, nil, "bots-ib bots-head-new")
	parts.icon_button(tools, "new", "plus", "New bot", function(ui)
		S.send(ui, "new", "")
	end, { "⌃", "N" }, "bots-ib bots-head-new")
	if not model.side then
		parts.icon_button(tools, "show", "dock-right", "Show bots", function(ui)
			S.send(ui, "side", "")
		end, { "⌃", "L" }, "bots-ib bots-head-show")
	end
	parts.icon_button(tools, "close", "x", "Back to terminals", function(ui)
		S.send(ui, "close", "")
	end, { "esc" })
end

-- The bot list ------------------------------------------------------------------------------------------------------

local function side_row(list: any, id: string)
	local model = S.model
	local b = model.bots[id]
	local on = model.open and model.sel == id
	local row = kit.button(list, "r-" .. id, {
		class = if on then "bots-row on" else "bots-row", ["aria-current"] = on,
		on = { click = function(ui)
			S.send(ui, "open", id)
		end },
	})
	parts.avatar(row, "av", b.name, "md", parts.faces(model, b), b.status, b.working ~= nil)
	local txt = kit.el(row, "txt", "span", { class = "bots-row-txt" })
	local l1 = kit.el(txt, "l1", "span", { class = "bots-row-line" })
	kit.el(l1, "name", "span", { class = "bots-row-name", text = b.name })
	if b.working then
		parts.spinner(l1, "when", b.working)
	else
		kit.el(l1, "when", "span", { class = "bots-row-time", text = if b.day and b.day ~= model.today then parts.day(model.today, b.day) else b.time })
	end
	local l2 = kit.el(txt, "l2", "span", { class = "bots-row-line" })
	kit.el(l2, "last", "span", {
		class = if b.working then "bots-row-last bots-shimmer" else "bots-row-last",
		text = if b.working then b.working .. "…" else b.last,
	})
	if parts.needs_you(b) then
		parts.badge(l2, "flag", "Needs you", "warning")
	elseif b.unread then
		parts.badge(l2, "flag", tostring(b.unread), "accent")
	end
	local windows = #b.workers
	if windows > 0 then
		local badge = kit.el(l2, "crew", "span", { class = "badge bots-badge bots-crew-n", role = "img", ["aria-label"] = parts.count(windows, "Tern window") })
		parts.glyph(badge, "i", "terminal")
		kit.el(badge, "n", "span", { text = tostring(windows) })
	end
end

-- The list is always there while on, except that a bot's screen may take its room.
local function listed(model: any): boolean
	return model.on and (model.side or not model.open)
end

-- What stands in the list's place until the saved team is there.
local function absent(list: any, why: string?, doing: string?)
	local box = kit.el(list, "absent", "div", { class = "bots-absent", role = "status" })
	if not why then
		parts.spinner(box, "spin", "Loading")
		kit.el(box, "d", "div", { class = "bots-absent-text", text = doing or "Starting your bots" })
		return
	end
	local held = why == "locked"
	kit.el(box, "t", "div", { class = "bots-absent-title", text = if held then "Open in another window" else "Your bots can't start" })
	kit.el(box, "d", "div", { class = "bots-absent-text",
		text = if held then "Your bots show in one Tern window at a time. Use them there, or bring them here." else why })
	parts.button(box, "retry", if held then "Show them here" else "Try again", "sm", function(ui)
		S.send(ui, "retry", "")
	end)
end

-- Not part of the layer: beside live terminals a press here hands focus back to them, as in Tern's sidebar.
local function side(root: any, pressed: (ui: any) -> ())
	local model = S.model
	if not model.ready then
		local box = kit.el(root, "side", "aside", { class = "bots-side", ["aria-label"] = "Team" })
		kit.style(box, parts.LOOK)
		local top = kit.el(box, "head", "div", { class = "bots-side-head" })
		parts.glyph(top, "i", "users")
		kit.el(top, "t", "span", { class = "bots-side-title", text = "Team" })
		parts.icon_button(top, "hide", "dock-right", "Hide bots", function(ui)
			S.send(ui, "side", "")
		end)
		absent(kit.el(box, "list", "div", { class = "bots-side-list" }), model.why, model.doing)
		return
	end
	local bots: { string }, groups: { string } = {}, {}
	for _, id in model.order do
		table.insert(if model.bots[id].group then groups else bots, id)
	end
	local box = kit.el(root, "side", "aside", {
		class = "bots-side" .. (if listed(model) then "" else " out") .. (if model.open then " over" else "") .. (if model.settings.motion then "" else " still"),
		["aria-label"] = "Team",
		on = { pointerdown = pressed, pointerup = pressed, click = pressed },
	})
	kit.style(box, parts.LOOK)
	local sig = { if model.open then "1" else "0", model.sel, model.today or "", S.cast or "" }
	for _, id in model.order do
		local b = model.bots[id]
		table.insert(sig, table.concat({
			id, if b.group then "g" else "b", b.name, b.status or "", b.working or "", b.last or "",
			b.time or "", b.day or "", tostring(b.unread or 0), if parts.needs_you(b) then "!" else "",
			tostring(#b.workers), if b.group and b.members then table.concat(b.members, ",") else "",
		}, "\2"))
	end
	if kit.memo(box, table.concat(sig, "\1")) then
		return
	end
	local top = kit.el(box, "head", "div", { class = "bots-side-head" })
	parts.glyph(top, "i", "users")
	kit.el(top, "t", "span", { class = "bots-side-title", text = "Team" })
	parts.icon_button(top, "settings", "sliders", "Settings", function(ui)
		S.send(ui, "settings", "")
	end)
	parts.icon_button(top, "new", "plus", "New bot", function(ui)
		S.send(ui, "new", "")
	end, { "⌃", "N" })
	parts.icon_button(top, "hide", "dock-right", "Hide bots", function(ui)
		S.send(ui, "side", "")
	end, { "⌃", "L" })
	local list = kit.el(box, "list", "div", { class = "bots-side-list" })
	local function label(key: string, text: string, n: number)
		local l = kit.el(list, key, "div", { class = "bots-side-label" })
		kit.el(l, "t", "span", { text = text })
		kit.el(l, "n", "span", { class = "dim", text = tostring(n) })
	end
	label("h-bots", "Bots", #bots)
	for _, id in bots do
		side_row(list, id)
	end
	if #groups > 0 then
		label("h-groups", "Groups", #groups)
		for _, id in groups do
			side_row(list, id)
		end
	end
end

-- Focus -------------------------------------------------------------------------------------------------------------
-- Keys must never reach a terminal behind the panel. Tern treats a press in this slot like one in its sidebar
-- and hands focus back to the terminal on release. `ui.focus` cannot take focus back from there, but presenting
-- the layer again with a `focus` does, so every press, release and click in the panel is followed by a check.
-- Between the release and that check (one turn of this bundle) focus is the terminal's.

-- Where typing goes on the screen now showing.
local function resting(): string
	local model = S.model
	if S.prefs then
		return prefs.SEARCH
	elseif model.form and S.form then
		return pages.NAME
	elseif S.picker then
		return chat.SEARCH
	elseif model.tab == "chat" then
		-- A question takes the keys, but not from who is in the middle of a message.
		return (S.drafts[model.sel] or "") == "" and chat.answer(S) or chat.draft(model.sel)
	elseif model.tab == "soul" and model.soul.editing and not model.bots[model.sel].group then
		return pages.SOURCE
	elseif model.tab == "routines" and S.routine then
		return pages.ROUTINE
	end
	return SINK
end

-- Puts focus on `key`, wherever it is now.
local function grab(ui: any, key: string)
	if S.out then
		ui.layer(if S.prefs then prefs.ROOT else ROOT, if S.prefs then "modal" else LAYER.tier, { trap = LAYER.trap, focus = key })
	else
		ui.focus(key)
	end
end

-- Whether `key` is a field. Focus put back on a button does not hold: the keys would go to the terminal.
local function is_field(key: string): boolean
	return key == SINK or string.find(key, "/draft%-[^/]*$") ~= nil or string.find(key, "/q/say/answer$") ~= nil or string.find(key, "/f%-[^/]*/in$") ~= nil or string.find(key, "/form/what$") ~= nil
		or string.find(key, "/form/when/at$") ~= nil or string.find(key, "/find/q$") ~= nil or string.find(key, "/doc/src$") ~= nil
end

-- Takes focus back if a press or click in the panel sent it to the terminal: to the field that had it,
-- or to where typing goes when that was nothing in particular.
local function check(ui: any)
	if not S.out or not (S.model.open or S.prefs) or S.menu then
		return
	end
	local held: string? = S.focus
	-- The model picker has one place for keys, its search field: its slider can't hold focus.
	local inside = held ~= nil and is_field(held) and view.has(held) and (S.prefs == nil or string.sub(held, 1, #prefs.ROOT) == prefs.ROOT)
	grab(ui, if not S.picker and held and inside then held else resting())
end

-- A press, release or click in the panel: Tern may move focus to the terminal just before or after it.
local function pressed(ui: any)
	S.pressed = true
	if S.expiry then
		ui.cancel(S.expiry)
	end
	S.expiry = ui.after(400, function()
		S.pressed, S.expiry = false, nil
	end)
	ui.after(0, check)
end

-- Tern's slider keeps its presses and its focus changes to itself: a use of it counts as focus lost.
function S.slid(ui: any)
	S.out = true
	pressed(ui)
	ui.after(120, function(u)
		if S.picker then
			S.out = true
			check(u)
		end
	end)
end

-- A select's menu is Tern's own and takes focus while it is open.
function S.menu_props(class: string, label: string): any
	return {
		class = class, ["aria-label"] = label,
		on = {
			click = function()
				S.menu = true
			end,
			menu = function(ui)
				S.menu = false
				pressed(ui)
			end,
		},
	}
end

-- The panel ---------------------------------------------------------------------------------------------------------

-- Escape closes the innermost thing open; with only the chat open that is the chat, and the terminal has the keys again.
local function back(ui: any)
	local model = S.model
	if S.picker then
		picker.close(S, ui)
	elseif S.tagging then
		tagger.close(S)
		S.redraw(ui)
	elseif model.form then
		S.send(ui, "cancel", "")
	elseif model.soul.editing then
		S.send(ui, "discard", "")
	elseif S.routine then
		S.routine = nil
		S.redraw(ui)
	else
		S.send(ui, "close", "")
	end
end

-- This panel replaces one that Tern stopped, and lacks what that one had been sent. Only an event may ask for it.
local function lost(ui: any)
	view.render(ui, "", nil, function(root)
		local shell = kit.el(root, ROOT, "div", { class = "bots on", role = "region", ["aria-label"] = "Bots", tabindex = "-1", layer = LAYER })
		kit.style(shell, parts.LOOK)
		local box = kit.el(shell, "lost", "div", { class = "bots-empty", role = "status" })
		parts.glyph(box, "i", "info")
		kit.el(box, "t", "div", { class = "bots-empty-title", text = "The Bots panel was restarted" })
		kit.el(box, "d", "div", { class = "bots-empty-text", text = "Your bots kept working. Nothing was lost but unsent text." })
		parts.button(box, "again", "Show my bots", "accent", function(u)
			S.send(u, "again", "")
		end)
	end)
end

local function focused(_ui: any, ev: any)
	S.out, S.focus = false, ev.target
end

local function unfocused(ui: any)
	S.out = true
	if S.pressed then
		ui.after(0, check)
	end
end

local function draw(ui: any)
	local model = S.model
	view.render(ui, "", nil, function(root)
		if not model.ready then
			if model.on then
				side(root, pressed)
			end
			return
		end
		local bot = model.bots[model.sel]
		local shell = kit.el(root, ROOT, "div", {
			class = "bots" .. (if model.open then " on" else "") .. (if model.side then "" else " noside") .. (if model.settings.motion then "" else " still"),
			role = "region", ["aria-label"] = "Bots", tabindex = "-1",
			layer = if model.open then LAYER else "hidden",
			keys = KEYS,
			on = {
				shortcut = function(u, ev)
					if ev.value == "back" then
						back(u)
					elseif ev.value == "new" or ev.value == "side" then
						S.send(u, ev.value, "")
					elseif model.tab == "chat" then
						chat.step(S, u, if ev.value == "earlier" then -1 else 1)
					end
				end,
				focusin = focused,
				focusout = unfocused,
				pointerdown = pressed,
				pointerup = pressed,
				click = pressed,
			},
		})
		kit.style(shell, parts.LOOK)
		if model.open then
			kit.field(shell, "sink", { class = "bots-sink", tabindex = "-1", ["aria-label"] = bot.name, value = "" })
		end
		if S.drawn then
			local col = kit.el(shell, "main", "div", { class = "bots-main" })
			head(col, bot)
			if model.tab == "routines" then
				pages.routines(S, col, bot)
			elseif model.tab == "soul" then
				pages.character(S, col, bot)
			else
				chat.page(S, col, bot)
				composer.draw(S, col, bot)
			end
		end
		-- Popovers and dialogs only exist over a bot's screen: none can stay up over the terminals.
		if model.open and model.form and S.form then
			pages.dialog(S, shell)
		elseif model.open and S.picker and model.tab == "chat" then
			picker.draw(S, shell, bot)
		end
		if listed(model) or S.leaving then
			side(root, pressed)
		end
		if S.prefs then
			prefs.draw(S, root, { focusin = focused, focusout = unfocused, pointerdown = pressed, pointerup = pressed, click = pressed })
		end
	end)
end

-- Draws the model. When that removes the node holding focus, Tern gives the keys to the terminal behind: they come
-- back to where typing goes. A node that stays is left alone, for focus set anew from here does not hold.
local function render(ui: any)
	local held: string? = S.focus
	-- One of Tern's menus has the keys itself, and gives them back when it closes.
	local inside = (S.model.open or S.prefs) and not S.menu and not S.out and held ~= nil
	draw(ui)
	if inside and held and not view.has(held) then
		S.out = true
		grab(ui, resting())
	end
end

function S.redraw(ui: any)
	render(ui)
end

function S.grab(ui: any, key: string)
	grab(ui, key)
end

-- Typing goes on in the message field, after a press or Tab took focus from it.
function S.back_to_draft(ui: any)
	local key = chat.draft(S.model.sel)
	ui.after(0, function(u)
		S.out = true
		grab(u, key)
	end)
end

-- Takes the controller's model: local state that no longer fits is dropped, and focus follows a change of screen.
local function take(ui: any, model: any)
	local was = if S.model and S.model.ready then S.model else nil
	S.model = model
	if not model.ready then
		draw(ui)
		return
	end
	S.fixed = model.fixed or S.fixed
	if (model.open or model.prefs) and next(S.fixed) == nil then
		S.model = nil
		lost(ui)
		return
	end
	for key, value in S.fixed do
		model[key] = value
	end
	table.clear(S.tags)
	local names = {}
	for _, id in model.order do
		local tag = model.bots[id].tag
		if not model.bots[id].group then
			table.insert(names, model.bots[id].name)
		end
		if tag and not S.tags[tag] then
			S.tags[tag] = id
		end
	end
	-- Only when it changed: it draws faces.
	local cast = table.concat(names, "\n")
	if cast ~= S.cast then
		S.cast = cast
		parts.cast(names)
	end
	if history then
		history.show_steps(S, model.settings.steps)
	end
	if model.feed then
		history.take(S, model.feed)
	end
	shots.sync(S)
	local soul = model.soul
	local moved = was == nil or was.sel ~= model.sel or was.tab ~= model.tab or was.open ~= model.open
		-- A new question, while focus is on the empty message field.
		or (was.bots[model.sel].questions or 0) < (model.bots[model.sel].questions or 0) and S.focus == chat.draft(model.sel)
	if S.leaving and listed(model) then
		ui.cancel(S.leaving)
		S.leaving = nil
	elseif was and listed(was) and not listed(model) then
		S.leaving = ui.after(240, function(u)
			S.leaving = nil
			render(u)
		end)
	end
	if was == nil or was.soul.text ~= soul.text or was.sel ~= model.sel then
		S.soul_rev += 1
	end
	if soul.editing and (was == nil or not was.soul.editing) then
		S.source = soul.text or ""
		moved = true
	elseif not soul.editing then
		if was and was.soul.editing then
			moved = true
		end
		S.source = nil
	end
	if model.form and not (was and was.form) then
		S.form = pages.blank(model)
		S.picker = nil
		moved = true
	elseif not model.form then
		if was and was.form then
			moved = true
		end
		S.form = nil
	end
	if model.prefs and not S.prefs then
		S.prefs = { page = model.prefs.page, query = "", sure = nil }
		S.picker = nil
		moved = true
	elseif not model.prefs and S.prefs then
		S.prefs = nil
		moved = true
	end
	if not model.open or model.tab ~= "chat" or (was and was.sel ~= model.sel) then
		S.picker, S.cheer, S.context, S.tagging, S.untagged = nil, nil, nil, nil, nil
	end
	if not model.open or model.tab ~= "routines" or (was and was.sel ~= model.sel) then
		S.routine, S.sure = nil, nil
	end
	if not model.open and not S.prefs then
		S.focus, S.out, S.menu = nil, true, false
	end
	if model.open then
		S.drawn = true
		if S.idle then
			ui.cancel(S.idle)
			S.idle = nil
		end
	elseif S.drawn and not S.idle then
		S.idle = ui.after(IDLE_MS, function(u)
			S.idle = nil
			-- Not while the reader is up in the transcript: taking it down would lose the place.
			if history.log(S, S.model.sel).follow then
				S.drawn = false
				render(u)
			end
		end)
	end
	-- Drafts of bots that are gone go with them.
	for id in S.drafts do
		if not model.bots[id] then
			S.drafts[id] = nil
		end
	end
	for _, kept in { S.answers, S.picks } :: { any } do
		for id in table.clone(kept) do
			if not model.bots[string.match(id, "^[^\n]*") :: string] then
				kept[id] = nil
			end
		end
	end
	-- A message that could not be sent is not lost.
	local back = model.back
	if back and back.n > S.back then
		S.back = back.n
		if (S.drafts[back.id] or "") == "" then
			S.drafts[back.id] = back.text
		end
	end
	render(ui)
	if model.open then
		if model.tab == "chat" then
			chat.hold(S, ui)
		end
		history.work(S, ui)
	end
	if (model.open or S.prefs) and moved then
		if S.prefs then
			S.out = true -- focus is on another layer, if on any of ours
		end
		grab(ui, resting())
	end
end

local SCREEN = { "md", "history", "cards", "chat", "crew", "picker", "tagger", "composer", "pages" }
local to_load = { "shots", "tags", "parts" }
local screen = false -- SCREEN is loaded, or in `to_load`
local paged = false -- so is the settings' module
local late: { any } = {} -- models that came meanwhile: each may carry what no later one repeats
local busy = false

-- One step a turn: a module, or a model that waited.
local function load(ui: any)
	local name = table.remove(to_load, 1)
	if name then
		local module = require(name)
		if name == "shots" then shots = module
		elseif name == "parts" then parts = module
		elseif name == "history" then history = module
		elseif name == "chat" then chat = module
		elseif name == "picker" then picker = module
		elseif name == "tagger" then tagger = module
		elseif name == "composer" then composer = module
		elseif name == "pages" then pages = module
		elseif name == "prefs" then prefs = module end
	else
		take(ui, table.remove(late, 1))
	end
	busy = #to_load > 0 or #late > 0
	if busy then
		ui.after(0, load)
	end
end

local function receive(ui: any, model: any)
	if model.open and not screen then
		screen = true
		table.move(SCREEN, 1, #SCREEN, #to_load + 1, to_load)
	end
	if model.prefs and not paged then
		paged = true
		table.insert(to_load, "prefs")
	end
	if #to_load == 0 and not busy then
		take(ui, model)
		return
	end
	table.insert(late, model)
	if not busy then
		busy = true
		ui.after(0, load)
	end
end

return {
	mount = receive,
	update = receive,
	event = function(ui: any, ev: any)
		if not S.greeted then
			S.greeted = true
			S.send(ui, "hello", "")
		end
		view.event(ui, ev)
	end,
}
