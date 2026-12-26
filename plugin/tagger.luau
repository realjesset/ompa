--!strict
-- The menu that `@` opens over the composer, as omp's does: whom you can bring in, narrowed as you type. The keys stay
-- in the message field; this only watches what is typed there.
local kit = tern.kit
local parts = require("parts")
local tags = require("tags")
local chat = require("chat")

local tagger = {}

local MOST = 8
local NEW = "+"

type Row = { id: string, tag: string, name: string, about: string, names: { string }?, status: string? }

local function everyone(S: any): { Row }
	local model = S.model
	local here = model.bots[model.sel]
	local out: { Row } = {}
	local function add(id: string)
		local b = model.bots[id]
		if b and b.tag then
			table.insert(out, { id = id, tag = b.tag, name = b.name, about = if b.group then "Group" else b.role, names = parts.faces(model, b), status = b.status })
		end
	end
	if here.group then
		for _, id in here.members do
			add(id)
		end
		if #here.members > 1 then
			table.insert(out, { id = "everyone", tag = "everyone", name = "Everyone", about = "All " .. #here.members .. " bots, at once" })
		end
	else
		for _, id in model.order do
			if id ~= model.sel then
				add(id)
			end
		end
	end
	return out
end

-- What the menu lists for what is typed: tags that start with it first.
local function rows(S: any): { Row }
	local q = S.tagging.query
	local all = everyone(S)
	if #all == 0 then
		return if q == "" then { { id = NEW, tag = "", name = "New bot…", about = "There is no other bot yet" } } else {}
	end
	local out: { Row } = {}
	for rank = 1, 2 do
		for _, r in all do
			local at = if q == "" then 1 else string.find(r.tag, q, 1, true)
			if at and (if at == 1 then 1 else 2) == rank and #out < MOST then
				table.insert(out, r)
			end
		end
	end
	return out
end

local function place(shown: { Row }, id: string?): number
	for k, r in shown do
		if r.id == id then
			return k
		end
	end
	return 1
end

function tagger.close(S: any)
	if S.tagging then
		S.untagged = S.tagging.at -- not again for this `@`
		S.tagging = nil
	end
end

-- Follows the draft. Returns whether the menu has to be drawn again.
function tagger.track(S: any, text: string, caret: number?): boolean
	local was = S.tagging
	local at, query = tags.typing(text, caret or #text)
	if not at then
		S.tagging, S.untagged = nil, nil
	elseif at ~= S.untagged then
		S.tagging = { at = at, query = query, sel = if was then was.sel else nil }
		local shown = rows(S)
		if #shown == 0 then
			S.tagging = nil
		else
			S.tagging.sel = shown[if was and was.query == query then place(shown, was.sel) else 1].id
		end
	end
	return was ~= nil or S.tagging ~= nil
end

function tagger.step(S: any, by: number)
	local shown = rows(S)
	S.tagging.sel = shown[(place(shown, S.tagging.sel) - 1 + by) % #shown + 1].id
end

-- Whether Enter is for the menu: not when the tag is typed out already.
function tagger.takes_enter(S: any): boolean
	if not S.tagging then
		return false
	end
	local shown = rows(S)
	return shown[place(shown, S.tagging.sel)].tag ~= S.tagging.query
end

-- Puts the chosen tag into the draft, in place of what was typed.
function tagger.pick(S: any, ui: any, id: string?)
	local t = S.tagging
	local shown = rows(S)
	local r = shown[place(shown, id or t.sel)]
	local sel = S.model.sel
	local draft: string = S.drafts[sel] or ""
	S.tagging = nil
	if r.id == NEW then
		S.send(ui, "new", "")
		return
	end
	local before, after = string.sub(draft, 1, t.at - 1), string.sub(draft, t.at + 1 + #t.query)
	local put = before .. "@" .. r.tag .. (if string.match(after, "^%s") then "" else " ")
	S.drafts[sel], S.caret[sel] = put .. after, #put
	-- Tern skips a write to a field that repeats its last one, as choosing the same bot again would: another text first.
	ui.field(chat.draft(sel), " ")
	S.view.field(ui, chat.draft(sel), put .. after)
end

function tagger.draw(S: any, dock: any)
	local shown = rows(S)
	local box = kit.el(dock, "tags", "div", { class = "bots-tags", role = "listbox", ["aria-label"] = "Bring in a bot" })
	for _, r in shown do
		local id = r.id
		local on = id == S.tagging.sel
		local row = kit.button(box, "t-" .. id, { class = if on then "bots-tags-row on" else "bots-tags-row", role = "option", tabindex = "-1",
			["aria-selected"] = if on then "true" else "false",
			on = { click = function(ui)
				if S.tagging then
					tagger.pick(S, ui, id)
					S.redraw(ui)
					S.back_to_draft(ui)
				end
			end } })
		if id == NEW then
			parts.glyph(row, "i", "plus")
		elseif id == "everyone" then
			parts.glyph(row, "i", "users")
		else
			parts.avatar(row, "av", r.name, "xs", r.names)
		end
		kit.el(row, "n", "span", { class = "bots-tags-name", text = r.name })
		kit.el(row, "d", "span", { class = "bots-tags-about", text = r.about })
		if r.tag ~= "" then
			kit.el(row, "t", "span", { class = "bots-tags-tag", text = "@" .. r.tag })
		end
	end
end

return tagger
