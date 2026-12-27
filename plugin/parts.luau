--!strict
-- Small pieces every screen of the bot panel shares. Nothing here keeps state.
local kit = tern.kit
local shots = require("shots")
local tags = require("tags")

local parts = {}

-- The class names kit's helpers give a glyph and a caption inside this panel.
parts.LOOK = table.freeze({ icon = "bots-ico", caption = "bots-lbl", inline = false, seg = "bots-seg" })

-- Avatars take one of Tern's nine data hues (ompa.css `.h1`…`.h9`), picked by name. `looks` has what the bots of the
-- team got: two whose names pick the same are told apart by giving the later one the next that is free.
local HUES = 9
local looks: { [string]: { hue: number, seed: string } } = {}

local function own_hue(seed: string): number
	local h = 0
	for i = 1, #seed do
		h = (h * 31 + string.byte(seed, i)) % 9973
	end
	return h % HUES + 1
end

local function hue(name: string): number
	return if looks[name] then looks[name].hue else own_hue(name)
end

-- A bot's face, built from its name: a head, something on top, eyes and a mouth. ompa.css moves the parts by mood.
local HEADS = {
	'<rect x="5" y="9.5" width="22" height="17" rx="6.5"/>',
	'<rect x="5" y="9.5" width="22" height="17" rx="3.5"/>',
	'<path d="M9 9.5H23A4 4 0 0 1 27 13.5V18A8.5 8.5 0 0 1 18.5 26.5H13.5A8.5 8.5 0 0 1 5 18V13.5A4 4 0 0 1 9 9.5Z"/>',
}
local TOPS = {
	'<path d="M16 9.5V6"/><circle cx="16" cy="4.6" r="1.5"/>',
	'<path d="M10.5 9.5L8.5 5.5M21.5 9.5L23.5 5.5"/>',
	'<path d="M12 9.5V7A4 4 0 0 1 20 7V9.5"/>',
	'<path d="M20 9.5L22.5 5.5"/><circle cx="23.2" cy="4.4" r="1.4"/>',
}
local EYES = {
	'<circle cx="11.8" cy="17" r="2.1"/><circle cx="20.2" cy="17" r="2.1"/>',
	'<rect x="10.2" y="14.4" width="3" height="5.2" rx="1.5"/><rect x="18.8" y="14.4" width="3" height="5.2" rx="1.5"/>',
	'<rect x="9.4" y="15.4" width="5" height="3.2" rx="1.6"/><rect x="17.6" y="15.4" width="5" height="3.2" rx="1.6"/>',
}
local MOUTHS = { "M13.6 22.4Q16 24 18.4 22.4", "M14 22.8H18", "M14.6 22.2Q16.6 23.6 18.6 21.8" }

local function drawing(name: string): string
	local h = 7
	for i = 1, #name do
		h = (h * 33 + string.byte(name, i)) % 99991
	end
	local function pick(list: { string }): string
		local at = h % #list + 1
		h = h // #list + 17
		return list[at]
	end
	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">'
		.. '<g class="top">' .. pick(TOPS) .. '</g><g class="skull" fill="currentColor" fill-opacity="0.16">' .. pick(HEADS) .. "</g>"
		.. '<g class="look"><g class="eyes" fill="currentColor" stroke="none">' .. pick(EYES) .. "</g></g>"
		.. '<path class="mouth" d="' .. pick(MOUTHS) .. '"/></svg>'
end

local function face(name: string): string
	return drawing(if looks[name] then looks[name].seed else name)
end

-- Gives each of the team's bots, oldest first, a color and a face of its own as far as they go round.
function parts.cast(names: { string })
	table.clear(looks)
	local hues: { [number]: boolean }, faces: { [string]: boolean } = {}, {}
	for k, name in names do
		local h = own_hue(name)
		for _ = 1, if k <= HUES then HUES else 0 do
			if not hues[h] then
				break
			end
			h = h % HUES + 1
		end
		hues[h] = true
		local seed, tries = name, 0
		while faces[drawing(seed)] and tries < 20 do
			tries += 1
			seed = name .. tries
		end
		faces[drawing(seed)] = true
		looks[name] = { hue = h, seed = seed }
	end
end

function parts.glyph(parent: any, key: string, name: string, class: string?): any
	return kit.glyph(parent, key, name, class or "bots-ico")
end

-- The names of a group's members, for its avatar; nil for a bot.
function parts.faces(model: any, bot: any): { string }?
	if not bot.group then
		return nil
	end
	local out = {}
	for _, id in bot.members or {} do
		if model.bots[id] then
			table.insert(out, model.bots[id].name)
		end
	end
	return out
end

-- `size` is xs, sm, md, lg or xl; `group` a group's members (parts.faces): two of their faces stand for it. `status` (warning, pending, success) adds the dot and, with `working`, sets the mood.
function parts.avatar(parent: any, key: string, name: string, size: string, group: { string }?, status: string?, working: boolean?): any
	local mood = if working or status == "pending" then " work" elseif status == "warning" then " wait" elseif status then " idle" else ""
	local av = kit.el(parent, key, "span", {
		class = "bots-av " .. size .. (if group then " group" else " h" .. hue(name)) .. mood,
		["aria-hidden"] = "true",
	})
	if group and #group > 1 then
		for k = 1, 2 do
			kit.el(av, "f" .. k, "span", { class = "bots-face f" .. k .. " h" .. hue(group[k]), svg = face(group[k]) })
		end
	elseif group then
		parts.glyph(av, "i", "users")
	else
		kit.el(av, "f", "span", { class = "bots-face", svg = face(name) })
	end
	if status then
		kit.el(av, "dot", "span", { class = "bots-dot " .. status })
	end
	return av
end

-- A text button in Tern's own button look. `variant` is Tern's: "" (plain), "quiet", "accent", with "sm" for a
-- small one; `keys` are keycaps shown after the label.
function parts.button(parent: any, key: string, label: string, variant: string, click: (ui: any) -> (), icon: string?, keys: { string }?): any
	local b = kit.button(parent, key, { class = "btn bots-btn " .. variant, on = { click = click } }, icon, label, parts.LOOK)
	if keys then
		kit.kbds(b, "k", keys)
	end
	return b
end

-- An icon-only button. Tern shows a button's `title` as its tooltip, so a tooltip of our own would be a second one.
function parts.icon_button(parent: any, key: string, icon: string, label: string, click: (ui: any) -> (), keys: { string }?, class: string?): any
	local b = kit.button(parent, key, {
		class = class or "bots-ib",
		["aria-label"] = label,
		title = if keys then label .. "  " .. table.concat(keys) else label,
		on = { click = click },
	}, icon, nil, parts.LOOK)
	return b
end

-- A bot's name in its own color.
function parts.who(parent: any, key: string, name: string): any
	return kit.el(parent, key, "span", { class = "bots-who-n h" .. hue(name), text = name })
end

-- Tern's badge. `tone` is warning or accent.
function parts.badge(parent: any, key: string, text: string, tone: string, dot: boolean?): any
	local b = kit.el(parent, key, "span", { class = "badge bots-badge " .. tone })
	if dot then
		kit.el(b, "d", "span", { class = "bots-badge-dot", ["aria-hidden"] = "true" })
	end
	kit.el(b, "t", "span", { text = text })
	return b
end

-- "1 helper", "2 helpers".
function parts.count(n: number, what: string): string
	return n .. " " .. what .. (if n == 1 then "" else "s")
end

-- How many Tern tabs a bot is running; its other workers are helpers inside it.
function parts.windows(bot: any): number
	local n = 0
	for _, w in bot.workers do
		n += if w.pane then 1 else 0
	end
	return n
end

-- Whether something of this bot's waits for you: a step to allow or a question.
function parts.needs_you(bot: any): boolean
	return bot.asking or (bot.questions or 0) > 0
end

-- The two ways a bot can get work done, as cards. With `current` they are a choice already made; without, a first
-- choice with one suggested.
function parts.modes(S: any, parent: any, key: string, current: string?)
	local box = kit.el(parent, key, "div", { class = "bots-modes", role = if current then "radiogroup" else "group", ["aria-label"] = "How it works" })
	for _, mode in S.model.modes do
		local id = mode.id
		local on = current == id
		local card = kit.button(box, id, {
			class = if on then "bots-mode on" else "bots-mode",
			role = if current then "radio" else nil,
			["aria-checked"] = if not current then nil elseif on then "true" else "false",
			on = { click = function(ui)
				if not on then
					S.send(ui, "mode", id)
				end
			end },
		})
		parts.glyph(card, "i", mode.icon)
		local txt = kit.el(card, "txt", "span", { class = "bots-mode-txt" })
		local top = kit.el(txt, "top", "span", { class = "bots-mode-top" })
		kit.el(top, "t", "span", { class = "bots-mode-t", text = mode.label })
		if on then
			parts.glyph(top, "on", "check", "bots-ico bots-mode-check")
		elseif not current and id == "tabs" then
			parts.badge(top, "best", "Suggested", "accent")
		end
		kit.el(txt, "d", "span", { class = "bots-mode-d", text = mode.detail })
	end
end

-- A picture's preview. Panels may not load files, but a drawing may carry its own data. `image` has w, h and thumb.
function parts.thumb(parent: any, key: string, image: any, tall: number): any
	local wide = math.clamp(math.floor(tall * image.w / image.h + 0.5), tall // 2, tall * 2)
	return kit.el(parent, key, "span", { class = "bots-thumb", role = "img", ["aria-label"] = image.name,
		svg = string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d"><image href="data:image/jpeg;base64,%s" width="%d" height="%d" preserveAspectRatio="xMidYMid slice"/></svg>',
			wide, tall, wide, tall, image.thumb, wide, tall) })
end

-- omp's name for a picture: its icon and number.
function parts.image_name(parent: any, key: any, n: number): any
	local box = kit.el(parent, key, "span", { class = "bots-img-n" })
	parts.glyph(box, "i", "image")
	kit.el(box, "n", "span", { text = "#" .. n })
	return box
end

-- Whether something in a message is a tag: a bot's, a group's, or everyone and you.
function parts.known(S: any): (string) -> boolean
	return function(name)
		return S.tags[name] ~= nil or tags.EVERYONE[name] == true or tags.USER[name] == true
	end
end

-- A bot called in text: its face and name in its own color. A click opens its chat.
function parts.tag(S: any, parent: any, key: any, name: string): any
	local id = S.tags[name]
	local bot = if id then S.model.bots[id] else nil
	if not bot then
		return kit.el(parent, key, "span", { class = "bots-tag", text = "@" .. name })
	end
	local chip = kit.el(parent, key, "span", { class = "bots-tag link" .. (if bot.group then "" else " h" .. hue(bot.name)), title = "Open " .. bot.name,
		on = { click = function(ui)
			S.send(ui, "open", id)
		end } })
	if not bot.group then
		kit.el(chip, "f", "span", { class = "bots-face", svg = face(bot.name), ["aria-hidden"] = "true" })
	end
	kit.el(chip, "n", "span", { text = bot.name })
	return chip
end

-- What the user wrote: its picture markers as omp's chips, its tags as the bots'.
function parts.sent_text(S: any, parent: any, key: string, class: string, m: any)
	local count = #(m.images or {})
	if count == 0 and not string.find(m.text, "@", 1, true) then
		kit.el(parent, key, "div", { class = class, text = m.text })
		return
	end
	local box = kit.el(parent, key .. "-i", "div", { class = class })
	local k = 0
	local function piece(text: string)
		tags.split(text, parts.known(S), function(plain)
			k += 1
			kit.el(box, k, "span", { text = plain })
		end, function(name)
			k += 1
			parts.tag(S, box, k, name)
		end)
	end
	if count == 0 then
		piece(m.text)
		return
	end
	shots.split(m.text, count, piece, function(n)
		k += 1
		parts.image_name(box, k, n)
	end)
end

-- omp's thinking starburst: a strip of ten glyphs, one shown at a time.
function parts.spinner(parent: any, key: string, label: string?): any
	local box = kit.el(parent, key, "span", { class = "bots-spin", role = "status", ["aria-label"] = label })
	kit.el(box, "strip", "span", { class = "bots-spin-strip", ["aria-hidden"] = "true", text = "·\n✢\n✳\n✶\n✻\n✽\n✻\n✶\n✳\n✢" })
	return box
end

-- omp's thinking glyph: a ring that fills by level and catches fire at max. The drawing never changes, only the
-- level class does, so the arc sweeps and the fire fades in.
local EFFORT = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16">'
	.. '<defs><linearGradient id="bots-fire" gradientUnits="userSpaceOnUse" x1="8" y1="14" x2="8" y2="-2"><stop class="lo" offset="0"/><stop class="hi" offset="1"/></linearGradient></defs>'
	.. '<path class="crown" fill="url(#bots-fire)" d="M2.8 7.27C1.4 5.4 2 3 3.3 1.3C4.1 .3 4.4-.9 4.1-2.4C6.2-1.2 7.3.4 7.3 1.8C8.2 1.1 8.8.1 8.9-1C10.8.3 11.7 1.9 11.6 3.2C12.2 2.9 12.7 2.4 13.1 1.8C14.2 3.4 14.3 5.4 13.2 7.27A5.25 5.25 0 0 0 2.8 7.27Z"/>'
	.. '<circle class="track" cx="8" cy="8" r="5.5"/><circle class="arc" cx="8" cy="8" r="5.5" transform="rotate(-90 8 8)"/>'
	.. '<circle class="blaze" cx="8" cy="8" r="5.5" stroke="url(#bots-fire)"/>'
	.. '<path class="ember" d="M8 11.2C6.6 11.2 5.9 10.1 6.2 8.9C6.4 9.4 6.8 9.6 7.2 9.6C7 8.3 7.6 7.1 8.9 6.5C8.7 7.7 10.1 8.4 9.9 9.8C9.8 10.6 9 11.2 8 11.2Z"/></svg>'

function parts.effort(parent: any, key: string, level: string, class: string?): any
	return kit.el(parent, key, "span", {
		class = "bots-eff lv-" .. level .. (if class then " " .. class else ""), ["aria-hidden"] = "true", svg = EFFORT,
	})
end

function parts.find(list: { any }, id: string): any
	for _, item in list do
		if item.id == id then
			return item
		end
	end
	return nil
end

-- Tern's menu, for options of which one may have the id "" (omp's default): to Tern that is a menu dismissed.
local NONE = "none"

function parts.select(parent: any, key: string, props: any, options: { any }, value: string, pick: (ui: any, id: string) -> ()): any
	local list = {}
	for k, o in options do
		list[k] = if o.id == "" then { id = NONE, label = o.label, icon = o.icon } else o
	end
	return kit.select(parent, key, props, list, if value == "" then NONE else value, function(ui, id)
		pick(ui, if id == NONE then "" else id)
	end)
end

function parts.effort_label(model: any, id: string): string
	local e = parts.find(model.efforts, id)
	return if e then e.label else id
end

-- The muted line under a bot's name: what it does and the model its next message uses.
function parts.meta(model: any, bot: any): string
	if bot.group then
		local names = parts.faces(model, bot) :: { string }
		return if #names == 0 then "No members" else table.concat(names, ", ")
	end
	return bot.role .. " · " .. bot.model_short .. (if bot.where then " · " .. bot.where else "")
end

local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }

-- A day's number, counted from a fixed one: bundles have no `os` to ask. Years start in March, so leap days end them.
local function number_of(day: string): number
	local y, m, d = string.match(day, "^(%d+)-(%d+)-(%d+)$")
	local year, month = tonumber(y) :: number, tonumber(m) :: number
	if month < 3 then
		year -= 1
		month += 12
	end
	return 365 * year + year // 4 - year // 100 + year // 400 + (153 * (month - 3) + 2) // 5 + tonumber(d) :: number
end

-- How the day `day` ("2026-12-25", nil for a sample's) reads on `today`.
function parts.day(today: string, day: string?): string
	if not day or day == today then
		return "Today"
	end
	if number_of(today) - number_of(day) == 1 then
		return "Yesterday"
	end
	local y, m, d = string.match(day, "^(%d+)-(%d+)-(%d+)$")
	local text = tonumber(d) .. " " .. MONTHS[tonumber(m) :: number]
	return if y == string.sub(today, 1, 4) then text else text .. " " .. y
end

return parts
