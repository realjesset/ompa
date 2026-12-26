--!strict
-- The strip over the composer: the agents a bot is running, a card or a line each. A click goes to the tab.
local kit = tern.kit
local parts = require("parts")

local crew = {}

local STATES: { [string]: string } = { starting = "Starting", working = "Working", you = "Needs you", done = "Done", failed = "Failed" }

local ROOMY = 3 -- workers that get a card with everything on it; more share a grid of one-line cards
-- What a grid lists first, and how its header counts it.
local RANKS: { { state: string, one: string, many: string } } = {
	{ state = "you", one = "needs you", many = "need you" },
	{ state = "failed", one = "failed", many = "failed" },
	{ state = "asking", one = "being checked", many = "being checked" },
	{ state = "working", one = "working", many = "working" },
	{ state = "starting", one = "starting", many = "starting" },
	{ state = "done", one = "done", many = "done" },
}

-- The header of a grid: what its workers are doing in numbers. It folds the grid to a dot per worker.
local function crew_fold(S: any, box: any, counts: { string }, workers: { any })
	local sel = S.model.sel
	local folded = S.folded[sel] == true
	local head = kit.button(box, "fold", {
		class = if folded then "bots-crew-fold" else "bots-crew-fold open", ["aria-expanded"] = if folded then "false" else "true",
		on = { click = function(ui)
			S.folded[sel] = if folded then nil else true
			S.redraw(ui)
		end },
	})
	parts.glyph(head, "chev", "chev")
	for k, text in counts do
		kit.el(head, "n" .. k, "span", { class = "bots-crew-sum", text = text })
	end
	for _, rank in RANKS do
		local n = 0
		for _, w in workers do
			n += if w.state == rank.state then 1 else 0
		end
		if n > 0 then
			kit.el(head, rank.state, "span", { class = "bots-crew-sum " .. rank.state, text = n .. " " .. (if n == 1 then rank.one else rank.many) })
		end
	end
	if folded then
		local dots = kit.el(head, "dots", "span", { class = "bots-crew-dots", ["aria-hidden"] = "true" })
		for _, w in workers do
			kit.el(dots, w.id, "span", { class = "bots-crew-pip " .. w.state })
		end
	end
end

-- The tabs a bot is running, over the composer: a card each, and a click goes to the tab.
function crew.strip(S: any, dock: any, bot: any)
	local many = #bot.workers > ROOMY
	local workers = bot.workers
	if many then
		workers = {}
		for _, rank in RANKS do
			for _, w in bot.workers do
				if w.state == rank.state then
					table.insert(workers, w)
				end
			end
		end
	end
	local windows = parts.windows(bot)
	local helpers = #bot.workers - windows
	local counts = {}
	if windows > 0 then
		table.insert(counts, parts.count(windows, "Tern window"))
	end
	if helpers > 0 then
		table.insert(counts, parts.count(helpers, "helper"))
	end
	-- One strip per bot, so each keeps its own sideways place.
	local box = kit.el(dock, "crew-" .. S.model.sel, "div", { class = "bots-measure bots-crew", role = "group", ["aria-label"] = "Work in progress" })
	if many then
		crew_fold(S, box, counts, workers)
		if S.folded[S.model.sel] then
			return
		end
	else
		kit.el(box, "head", "div", { class = "bots-crew-head", text = table.concat(counts, " · ") })
	end
	local row = kit.el(box, "row", "div", { class = if many then "bots-crew-row many" else "bots-crew-row" })
	for _, w in workers do
		local class = "bots-crew-card " .. w.state
		local doing: string = w.doing or ""
		-- A one-line card has no room for what the worker is doing: its tooltip says it.
		local tip: string = w.where
		if many and doing ~= "" then
			tip ..= (if tip == "" then "" else " · ") .. doing
		end
		local card: any
		if w.pane then
			local pane = tostring(w.pane)
			card = kit.button(row, w.id, {
				class = class, ["aria-label"] = "Open " .. w.title, title = tip,
				on = { click = function(ui)
					S.send(ui, "jump", pane)
				end },
			})
		else
			-- Another key than a tab's card: this one is no button.
			card = kit.el(row, "in-" .. w.id, "div", { class = class, title = if many and tip ~= "" then tip else nil })
		end
		local mark = kit.el(card, "mark", "span", { class = "bots-crew-mark", ["aria-hidden"] = "true" })
		if w.state == "starting" or w.state == "working" then
			parts.spinner(mark, "spin")
		elseif w.state == "done" then
			parts.glyph(mark, "ok", "check")
		elseif w.state == "failed" then
			parts.glyph(mark, "bad", "warn")
		else
			kit.el(mark, "dot", "span", { class = "bots-crew-dot" })
		end
		local txt = kit.el(card, "txt", "span", { class = "bots-crew-txt" })
		kit.el(txt, "t", "span", { class = "bots-crew-title", text = w.title })
		local line = kit.el(txt, "line", "span", { class = "bots-crew-line" })
		kit.el(line, "state", "span", { class = "bots-crew-state", text = STATES[w.state] or bot.name .. " is checking it" })
		if not many then
			local rest = if doing == "" then "" else " · " .. doing
			local folder = string.match(w.where, "([^/]+)/*$")
			if folder then
				rest ..= " · " .. folder
			end
			kit.el(line, "rest", "span", { text = rest })
		end
		local last = kit.el(card, "end", "span", { class = "bots-crew-end" })
		kit.el(last, "at", "span", { class = "bots-crew-at", text = w.at })
		if w.pane then
			parts.glyph(last, "go", "open", "bots-ico bots-crew-go")
		end
	end
end

return crew
