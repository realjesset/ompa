--!strict
-- What a bot asks the user, as question cards: one question after the other, and one answer for all of them at the end.
-- An approval is no question: it shows on the step it holds up (chats.luau).
local tern = require("tern")

local questions = {}

type Part = {
	name: string?, -- what a form knows its answer by
	text: string,
	why: string,
	options: { string },
	values: { any },
	picked: { number }, -- chosen from the start
	multi: boolean,
	words: boolean, -- an answer of one's own counts
	number: boolean,
	secret: boolean,
	placeholder: string?,
	initial: string,
}
type Asking = { parts: { Part }, at: number, got: { [string]: any }, value: any, some: boolean, rev: number }

local open: { [string]: Asking } = {} -- [ask]

local function part(fields: any): Part
	local out = { text = "", why = "", options = {}, values = {}, picked = {}, multi = false, words = false, number = false, secret = false, initial = "" } :: any
	for key, value in fields do
		out[key] = value
	end
	return out
end

local function parts_of(body: any): { Part }
	if body.kind == "confirm" then
		return { part({ text = body.title, why = body.message or "", options = { "Yes", "No" }, values = { true, false } }) }
	elseif body.kind == "input" then
		return { part({ text = body.title, words = true, secret = body.secret == true, placeholder = body.placeholder }) }
	elseif body.kind == "select" then
		local labels, about = {}, {}
		for _, option in body.options do
			local label = if type(option) == "table" then option.label else option
			table.insert(labels, label)
			if type(option) == "table" and option.description then
				table.insert(about, label .. ": " .. option.description)
			end
		end
		return { part({ text = body.title, why = table.concat(about, "\n"), options = labels, values = labels }) }
	end
	local out = {}
	for _, q in body.plain.questions do
		local labels, values, picked = {}, {}, {}
		for k, option in q.options do
			table.insert(labels, option.label)
			table.insert(values, option.value)
			if option.chosen then
				table.insert(picked, k)
			end
		end
		-- omp gives a list only for a choice of several.
		table.insert(out, part({ name = q.name, text = q.question, why = q.context, options = labels, values = values, picked = picked,
			multi = q.multi and #labels > 1, words = q.words, number = q.number, initial = q.text }))
	end
	if #out == 0 then
		table.insert(out, part({ text = "Go on?", options = { "Go on" }, values = { true } }))
	end
	return out
end

local function asking(ask: any): Asking
	local a = open[ask.id]
	if not a then
		a = { parts = parts_of(ask.body), at = 1, got = {}, some = false, rev = 0 } :: any
		open[ask.id] = a
	end
	return a
end

-- The card of the question `ask` is at. Another one for each question, so `id` tells them apart.
function questions.card(ask: any): any
	local a = asking(ask)
	local p = a.parts[a.at]
	return { id = ask.id .. ":" .. a.at, text = p.text, why = p.why, options = tern.json.array(table.clone(p.options)), multi = p.multi, words = p.words, number = p.number,
		secret = p.secret, placeholder = p.placeholder, initial = p.initial, picked = tern.json.array(table.clone(p.picked)),
		recommend = if not p.multi and p.picked[1] then p.options[p.picked[1]] else nil,
		part = if #a.parts > 1 then a.at .. " of " .. #a.parts else nil, status = "open" }
end

-- The ask a card's id belongs to, and whether it is the question the ask is at.
function questions.of(id: string): (string?, boolean)
	local ask, at = string.match(id, "^(.*):(%d+)$")
	return ask, ask ~= nil and open[ask] ~= nil and open[ask].at == tonumber(at)
end

export type Outcome = { done: boolean, value: any, why: string? }

-- Takes the answer to the question `ask` is at: the places of the options chosen, and words. With neither it is
-- skipped. Returns whether that was the last one, and then the answer to all of them; `why` when it won't do.
function questions.answer(ask: any, chosen: { number }, words: string): Outcome
	local a = asking(ask)
	local p = a.parts[a.at]
	local typed = if p.words and string.find(words, "%S") then words else nil
	local value: any = nil
	if #p.options > 0 then
		local values = tern.json.array()
		for _, k in chosen do
			if p.values[k] ~= nil then
				table.insert(values, p.values[k])
			end
		end
		if p.multi then
			if typed then
				table.insert(values, (string.match(typed, "^%s*(.-)%s*$")))
			end
			value = values
			a.some = a.some or #values > 0
		else
			value = if typed then string.match(typed, "^%s*(.-)%s*$") else values[1]
			a.some = a.some or value ~= nil
		end
	else
		value = typed or ""
		a.some = a.some or typed ~= nil
		if p.number and typed then
			value = tonumber(typed)
			if not value then
				return { done = false, value = nil, why = "Give a number" }
			end
		end
	end
	if p.name then
		a.got[p.name] = value
	else
		a.value = value
	end
	if a.at < #a.parts then
		a.at += 1
		return { done = false, value = nil }
	end
	open[ask.id] = nil
	if not a.some then
		return { done = true, value = tern.json.null }
	elseif ask.body.kind ~= "form" then
		return { done = true, value = a.value }
	end
	local data = table.clone(ask.body.plain.hidden or {})
	for name, got in a.got do
		data[name] = got
	end
	return { done = true, value = { data = data } }
end

-- Forgets the questions of asks that are over.
function questions.keep(asks: { [string]: boolean })
	for id in table.clone(open) do
		if not asks[id] then
			open[id] = nil
		end
	end
end

return questions
