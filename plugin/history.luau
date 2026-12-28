--!strict
-- The transcript's store and window. A conversation can be any length while Tern lets a panel hold about 8,000 nodes,
-- so messages go in groups of eight and a group is one of three things by its distance from the reader:
--   * drawn: near, whole, as many groups as BUDGET allows;
--   * sketched: further, one box of plain text at about its height, so a fast fling passes words and not blanks;
--   * beyond the sketches: part of one spacer at each end.
-- A far jump lets go of everything first and the window widens again step by step, so old and new never add up.
-- Tern reports a scroll only as it starts and settles, so the window moves then; what was drawn stays until it is
-- far and room is needed. Off-screen groups cost no layout or paint (`content-visibility` in ompa.css).
local history = {}

local GROUP = 8 -- messages; the controller's pages start on a group's first message
local AROUND = 2 -- groups drawn at once on each side of where the reader lands; `work` adds the rest between frames
local BUDGET = 3200 -- nodes of drawn messages, by `weight`'s high guess
local SKETCH = 250 -- groups sketched on each side
local WIDEN = 30 -- groups the sketches gain on each side at a time
local FILL_MS = 24

history.GROUP = GROUP
history.STEPS = 3 -- how many of a long run of steps show until the reader opens it
local FOLD = 2 -- how many more a message may have and still show them all

local function group_of(i: number): number
	return (i - 1) // GROUP + 1
end
history.group_of = group_of

-- Whether message `m`'s steps are too many to show unasked.
function history.folds(m: any): boolean
	return m.tools ~= nil and m.event ~= "mail" and #m.tools > history.STEPS + FOLD
end

-- How many rows message `i`'s steps take.
local function rows(L: any, i: number, m: any): number
	local n = #(m.tools or {})
	if m.event == "mail" and not L.open[i] then
		-- Folded away, but for a step that waits for you.
		local asks = 0
		for _, t in m.tools or {} do
			asks += if t.status == "ask" then 6 else 0
		end
		return asks
	elseif not history.folds(m) then
		return n
	elseif L.open[i] then
		return n + 1
	end
	local visible = history.STEPS + 1
	for j = 1, n - history.STEPS do
		if m.tools[j].status == "ask" then
			visible += 5
		end
	end
	return visible
end

local function draw(L: any, g: number, on: boolean)
	if (L.drawn[g] == true) ~= on then
		L.drawn[g] = if on then true else nil
		L.spent += if on then L.cost[g] or 0 else -(L.cost[g] or 0)
	end
end

-- How many of a message's steps have pictures.
local function pictured(m: any): number
	local n = 0
	for _, t in m.tools or {} do
		n += if t.images then 1 else 0
	end
	return n
end

-- About how tall a message draws, in px. Only has to be near: Tern measures what it shows.
local function guess(m: any, steps: number, open: boolean): number
	local text: string = m.text
	if m.event == "mail" then
		return 38 + 30 * steps + (if open then 110 + (#text + #m.ask) // 80 * 22 else 0)
	elseif m.event then
		return 30 + #text // 96 * 18 + 30 * steps
	elseif m.question then
		local q = m.question
		return 176 + (#q.text // 72 + #q.why // 84) * 20 + #q.options // 3 * 36
	end
	local _, breaks = string.gsub(text, "\n", "")
	local h = 44 + (#text // 88 + 1 + breaks) * 22
	return h + 30 * steps + (if m.images then 104 else 0) + 104 * pictured(m)
end

-- About how many nodes a message takes.
local function weight(m: any, steps: number, open: boolean): number
	if m.event == "mail" then
		return 14 + 14 * steps + (if open then 60 + (#m.text + #m.ask) // 40 else 0)
	elseif m.from == "you" then
		return 3 + 12 * #(m.images or {})
	elseif m.event then
		return 8 + (if steps > 0 then 6 + 14 * steps + 8 * pictured(m) else 0)
	elseif m.question then
		return 28 + 4 * #m.question.options
	end
	local text: string = m.text
	local _, breaks = string.gsub(text, "\n", "")
	local _, marks = string.gsub(text, "[`*%[|]", "")
	return 14 + breaks * 2 + marks + 14 * steps + 8 * pictured(m)
end

-- Lets go of the messages before group `g`: the controller did too.
local function forget(L: any, g: number)
	for i = L.lo, (g - 1) * GROUP do
		L.items[i], L.heights[i], L.weights[i], L.open[i] = nil, nil, nil, nil
	end
	for k = group_of(L.lo), g - 1 do
		draw(L, k, false)
		L.size[k], L.cost[k], L.rev[k], L.look[k], L.words[k] = nil, nil, nil, nil, nil
	end
	L.mid = math.max(L.mid, g)
end

-- Lets go of the messages after `n`: the chat was cleared, or rows at its end are gone.
local function cut(L: any, n: number)
	for i = math.max(n + 1, L.lo), L.n do
		local g = group_of(i)
		L.size[g] = (L.size[g] or 0) - (L.heights[i] or 0)
		L.cost[g] = (L.cost[g] or 0) - (L.weights[i] or 0)
		if L.drawn[g] then
			L.spent -= L.weights[i] or 0
		end
		L.items[i], L.heights[i], L.weights[i], L.open[i] = nil, nil, nil, nil
		L.look[g] = (L.look[g] or 0) + 1
	end
	for g = group_of(math.max(n, 1)) + 1, group_of(math.max(L.n, 1)) do
		draw(L, g, false)
		L.size[g], L.cost[g], L.rev[g], L.look[g], L.words[g] = nil, nil, nil, nil, nil
	end
	L.n, L.at = n, math.min(L.at, math.max(n, 1))
	L.mid = math.min(L.mid, group_of(math.max(n, 1)))
	L.first = math.min(L.first or n, n)
end

local function log(S: any, id: string): any
	local L = S.logs[id]
	if not L then
		L = { items = {}, heights = {}, lo = 1, n = 0, rev = {}, drawn = {}, size = {}, cost = {}, weights = {}, words = {}, spent = 0, mid = 1, reach = AROUND, follow = true, at = 1, marks = {}, stamp = 0,
			open = {}, native = {}, look = {} }
		S.logs[id] = L
	end
	return L
end
history.log = log

-- One mark per message held that the user sent, placed by estimated height; marks too close to tell apart are one.
local function mark(L: any)
	local total = 0
	for g = group_of(L.lo), group_of(math.max(L.n, 1)) do
		total += L.size[g] or 0
	end
	local marks: { any } = {}
	local y = 0
	local last: any = nil
	for i = L.lo, L.n do
		local m = L.items[i]
		if m and m.from == "you" then
			local at = y / math.max(total, 1)
			if last and at - last.at < 0.009 then
				last.more += 1
				last.to = i
			else
				last = { i = i, to = i, at = at, more = 0, time = m.time, text = if m.text == "" then "Image" else string.sub(m.text, 1, 160) }
				table.insert(marks, last)
			end
		end
		y += L.heights[i] or 0
	end
	L.marks, L.total = marks, math.max(total, 1)
	L.stamp += 1
end

-- Drops the drawn groups farthest from the reader until the rest fit.
local function trim(L: any)
	while L.spent > BUDGET do
		local far, dist = nil, AROUND
		for g in L.drawn do
			local d = math.abs(g - L.mid)
			if d > dist then
				far, dist = g, d
			end
		end
		if not far then
			return
		end
		draw(L, far, false)
	end
end

-- Moves the window to group `g`. Returns whether anything has to be drawn.
function history.fill(L: any, g: number): boolean
	local last = group_of(math.max(L.n, 1))
	local any = false
	for k = math.max(group_of(L.lo), g - AROUND), math.min(last, g + AROUND) do
		if not L.drawn[k] then
			any = true
		end
	end
	-- The sketched range follows in big steps: each one is a pass over all of it.
	local moved = math.abs(g - L.mid)
	if any or moved > SKETCH // 4 then
		if moved > SKETCH // 4 then
			L.reach = AROUND
			for k in table.clone(L.drawn) do
				if math.abs(k - g) > AROUND then
					draw(L, k, false)
				end
			end
		end
		L.mid = g
		for k in L.drawn do
			if math.abs(k - g) > L.reach then
				draw(L, k, false)
			end
		end
		for k = math.max(group_of(L.lo), g - AROUND), math.min(last, g + AROUND) do
			draw(L, k, true)
		end
		trim(L)
		return true
	end
	return false
end

-- Counts message `i` as it draws now.
local function measure(L: any, i: number)
	local m, g = L.items[i], group_of(i)
	local steps = rows(L, i, m)
	local open = L.open[i] == true
	local h, w = guess(m, steps, open), weight(m, steps, open)
	local more = w - (L.weights[i] or 0)
	L.size[g] = (L.size[g] or 0) - (L.heights[i] or 0) + h
	L.cost[g] = (L.cost[g] or 0) + more
	if L.drawn[g] then
		L.spent += more
	end
	L.heights[i], L.weights[i] = h, w
end

-- A group drawn otherwise than by its messages' text alone: which are native, which have their steps open, what is
-- ticked in a question.
local function restyle(L: any, i: number)
	local g = group_of(i)
	L.look[g] = (L.look[g] or 0) + 1
end
history.restyle = restyle

-- Shows all of message `i`'s steps, or the last few again.
function history.unfold(L: any, i: number)
	L.open[i] = if L.open[i] then nil else true
	measure(L, i)
	restyle(L, i)
	mark(L)
	trim(L)
end

-- The user chose how many steps show.
function history.show_steps(S: any, n: number)
	if n == history.STEPS then
		return
	end
	history.STEPS = n
	for _, L in S.logs do
		for i, m in L.items do
			if m.tools then
				measure(L, i)
				restyle(L, i)
			end
		end
		mark(L)
		trim(L)
	end
end

-- Takes the controller's feed: the messages that are new or changed since the last one.
function history.take(S: any, feed: any)
	-- The controller sends a bot's messages anew each time it is opened.
	for id in table.clone(S.logs) do
		if id ~= feed.id then
			S.logs[id] = nil
		end
	end
	local L = log(S, feed.id)
	local grew = L.n ~= feed.total or L.lo ~= feed.lo
	if feed.total < L.n then
		cut(L, feed.total)
	end
	if L.first == nil then
		L.first = feed.total -- later messages are new and make an entrance
	end
	if feed.lo > L.lo and L.n > 0 then
		forget(L, group_of(feed.lo))
	elseif feed.lo < L.lo and not L.follow and (L.top or 0) < 2 then
		-- Tern keeps the reader's place as content grows above it, except at the very top (chat.hold).
		L.hold = L.lo
	end
	L.lo, L.n = feed.lo, feed.total
	for _, it in feed.items do
		L.items[it.i] = it.m
		measure(L, it.i)
		L.rev[group_of(it.i)] = feed.rev
	end
	-- Embedding a view Tern no longer grants fails the panel, so a message that changes sides is drawn again.
	local native: { [number]: boolean } = {}
	for _, i in feed.native do
		native[i] = true
		if not L.native[i] then
			restyle(L, i)
		end
	end
	for i in L.native do
		if not native[i] then
			restyle(L, i)
		end
	end
	L.native = native
	if grew then
		mark(L)
	end
	if L.follow then
		history.fill(L, group_of(math.max(L.n, 1)))
	end
	trim(L)
end

-- Sketches further out, up to SKETCH groups. Returns whether that adds any.
local function widen(L: any): boolean
	if L.reach >= SKETCH then
		return false
	end
	L.reach = math.min(L.reach + WIDEN, SKETCH)
	return true
end

-- Draws one more group, the nearest that is not and still fits. Returns whether it did.
local function grow(L: any): boolean
	local low, high = group_of(L.lo), group_of(math.max(L.n, 1))
	for d = 1, math.min(L.reach, high - low) do
		for _, g in { L.mid - d, L.mid + d } do
			if g >= low and g <= high and not L.drawn[g] then
				if L.spent + (L.cost[g] or 0) > BUDGET then
					return false
				end
				draw(L, g, true)
				return true
			end
		end
	end
	return false
end

-- Widens the drawn part a little at a time between frames, waiting while the reader scrolls.
function history.work(S: any, ui: any)
	if S.filling then
		return
	end
	S.filling = ui.after(FILL_MS, function(u)
		S.filling = nil
		local L = S.model.open and S.logs[S.model.sel]
		if not L then
			return
		end
		if S.scrolling then
			history.work(S, u)
		elseif widen(L) or grow(L) then
			S.redraw(u)
			history.work(S, u)
		end
	end)
end

-- The first and last group with a box of their own, and the height of what lies before and after them.
function history.range(L: any): (number, number, number, number)
	local low, high = group_of(L.lo), group_of(math.max(L.n, 1))
	local a, b = math.max(low, L.mid - L.reach), math.min(high, L.mid + L.reach)
	local before, after = 0, 0
	for g = low, a - 1 do
		before += L.size[g] or 0
	end
	for g = b + 1, high do
		after += L.size[g] or 0
	end
	return a, b, before, after
end

-- A group's words, for its sketch.
function history.words(L: any, g: number): string
	local kept = L.words[g]
	if kept and kept.rev == L.rev[g] then
		return kept.text
	end
	local out = {}
	for i = (g - 1) * GROUP + 1, math.min(g * GROUP, L.n) do
		local m = L.items[i]
		local text: string = if not m then "" elseif m.question then m.question.text else m.text
		if text ~= "" then
			table.insert(out, string.sub(text, 1, 240))
		end
	end
	local text = table.concat(out, "\n\n")
	L.words[g] = { rev = L.rev[g], text = text }
	return text
end

-- The group showing at `top` px of a scroller `height` px tall inside.
function history.locate(L: any, top: number, height: number): number
	local want = top / math.max(height, 1) * (L.total or 1)
	local y = 0
	for g = group_of(L.lo), group_of(math.max(L.n, 1)) do
		y += L.size[g] or 0
		if y >= want then
			return g
		end
	end
	return group_of(math.max(L.n, 1))
end

-- The message the user sent before (`by` -1) or after (1) message `i`, or nil.
function history.sent(L: any, i: number, by: number): number?
	i += by
	while i >= L.lo and i <= L.n do
		local m = L.items[i]
		if m and m.from == "you" then
			return i
		end
		i += by
	end
	return nil
end

-- The mark the reader is at: the last one starting at or above `i`.
function history.mark_at(L: any, i: number): number
	local found = 0
	for k, m in L.marks do
		if m.i > i then
			break
		end
		found = k
	end
	return found
end

return history
