--!strict
-- The Bots button. ompa.css puts it in Tern's toolbar, directly left of the Files icon; with tabs down the side
-- it is a row at the foot of the sidebar, and shows its name.
local kit = tern.kit
local view = kit.view()

type Model = { on: boolean, waiting: number, unread: number }

local LOOK = table.freeze({ icon = "bots-ico", caption = "bots-lbl", inline = false })

local function press(ui: any)
	ui.send("toggle", "click", "")
end

local function render(ui: any, model: Model)
	view.render(ui, "", nil, function(root)
		-- A bot waiting for an answer outranks unread replies.
		local dot: string? = if model.waiting > 0 then "wait" elseif model.unread > 0 then "unread" else nil
		local label = "Bots"
		if model.waiting > 0 then
			label ..= ", " .. model.waiting .. " waiting for you"
		elseif model.unread > 0 then
			label ..= ", " .. model.unread .. " unread"
		end
		local button = kit.toggle(root, "toggle", {
			class = "icon-btn bots-toggle",
			["aria-label"] = label, title = label,
			on = { click = press },
		}, model.on, "users", "Bots", LOOK)
		if dot then
			kit.el(button, "dot", "span", { class = "bots-toggle-dot " .. dot, ["aria-hidden"] = "true" })
		end
	end)
end

return {
	mount = render,
	update = render,
	event = function(ui: any, ev: any)
		view.event(ui, ev)
	end,
}
