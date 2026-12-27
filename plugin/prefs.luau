--!strict
-- The settings, drawn with the classes of Tern's own settings pages (`.pf`), as omp's /settings is. The controller
-- holds the values (settings.luau); the page, the search and a delete waiting to be confirmed live here.
local kit = tern.kit
local parts = require("parts")

local prefs = {}

prefs.ROOT = "prefs"
prefs.SEARCH = "prefs/card/nav/find/q"

local MOST_OPTIONS = 60 -- Tern's menus take 64 rows
-- One table for good: another one, though equal, presents the settings anew, and focus goes to the terminal.
local LAYER = table.freeze({ tier = "modal", trap = "stage" })

-- The logo, as in icons/mark.svg: panels can't read files.
local MARK = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><g fill="#16C59A"><circle cx="256" cy="56" r="40"/><path d="M236 64h40v80h-40z"/>'
	.. '<path d="M164 120h184q148 0 148 148v56q0 148-148 148H164Q16 472 16 324v-56q0-148 148-148Z"/></g>'
	.. '<path fill="#08292E" d="M164 160h184q108 0 108 108v56q0 108-108 108H164Q56 432 56 324v-56q0-108 108-108Z"/>'
	.. '<g fill="none" stroke="#71FFCD" stroke-linecap="round" stroke-linejoin="round"><path stroke-width="40" d="m136 208 72 48-72 48m152 0h80"/>'
	.. '<path stroke-width="30" d="M214 352q42 46 84 0"/></g></svg>'

local function label_of(list: { any }, id: any): string
	for _, item in list do
		if item.id == id then
			return item.label
		end
	end
	return tostring(id)
end

local function sends(S: any, name: string, value: string): (ui: any) -> ()
	return function(ui)
		S.send(ui, name, value)
	end
end

-- The pages. A row with `key` is a setting; its control follows from `options`, `range` or its value's type.
local function pages(S: any): { any }
	local model = S.model
	local catalog = { { id = "", label = "omp's default" } }
	for k = 1, math.min(#model.models, MOST_OPTIONS) do
		local m = model.models[k]
		table.insert(catalog, { id = m.id, label = m.label, icon = m.icon })
	end
	local efforts = { { id = "", label = "omp's default" } }
	table.move(model.efforts, 1, #model.efforts, 2, efforts)
	local access = {}
	for _, a in model.access do
		table.insert(access, { id = a, label = a })
	end

	local grown = model.prefs.grow
	local learned: { any }, changes: { any } = {}, {}
	for _, l in grown.learned do
		table.insert(learned, { id = l.kind .. "-" .. l.name, label = l.about, hint = (if l.kind == "tool" then "Tool" else "Skill") .. (if l.by and l.by ~= "" then " · from " .. l.by else ""),
			button = { label = "Forget", click = sends(S, "forget", l.kind .. "/" .. l.name) } })
	end
	if #learned == 0 then
		table.insert(learned, { id = "none", label = "Nothing yet", hint = "After a tricky job, or when you correct a bot, it notes what would have helped. All bots share it.", text = true })
	end
	for _, c in grown.changes do
		table.insert(changes, { id = c.id, label = c.title, hint = c.date, off = grown.busy, button = { label = "Undo", click = sends(S, "change_undo", c.id) } })
	end
	if #changes == 0 then
		table.insert(changes, { id = "none", text = true, label = if grown.linked then "Linked from a folder" else "ompa is as it was released",
			hint = if grown.linked then "This ompa runs from your own checkout, so git there keeps its changes." else "Ask any bot for a change, such as “make the bot list wider” or “add a button that…”. You see it before it is installed." })
	else
		local sure = S.prefs.sure == "original"
		table.insert(changes, { id = "original", label = "Back to the original", hint = "Takes all of them out.", off = grown.busy,
			button = { label = if sure then "Yes, take them out" else "Restore", tone = if sure then "danger" else "", click = function(ui)
				if S.prefs.sure == "original" then
					S.prefs.sure = nil
					S.send(ui, "change_reset", "")
				else
					S.prefs.sure = "original"
					S.redraw(ui)
				end
			end } })
	end

	local team: { any } = {}
	local bots = 0
	for _, bot in model.bots do
		bots += if bot.group then 0 else 1
	end
	local alone = bots == 1
	for _, id in model.order do
		local bot = model.bots[id]
		if bot.live then
			local sure = S.prefs.sure
			local function confirm(what: string, label: string, act: string): any
				return { label = if sure == what .. id then "Yes, " .. string.lower(label) else label, tone = if sure == what .. id then "danger" else "",
					click = function(ui)
						if S.prefs.sure == what .. id then
							S.prefs.sure = nil
							S.send(ui, act, id)
						else
							S.prefs.sure = what .. id
							S.redraw(ui)
						end
					end }
			end
			if bot.group then
				table.insert(team, { id = id, title = bot.name, rows = {
					{ id = "clear", label = "Clear chat", hint = "Empties the group's chat. What its members remember of it stays.", button = confirm("clear", "Clear chat", "clear") },
					{ id = "delete", label = "Delete group", hint = "Its members stay on your team.", button = confirm("delete", "Delete group", "delete") },
				} })
				continue
			end
			local space = model.prefs.spaces[id]
			local rows: { any } = {
				{ id = "place", label = "Where it works", hint = if bot.place == "mac" then parts.find(model.places, "mac").detail .. "."
					else (space.label or "Made with its first command") .. (if space.kit then " · " .. space.kit else ""), options = model.places, value = bot.place,
					pick = function(ui, value)
						S.send(ui, "place", id .. "\n" .. value)
					end },
			}
			for k, f in if bot.place == "mac" then {} else space.folders do
				table.insert(rows, { id = "folder" .. k, label = f.path, hint = if f.write then "Open to it, to change too" else "Open to it, to read only",
					button = { label = "Close", click = sends(S, "folder_close", id .. "\n" .. f.path) } })
			end
			if bot.place ~= "mac" and space.label then
				table.insert(rows, { id = "files", label = "Its files", hint = "What it has in its space.", button = { label = "Open folder", click = sends(S, "space_files", id) } })
			end
			table.move({
				{ id = "access", label = "Permissions", hint = "What " .. bot.name .. " may do without asking you.", options = access, value = bot.access,
					pick = function(ui, value)
						S.send(ui, "access", id .. "\n" .. value)
					end },
				{ id = "clear", label = "Clear chat", hint = "Starts over with an empty memory. Its character stays.", button = confirm("clear", "Clear chat", "clear") },
				{ id = "delete", label = "Delete bot", hint = if alone then "Your only bot. Add another before you delete it." else "Removes its chat, its memory and its character for good. The files in its space go to the Trash.",
					button = confirm("delete", "Delete bot", "delete"), off = alone },
			}, 1, 3, #rows + 1, rows)
			table.insert(team, { id = id, title = bot.name, rows = rows })
		end
	end

	return {
		{ id = "chat", label = "Chat", icon = "message", lead = "How the team and its chats behave.", sections = {
			{ id = "window", title = "Window", rows = {
				{ key = "start", label = "Show the team at startup", hint = "Opens the bot list with every new Tern window." },
				{ key = "motion", label = "Animations", hint = "Moving faces, slides and glows. Off keeps everything still." },
			} },
			{ id = "phone", title = "Phone", rows = {
				{ key = "phone", label = "Show bots in Tern's phone app", hint = "Keeps a chat for each bot in a session named ompa. On this Mac, opening one brings you here." },
			} },
			{ id = "messages", title = "Messages", rows = {
				{ key = "enter", label = "Enter allows a waiting step", hint = "With an empty message field, Enter approves what the bot asks for. Off means approving takes a click." },
				{ key = "steps", label = "Steps shown", hint = "A long run of steps folds to its last few.", range = { 1, 12 } },
			} },
			{ id = "browsing", title = "Browsing", rows = (function()
				local bi = model.prefs.browsers
				local bnames, cnames = {}, {}
				for _, b in (bi and bi.browsers) or {} do
					table.insert(bnames, b.name)
				end
				for _, c in (bi and bi.clis) or {} do
					table.insert(cnames, c.name .. " (" .. c.drives .. ")")
				end
				local rec = bi and bi.recommendation
				local rec_label = if rec and rec.cli and rec.cli ~= "" then "Recommended for " .. (bi.platform or "this machine") .. ": " .. rec.cli else "Recommendation"
				local rec_hint = if rec and rec.reason then rec.reason .. (if rec.install and rec.install ~= "" then " Install: " .. rec.install else "") else "Click Rescan to check installed browsers and CLIs."
				return {
					{
						key = "browser",
						label = "Browser CLI",
						hint = if bi and bi.active_label then "Active in Auto: " .. bi.active_label .. ". Bots in container-only mode always browse inside their container."
							else "Which browser CLI bots use on this machine. Bots never reuse your personal sign-ins.",
						options = {
							{ id = "auto", label = "Auto (best available)" },
							{ id = "agent-browser", label = "agent-browser" },
							{ id = "ardia", label = "Ardia (if installed)" },
							{ id = "playwright", label = "Playwright CLI" },
							{ id = "container", label = "Container Chromium only" },
						},
					},
					{
						id = "browsers_found",
						label = "Installed browsers",
						hint = if #bnames > 0 then table.concat(bnames, ", ") else "None detected yet",
						button = { label = "Rescan", click = sends(S, "rescan_browsers", "") },
					},
					{
						id = "clis_found",
						label = "Available browser CLIs",
						hint = if #cnames > 0 then table.concat(cnames, " · ") else "None installed on host (container Chromium used if available)",
						text = true,
					},
					{
						id = "browser_rec",
						label = rec_label,
						hint = rec_hint,
						text = true,
					},
				}
			end)() },
		} },
		{ id = "tell", label = "Notifications", icon = "bell", lead = "macOS notifications, only while Tern is in the background.", sections = {
			{ id = "when", title = "Notify me when", rows = {
				{ key = "tell_needs", label = "A bot needs me", hint = "It waits for an approval or an answer." },
				{ key = "tell_done", label = "A bot is done", hint = "It finished its turn and has nothing to ask." },
				{ key = "tell_routine", label = "A routine ran", hint = "With its result." },
			} },
			{ id = "how", title = "Sound", rows = {
				{ key = "tell_sound", label = "Play a sound" },
			} },
		} },
		{ id = "bots", label = "New bots", icon = "plus", lead = "What the New bot dialog starts with. Bots you already have stay as they are.", sections = {
			{ id = "brain", title = "Model", rows = {
				{ key = "bot_model", label = "Model", options = catalog },
				{ key = "bot_effort", label = "Thinking", hint = "Higher is slower and more careful.", options = model.efforts },
			} },
			{ id = "work", title = "Work", rows = {
				{ key = "bot_access", label = "Permissions", hint = "What they do without asking. In a space of its own a bot is free, and only what leaves it asks.", options = access },
				{ key = "bot_place", label = "Where it works", hint = parts.find(model.places, model.settings.bot_place).detail .. ".", options = model.places },
				{ key = "bot_setup", label = "Sets up its own space", hint = "A new bot installs what its job needs and says hello. Takes one turn of its model." },
				{ key = "bot_mode", label = "Bigger work", hint = parts.find(model.modes, model.settings.bot_mode).detail .. ".", options = model.modes },
			} },
		} },
		{ id = "workers", label = "Workers", icon = "terminal", lead = "The agents your bots start in Tern tabs.", sections = {
			{ id = "count", title = "How many", rows = {
				{ key = "most", label = "Most at once", hint = "For each bot. Every worker is an omp session of its own, at a few hundred MB.", range = { 1, 12 } },
				{ key = "reuse", label = "Reuse open sessions", hint = "A bot must consider an idle agent already in the right folder before it opens a tab." },
			} },
			{ id = "brain", title = "Model", rows = {
				{ key = "worker_model", label = "Model", hint = "A cheaper model here saves the most.", options = catalog },
				{ key = "worker_effort", label = "Thinking", options = efforts },
			} },
		} },
		{ id = "talk", label = "Teamwork", icon = "repeat", lead = "What your bots do with each other.", sections = {
			{ id = "talk", title = "Between bots", rows = {
				{ key = "talk", label = "Bots may message each other", hint = "One bot asks another for its part, and groups work. The exchange shows as a folded line in both chats." },
				{ key = "hops", label = "Messages in a row", hint = "So often bots may go back and forth before you have to say something. Each one costs a turn of its model.", range = { 1, 30 } },
			} },
		} },
		{ id = "grow", label = "Growing", icon = "sparkle", lead = "How your bots get better with use, and what they made of ompa for you. All of it survives updates.", sections = {
			{ id = "how", title = "What they may do", rows = {
				{ key = "learn", label = "Learn from work", hint = "Skills are notes on how you like things done; tools are small scripts they wrote.",
					options = { { id = "auto", label = "By themselves" }, { id = "ask", label = "Ask me first" }, { id = "off", label = "Off" } } },
				{ key = "evolve", label = "Offer changes to ompa", hint = "When you ask for one. You always see and approve it, and it is taken back if ompa doesn't start with it." },
			} },
			{ id = "learned", title = "Learned", rows = learned },
			{ id = "changes", title = "Your changes to ompa", rows = changes },
		} },
		{ id = "team", label = "Your bots", icon = "users", lead = "Where each works, what it may do, and clean-up.", sections = team },
		{ id = "about", label = "About", icon = "info", lead = "ompa " .. model.prefs.version .. ", a team of bots for Tern that runs on omp.", sections = {
			{ id = "plugin", title = "Plugin", rows = {
				{ id = "update", label = "Update", hint = "Copies the command that installs the newest version.", button = { label = "Copy command", click = sends(S, "update", "") } },
				{ id = "site", label = "Website and help", hint = "ompa.dev", button = { label = "Open", click = sends(S, "site", "") } },
			} },
			{ id = "data", title = "Data", rows = {
				{ id = "folder", label = "Chats and characters", hint = model.prefs.data, button = { label = "Open folder", click = sends(S, "folder", "") } },
				{ id = "reset", label = "Restore default settings", hint = "Your bots and chats stay.", button = { label = "Restore", click = sends(S, "reset", "") } },
			} },
		} },
	}
end

-- Drawing -----------------------------------------------------------------------------------------------------------

local function button(parent: any, key: string, label: string, class: string, off: boolean?, click: (ui: any) -> ())
	local b = kit.button(parent, key, { class = "btn sm " .. class, disabled = off, on = { click = click } })
	kit.el(b, "t", "span", { text = label })
end

local function row(S: any, parent: any, key: string, r: any)
	local model = S.model
	local value: any = r.value
	local changed = false
	if r.key then
		value = model.settings[r.key]
		changed = value ~= model.prefs.defaults[r.key]
	end
	local function set(ui: any, to: any)
		if r.pick then
			r.pick(ui, to)
		else
			S.send(ui, "set", r.key .. "\n" .. tostring(to))
		end
	end
	local box = kit.el(parent, key, "div", { class = "pf-row" .. (if changed then " changed" else "") .. (if r.off then " off" else "") })
	if changed then
		kit.el(box, "dot", "span", { class = "pf-dot", ["aria-hidden"] = "true" })
	end
	local text = kit.el(box, "lbl", "div", { class = "pf-lbl" })
	kit.el(text, "t", "div", { class = "t", text = r.label })
	if r.hint then
		kit.el(text, "h", "div", { class = "h", text = r.hint })
	end
	local ctl = kit.el(box, "ctl", "div", { class = "pf-ctl" })
	if changed then
		button(ctl, "reset", "Reset", "quiet pf-reset", nil, sends(S, "reset", r.key))
	end
	if r.text then
		return
	elseif r.button then
		button(ctl, "act", r.button.label, r.button.tone or "", r.off, r.button.click)
	elseif r.options then
		local options = r.options
		if not parts.find(options, value) then
			-- A model omp no longer lists.
			options = table.clone(options)
			table.insert(options, { id = value, label = label_of(model.models, value) })
		end
		parts.select(ctl, "pick", S.menu_props("btn sm ompa-pick", r.label), options, value, set)
	elseif r.range then
		local step = kit.el(ctl, "step", "div", { class = "pf-step", role = "group", ["aria-label"] = r.label })
		local less = kit.button(step, "less", { ["aria-label"] = "Less", disabled = value <= r.range[1], on = { click = function(ui)
			set(ui, value - 1)
		end } })
		parts.glyph(less, "i", "minus", "ico")
		kit.el(step, "v", "span", { class = "v", text = tostring(value) })
		local more = kit.button(step, "more", { ["aria-label"] = "More", disabled = value >= r.range[2], on = { click = function(ui)
			set(ui, value + 1)
		end } })
		parts.glyph(more, "i", "plus", "ico")
	else
		local switch = kit.button(ctl, "sw", { class = if value then "pf-sw on" else "pf-sw", role = "switch", ["aria-label"] = r.label,
			["aria-checked"] = if value then "true" else "false", on = { click = function(ui)
				set(ui, not value)
			end } })
		kit.el(switch, "k", "i", { class = "knob" })
	end
end

local function section(S: any, doc: any, key: string, title: string, rows: { any })
	local sec = kit.el(doc, key, "section", { class = "pf-sec" })
	kit.el(sec, "t", "h2", { class = "pf-sec-t", text = title })
	local box = kit.el(sec, "rows", "div", { class = "pf-rows" })
	for _, r in rows do
		row(S, box, "r-" .. (r.key or r.id), r)
	end
end

-- The rows whose words match the search, under their page's name.
local function found(S: any, doc: any, all: { any }, query: string)
	local any = false
	for _, page in all do
		local rows = {}
		for _, sec in page.sections do
			for _, r in sec.rows do
				-- A bot's rows are alike but for its name, so they show only on their own page.
				if r.key and string.find(string.lower(r.label .. " " .. (r.hint or "") .. " " .. sec.title .. " " .. page.label), query, 1, true) then
					table.insert(rows, r)
				end
			end
		end
		if #rows > 0 then
			any = true
			section(S, doc, "f-" .. page.id, page.label, rows)
		end
	end
	if not any then
		local none = kit.el(doc, "none", "div", { class = "pf-none", role = "status" })
		kit.el(none, "t", "div", { class = "t", text = "No settings match “" .. S.prefs.query .. "”" })
	end
end

function prefs.draw(S: any, root: any, handlers: any)
	local model = S.model
	local p = S.prefs
	local function close(ui)
		S.send(ui, "settled", "")
	end
	local on = table.clone(handlers)
	on.dismiss = close
	on.click = function(ui, ev)
		if ev.target == prefs.ROOT then
			close(ui)
		else
			handlers.click(ui)
		end
	end
	local scrim = kit.el(root, prefs.ROOT, "div", {
		class = if model.settings.motion then "ompa-prefs" else "ompa-prefs still", tabindex = "-1",
		layer = LAYER, on = on,
	})
	kit.style(scrim, parts.LOOK)
	local card = kit.el(scrim, "card", "div", { class = "pf on sheet wide", role = "dialog", ["aria-label"] = "ompa settings" })

	local all = pages(S)
	local current = parts.find(all, p.page) or all[1]
	local query = string.lower(string.match(p.query, "^%s*(.-)%s*$") or "")

	local nav = kit.el(card, "nav", "nav", { class = "pf-nav" })
	local brand = kit.el(nav, "brand", "div", { class = "pf-brand" })
	kit.el(brand, "mark", "span", { class = "ompa-mark", ["aria-hidden"] = "true", svg = MARK })
	kit.el(brand, "t", "span", { class = "pf-brand-t", text = "ompa settings" })
	local find = kit.el(nav, "find", "div", { class = "pf-search" })
	parts.glyph(find, "i", "search", "ico")
	kit.field(find, "q", { type = "search", placeholder = "Search settings", value = p.query, ["aria-label"] = "Search settings",
		on = { input = function(ui, ev)
			p.query, p.sure = ev.value, nil
			S.redraw(ui)
		end } })
	local items = kit.el(kit.el(nav, "groups", "div", { class = "pf-groups" }), "items", "div", { class = "pf-items" })
	for _, page in all do
		local id = page.id
		local n = 0
		for _, sec in page.sections do
			for _, r in sec.rows do
				n += if r.key and model.settings[r.key] ~= model.prefs.defaults[r.key] then 1 else 0
			end
		end
		local here = query == "" and page == current
		local item = kit.button(items, id, { class = if here then "nav-row on" else "nav-row", ["aria-current"] = here,
			on = { click = function(ui)
				p.page, p.query, p.sure = id, "", nil
				S.view.field(ui, prefs.SEARCH, "")
				S.redraw(ui)
			end } })
		parts.glyph(item, "i", page.icon, "ico")
		kit.el(item, "t", "span", { class = "pf-txt", text = page.label })
		if n > 0 then
			kit.el(item, "n", "span", { class = "meta", text = tostring(n), ["aria-label"] = n .. " changed" })
		end
	end

	local shut = kit.button(card, "close", { class = "icon-btn pf-close", ["aria-label"] = "Close settings", title = "Close  esc", on = { click = close } })
	parts.glyph(shut, "i", "x", "ico")

	-- Another scroller for each page, so each starts at its top.
	local view = kit.el(card, if query == "" then "p-" .. current.id else "found", "div", { class = "pf-scroll" })
	local doc = kit.el(view, "doc", "div", { class = "pf-doc" })
	local head = kit.el(doc, "head", "header", { class = "pf-head" })
	kit.el(head, "t", "h1", { class = "pf-title", text = if query == "" then current.label else "Results" })
	if query ~= "" then
		found(S, doc, all, query)
		return
	end
	kit.el(head, "lead", "p", { class = "pf-lead", text = current.lead })
	for _, sec in current.sections do
		section(S, doc, "s-" .. sec.id, sec.title, sec.rows)
	end
end

return prefs
