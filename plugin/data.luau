--!strict
-- What the bots choose from, and the team the plugin starts with. The models come from omp (models.luau).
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

data.access = { "Ask before writes", "Ask for everything", "Read only" }

-- Where a bot itself works (place.luau).
data.places = {
	{ id = "own", label = "In a space of its own", detail = "It installs and tries what it likes and can't touch your files until you open a folder", icon = "box" },
	{ id = "container", label = "In a container", detail = "Keeps commands and browsing in a container. Needs a container app", icon = "box" },
	{ id = "mac", label = "On this Mac", detail = "It works with your files and programs directly, and asks before it changes anything", icon = "laptop" },
}

-- Where a bot's workers run.
data.modes = {
	{ id = "tabs", label = "In Tern tabs", detail = "You see every worker as a tab and can step in", icon = "terminal" },
	{ id = "inside", label = "Inside the bot", detail = "Quicker and quieter: it does the work itself, with no window to watch", icon = "users" },
}

-- What the empty chat of a bot in a space of its own offers.
data.own_ideas = {
	{ id = "find", text = "Find the three best-reviewed noise-cancelling headphones under $300 and compare them", detail = "Reads the web in its own browser", icon = "search" },
	{ id = "make", text = "Make me a one-page website for a coffee shop and show me a picture of it", detail = "Builds it in its own space, then asks where to put it", icon = "files" },
	{ id = "daily", text = "Every weekday at 9, tell me the three biggest tech stories in one line each", detail = "A routine; you approve it first", icon = "clock" },
	{ id = "folder", text = "Look through my Downloads folder and tell me what I can delete", detail = "Asks to open that one folder, and can only read it", icon = "files" },
}

-- What a sample's empty chat offers.
data.ideas = {
	{ id = "disk", text = "What is filling up my disk?", detail = "Largest folders, caches and old downloads", icon = "database" },
	{ id = "tests", text = "Check every project for failing tests", detail = "All repositories on this machine", icon = "list-checks" },
	{ id = "apps", text = "Which apps and tools are out of date?", detail = "Apps, command line tools, system updates", icon = "box" },
	{ id = "tidy", text = "Tidy my Downloads and Desktop", detail = "Sort by kind, and ask before deleting", icon = "files" },
}

-- What the bot that runs agents offers.
data.work_ideas = {
	{ id = "agents", text = "What are all my agents doing right now?", detail = "Looks through your tabs, changes nothing", icon = "users" },
	{ id = "blocked", text = "Is any agent waiting for me?", detail = "Finds blocked agents and what they ask", icon = "list-checks" },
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

-- The first bot. It has no mode until the user chooses one, and no model until omp says which is its default.
function data.monogram(): any
	return { name = "Monogram", role = "Runs the agency", effort = "high", access = data.access[1], place = "own", last = "Ready", time = "", ctx = 0 }
end

return data
