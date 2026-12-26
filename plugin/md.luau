--!strict
-- Markdown as plain nodes: headings, lists, quotes, tables, code blocks and inline marks. Finished replies with
-- more than prose are drawn by Tern's own Markdown view instead (window.luau's `native`); this draws the rest,
-- since that view takes no text that still grows and Tern allows 64 of them at once.
local kit = tern.kit
local parts = require("parts")
local tags = require("tags")

local md = {}

local MARKS = "[`*%[@]"

-- One line of prose into `node`, as spans only where it has marks. A bot called in it is a chip.
local function inline(S: any, parent: any, key: any, tag: string, class: string, text: string): any
	if not string.find(text, MARKS) then
		return kit.el(parent, key, tag, { class = class, text = text })
	end
	local node = kit.el(parent, key, tag, { class = class })
	local at, n = 1, 0
	local function span(cls: string?, s: string)
		if s ~= "" then
			n += 1
			kit.el(node, n, "span", { class = cls, text = s })
		end
	end
	local plain = 1
	while true do
		local from = string.find(text, MARKS, at)
		if not from then
			break
		end
		local cls: string?, body: string?, to: number? = nil, nil, nil
		local rest = string.sub(text, from, from + 1)
		if string.sub(rest, 1, 1) == "@" then
			local name, last = tags.at(text, from, parts.known(S))
			if name then
				span(nil, string.sub(text, plain, from - 1))
				n += 1
				parts.tag(S, node, n, name)
				at, plain = last + 1, last + 1
			else
				at = last + 1
			end
			continue
		elseif string.sub(rest, 1, 1) == "`" then
			local _, e, s = string.find(text, "^`([^`]+)`", from)
			cls, body, to = "code", s, e
		elseif rest == "**" then
			local _, e, s = string.find(text, "^%*%*(.-)%*%*", from)
			cls, body, to = "b", s, e
		elseif string.sub(rest, 1, 1) == "*" then
			local _, e, s = string.find(text, "^%*([^%s*][^*]*)%*", from)
			cls, body, to = "i", s, e
		else
			local _, e, s = string.find(text, "^%[([^%]]+)%]%([^%)]*%)", from)
			cls, body, to = "a", s, e
		end
		if body and to then
			span(nil, string.sub(text, plain, from - 1))
			span(cls, body)
			at, plain = to + 1, to + 1
		else
			at = from + (if rest == "**" then 2 else 1)
		end
	end
	span(nil, string.sub(text, plain))
	return node
end

-- A table row's cells. `\|` is a pipe within one.
local function cells(line: string): { string }
	line = string.gsub(line, "\\|", "\1")
	line = string.gsub(string.gsub(line, "^%s*|?", ""), "|?%s*$", "")
	local out = {}
	for cell in string.gmatch(line .. "|", "(.-)|") do
		table.insert(out, (string.gsub(string.match(cell, "^%s*(.-)%s*$") or "", "\1", "|")))
	end
	return out
end

local function rule(line: string?): boolean
	return line ~= nil and string.find(line, "|", 1, true) ~= nil and string.find(line, "-", 1, true) ~= nil and string.match(line, "^[%s|:%-]+$") ~= nil
end

-- The table whose head is `lines[at]`, in the markup of Tern's Markdown view. Returns its last line.
local function grid(S: any, parent: any, key: string, lines: { string }, at: number): number
	local sides = {}
	for c, cell in cells(lines[at + 1]) do
		local left, right = string.sub(cell, 1, 1) == ":", string.sub(cell, -1) == ":"
		sides[c] = if left and right then "center" elseif right then "right" else ""
	end
	local tbl = kit.el(kit.el(kit.el(parent, key, "div", { class = "md" }), "w", "div", { class = "tbl" }), "t", "table", {})
	local function row(into: any, k: any, tag: string, line: string)
		local tr = kit.el(into, k, "tr", {})
		local texts = cells(line)
		for c, side in sides do
			inline(S, tr, c, tag, side, texts[c] or "")
		end
	end
	row(kit.el(tbl, "h", "thead", {}), "r", "th", lines[at])
	local body = kit.el(tbl, "b", "tbody", {})
	local last = at + 1
	while lines[last + 1] and string.find(lines[last + 1], "|", 1, true) do
		last += 1
		row(body, last, "td", lines[last])
	end
	return last
end

function md.render(S: any, parent: any, text: string)
	local n = 0
	local lines: { string } = {}
	for line in string.gmatch(text .. "\n", "(.-)\r?\n") do
		table.insert(lines, line)
	end
	local done = 0 -- the last line a table took
	local prose: { string } = {}
	local code: { string }? = nil
	local function key(): string
		n += 1
		return "b" .. n
	end
	local function flush()
		if #prose > 0 then
			inline(S, parent, key(), "div", "p", table.concat(prose, "\n"))
			table.clear(prose)
		end
	end
	for at, line in lines do
		if at <= done then
			continue
		elseif code then
			if string.match(line, "^%s*```") then
				kit.el(parent, key(), "div", { class = "pre", text = table.concat(code, "\n") })
				code = nil
			else
				table.insert(code, line)
			end
			continue
		end
		local hashes, title = string.match(line, "^(#+)%s+(.+)$")
		local indent, bullet, item = string.match(line, "^(%s*)([-*+])%s+(.+)$")
		if not item then
			indent, bullet, item = string.match(line, "^(%s*)(%d+[.)])%s+(.+)$")
		end
		local quote = string.match(line, "^>%s?(.*)$")
		if string.match(line, "^%s*```") then
			flush()
			code = {}
		elseif string.match(line, "^%s*$") then
			flush()
		elseif title then
			flush()
			inline(S, parent, key(), "div", if #hashes <= 2 then "h big" else "h", title)
		elseif item then
			flush()
			local row = kit.el(parent, key(), "div", { class = if #indent >= 2 then "li in" else "li" })
			kit.el(row, "m", "span", { class = "m", text = if string.match(bullet, "%d") then bullet else "•" })
			inline(S, row, "t", "span", "t", item)
		elseif quote then
			flush()
			inline(S, parent, key(), "div", "q", quote)
		elseif string.find(line, "|", 1, true) and rule(lines[at + 1]) then
			flush()
			done = grid(S, parent, key(), lines, at)
		else
			table.insert(prose, line)
		end
	end
	flush()
	-- A block still being written has no closing fence yet.
	if code then
		kit.el(parent, key(), "div", { class = "pre", text = table.concat(code, "\n") })
	end
end

return md
