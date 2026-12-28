--!strict
-- What the user chooses from, by the engine's names. The models come from omp (models.luau).
local data = {}

-- The `effort` glyph's ladder, low to high.
data.efforts = {
	{ id = "off", label = "Off" },
	{ id = "minimal", label = "Minimal" },
	{ id = "low", label = "Low" },
	{ id = "medium", label = "Medium" },
	{ id = "high", label = "High" },
	{ id = "xhigh", label = "Extra high" },
	{ id = "max", label = "Max" },
}

data.access = {
	{ id = "ask", label = "Ask before changes" },
	{ id = "read", label = "Read only" },
	{ id = "full", label = "Never ask" },
}

data.places = {
	{ id = "space", label = "In a space of its own", detail = "It installs and tries what it likes and can't touch your files until you open a folder", icon = "box" },
	{ id = "computer", label = "On this computer", detail = "It works with your files and programs directly", icon = "laptop" },
}

-- What an empty chat offers: a bot in a space of its own, and one that hands out work.
data.own_ideas = {
	{ id = "find", text = "Find the three best-reviewed noise-cancelling headphones under $300 and compare them", detail = "Reads the web in its own browser", icon = "search" },
	{ id = "make", text = "Make me a one-page website for a coffee shop and show me a picture of it", detail = "Builds it in its own space, then asks where to put it", icon = "files" },
	{ id = "daily", text = "Every weekday at 9, tell me the three biggest tech stories in one line each", detail = "A routine; you approve it first", icon = "clock" },
	{ id = "folder", text = "Look through my Downloads folder and tell me what I can delete", detail = "Asks to open that one folder, and can only read it", icon = "files" },
}
data.work_ideas = {
	{ id = "agents", text = "What are all my agents doing right now?", detail = "Looks through your tabs, changes nothing", icon = "users" },
	{ id = "tab", text = "Have a worker look through ~/Documents and tell me what is in there", detail = "One worker, changes nothing", icon = "terminal" },
	{ id = "daily", text = "Every weekday at 9, check my projects for failing tests and tell me which broke", detail = "A routine; you approve it first", icon = "clock" },
	{ id = "both", text = "Use two workers at once: one lists my 5 largest folders, the other finds outdated command line tools. Report on both.", detail = "Two workers, one report, changes nothing", icon = "files" },
}

function data.effort(id: string): string
	for _, e in data.efforts do
		if e.id == id then
			return e.label
		end
	end
	return id
end

return data
