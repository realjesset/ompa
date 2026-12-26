--!strict
-- Numbered pictures, as omp has them: each one in the composer is a card and a marker `[Image #N]` in the draft,
-- N being its place. Deleting either takes the other along and the rest are renumbered, so a marker always names
-- the Nth picture that is sent. The controller holds the pictures; the draft and the numbers live here.
local shots = {}

local function marker(n: number): string
	return "[Image #" .. n .. "]"
end

local function ids(S: any, sel: string): { string }
	local list = S.pics[sel]
	if not list then
		list = {}
		S.pics[sel] = list
	end
	return list
end

-- Takes the pictures at the places in `gone` out of the draft and the numbering, and off the controller.
local function drop(S: any, ui: any, sel: string, gone: { [number]: boolean })
	local kept: { string }, to: { [number]: number } = {}, {}
	for k, id in ids(S, sel) do
		if gone[k] then
			S.gone[id] = true
			S.send(ui, "detach", id)
		else
			table.insert(kept, id)
			to[k] = #kept
		end
	end
	S.pics[sel] = kept
	S.drafts[sel] = string.gsub(S.drafts[sel] or "", "%[Image #(%d+)%]( ?)", function(digits, space)
		local n = tonumber(digits) :: number
		return if gone[n] then "" elseif to[n] then marker(to[n]) .. space else nil
	end)
end

function shots.remove(S: any, ui: any, id: string)
	local k = table.find(ids(S, S.model.sel), id)
	if k then
		drop(S, ui, S.model.sel, { [k] = true })
	end
end

-- Takes an edit of the draft: a picture whose marker was deleted goes. Returns whether the draft changed again.
function shots.typed(S: any, ui: any, sel: string, text: string): boolean
	local gone: { [number]: boolean } = {}
	for k in ids(S, sel) do
		if not string.find(text, marker(k), 1, true) then
			gone[k] = true
			-- Backspace took one character: the rest of the marker goes with it.
			local from, to = string.find(text, "[Image #" .. k, 1, true)
			if from and to then
				text = string.sub(text, 1, from - 1) .. string.sub(text, to + 1)
			end
		end
	end
	S.drafts[sel] = text
	if next(gone) ~= nil then
		drop(S, ui, sel, gone)
		return true
	end
	return false
end

-- Marks pictures that have arrived since, at the caret.
function shots.sync(S: any)
	local sel = S.model.sel
	local known = ids(S, sel)
	for _, image in S.model.images do
		if not S.gone[image.id] and not table.find(known, image.id) then
			table.insert(known, image.id)
			local draft: string = S.drafts[sel] or ""
			local at = math.clamp(S.caret[sel] or #draft, 0, #draft)
			local before, after = string.sub(draft, 1, at), string.sub(draft, at + 1)
			if not utf8.len(before) then
				before, after = draft, "" -- the caret of an older text, inside a character of this one
			end
			local lead = if before == "" or string.match(before, "%s$") then "" else " "
			local put = before .. lead .. marker(#known) .. (if string.match(after, "^%s") then "" else " ")
			S.drafts[sel] = put .. after
			S.caret[sel] = #put
		end
	end
end

-- The draft went: its pictures are the message's now.
function shots.sent(S: any, sel: string)
	for _, id in ids(S, sel) do
		S.gone[id] = true
	end
	S.pics[sel], S.caret[sel] = nil, nil
end

-- The composer's pictures, in order.
function shots.list(S: any): { any }
	local by: { [string]: any } = {}
	for _, image in S.model.images do
		by[image.id] = image
	end
	local out = {}
	for _, id in ids(S, S.model.sel) do
		if by[id] then
			table.insert(out, by[id])
		end
	end
	return out
end

-- Calls `plain(text)` and `image(n, marker)` for the pieces of `text`; only the first `count` pictures have markers.
function shots.split(text: string, count: number, plain: (string) -> (), image: (number, string) -> ())
	local at, from = 1, 1
	while true do
		local a, b, digits = string.find(text, "%[Image #(%d+)%]", from)
		if not a or not b then
			break
		end
		local n = tonumber(digits) :: number
		if n >= 1 and n <= count then
			if a > at then
				plain(string.sub(text, at, a - 1))
			end
			image(n, string.sub(text, a, b))
			at = b + 1
		end
		from = b + 1
	end
	if at <= #text then
		plain(string.sub(text, at))
	end
end

return shots
