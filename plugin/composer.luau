--!strict
-- The composer: the message field with its pictures, the model chip, attach, send and stop.
-- The draft lives here, never in the controller.
local kit = tern.kit
local parts = require("parts")
local history = require("history")
local shots = require("shots")
local chat = require("chat")
local crew = require("crew")
local picker = require("picker")
local tagger = require("tagger")

local composer = {}

local function trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") or ""
end

-- Sends the draft; an empty one answers the pending approval instead (Enter = Allow once).
local function submit(S: any, ui: any)
	local sel = S.model.sel
	local text = trim(S.drafts[sel] or "")
	if text == "" and #shots.list(S) == 0 then
		if S.model.bots[sel].asking and S.model.settings.enter then
			S.cheer = sel
			S.send(ui, "allow", "")
		end
	elseif text == "/settings" and #shots.list(S) == 0 then
		S.send(ui, "settings", "")
	elseif text == "/context" and #shots.list(S) == 0 then
		-- Context looks after itself, so nothing shows it but this.
		S.context = if S.context == sel then nil else sel
	else
		S.context = nil
		S.send(ui, "send", text)
		shots.sent(S, sel)
	end
	S.drafts[sel], S.tagging, S.untagged = nil, nil, nil
	local L = history.log(S, sel)
	L.follow = true
	chat.near(S, ui, L)
	history.fill(L, history.group_of(math.max(L.n, 1)))
	-- Back to the newest message, where the transcript follows what comes next.
	local log = chat.log(sel)
	if S.view.has(log) then
		ui.scroll(log, 0, 10000000)
	end
	-- The same skipping: the field was last sent "", so it takes a different text first.
	ui.field(chat.draft(sel), " ")
	S.view.field(ui, chat.draft(sel), "")
	S.redraw(ui)
end

-- The model and thinking level, which open the picker.
local function model_chip(S: any, bar: any, bot: any)
	local model = S.model
	local chip = kit.button(bar, "model", {
		class = if S.picker then "bots-chip on" else "bots-chip",
		["aria-label"] = bot.model_label .. ", " .. parts.effort_label(model, bot.effort) .. " thinking",
		title = "Model and thinking level",
		["aria-haspopup"] = "dialog", ["aria-expanded"] = if S.picker then "true" else "false",
		on = { click = function(ui)
			picker.toggle(S, ui)
		end },
	})
	parts.effort(chip, "eff", bot.effort)
	kit.el(chip, "name", "span", { text = bot.model_short })
	parts.glyph(chip, "chev", "chev")
end

local TAG_KEYS = table.freeze({ up = "tag-prev", down = "tag-next" })

function composer.draw(S: any, col: any, bot: any)
	local model = S.model
	local sel = model.sel
	local draft: string = S.drafts[sel] or ""
	local images = shots.list(S)
	local empty = trim(draft) == "" and #images == 0
	local dock = kit.el(col, "dock", "div", { class = "bots-dock", keys = if S.tagging then TAG_KEYS else nil,
		on = { shortcut = function(ui, ev)
			if S.tagging then
				tagger.step(S, if ev.value == "tag-next" then 1 else -1)
				S.redraw(ui)
			end
		end } })
	if S.tagging then
		tagger.draw(S, kit.el(dock, "over", "div", { class = "bots-measure bots-tags-box" }))
	end
	if S.context == sel then
		kit.el(dock, "context", "div", { class = "bots-measure bots-context", role = "status",
			text = math.floor(bot.ctx * 100 + 0.5) .. "% of its context used. It compacts by itself." })
	end
	if #bot.workers > 0 then
		crew.strip(S, dock, bot)
	end
	local card = kit.el(dock, "composer", "div", { class = if bot.working then "bots-measure bots-composer working" else "bots-measure bots-composer" })

	if #images > 0 or model.attaching then
		local tray = kit.el(card, "tray", "div", { class = "bots-tray" })
		-- omp's cards: the picture, the number its marker has in the text, and its size.
		for k, image in images do
			local id = image.id
			local tile = kit.el(tray, id, "div", { class = "bots-tile", title = image.name })
			parts.thumb(kit.el(tile, "p", "span", { class = "bots-tile-pic" }), "t", image, 40)
			local about = kit.el(tile, "about", "span", { class = "bots-tile-txt" })
			parts.image_name(about, "n", k)
			kit.el(about, "size", "span", { class = "bots-tile-size", text = image.w .. "x" .. image.h })
			local label = "Remove image " .. k
			local drop = kit.button(tile, "x", { class = "bots-tile-x", ["aria-label"] = label, title = label,
				on = { click = function(ui)
					shots.remove(S, ui, id)
					S.redraw(ui)
					S.grab(ui, chat.draft(sel))
				end } })
			parts.glyph(drop, "i", "x")
		end
		if model.attaching then
			parts.spinner(kit.el(tray, "wait", "div", { class = "bots-tile wait" }), "s", "Adding image")
		end
	end

	kit.field(card, "draft-" .. sel, {
		class = "bots-draft", rows = "1", value = draft, ["aria-label"] = "Message",
		placeholder = if bot.group then "Message " .. bot.name .. ", @ calls one bot" elseif bot.live and #model.order > 1 then "Message " .. bot.name .. ", @ brings in another bot" else "Message " .. bot.name,
		on = {
			-- Enter can't be claimed in a multi-line field: it is seen going down, and the line break it types
			-- is dropped as the draft is sent. Shift or Alt keep the line break.
			keydown = function(ui, ev)
				S.caret[sel] = ev.caret or S.caret[sel]
				-- The field pastes text itself; only the controller can look for a picture.
				if ev.primary and not ev.shift and not ev.alt and string.lower(ev.value) == "v" then
					S.send(ui, "attach", "paste")
				end
				S.entering = ev.value == "Enter" and not ev.shift and not ev.alt
				-- Tab can't be claimed either: it moves focus on, which then comes back.
				if ev.value == "Tab" and S.tagging then
					tagger.pick(S, ui)
					S.redraw(ui)
					S.back_to_draft(ui)
				end
			end,
			input = function(ui, ev)
				if S.entering then
					S.entering = false
					if tagger.takes_enter(S) then
						tagger.pick(S, ui)
						S.redraw(ui)
					else
						submit(S, ui)
					end
					return
				end
				local was = trim(S.drafts[sel] or "") == ""
				S.caret[sel] = ev.caret or S.caret[sel]
				shots.typed(S, ui, sel, ev.value)
				if tagger.track(S, S.drafts[sel] or "", S.caret[sel]) or #images > 0 or was ~= (trim(ev.value) == "") then
					S.redraw(ui)
				end
			end,
		},
	}, true)

	local bar = kit.el(card, "bar", "div", { class = "bots-composer-bar" })
	if not bot.group then
		model_chip(S, bar, bot)
	end
	parts.icon_button(bar, "attach", "plus", "Attach an image", function(ui)
		S.send(ui, "attach", "pick")
	end)
	kit.el(bar, "gap", "span", { class = "bots-grow" })
	if bot.live and bot.working and empty then
		local stop = kit.button(bar, "stop", { class = "bots-send stop", ["aria-label"] = "Stop", title = "Stop", on = { click = function(ui)
			S.send(ui, "stop", "")
		end } })
		kit.el(stop, "i", "span", { class = "bots-stop" })
		return
	end
	local send = kit.button(bar, "send", {
		class = if empty then "bots-send" else "btn accent bots-send ready",
		["aria-label"] = "Send", disabled = empty,
		on = { click = function(ui)
			submit(S, ui)
			S.grab(ui, chat.draft(S.model.sel))
		end },
	})
	parts.glyph(send, "i", "arrow-up")
end

return composer
