// What the page says and what /llms.txt says come from here, so the two can't drift apart.
export const repo = "https://github.com/realjesset/ompa";

export const title = "A team of agents for your omp terminal";
export const summary =
	"Tell a bot what you want done. It works in a container of its own, away from your files, brings in the others when it needs them, and asks you only what is yours to decide.";

export const commands = {
	omp: "curl -fsSL https://omp.sh/install | sh",
	ompa: "omp plugin install github:realjesset/ompa",
	tern: "tern plugin install github.com/realjesset/ompa/plugin",
};

export const agentPrompt = `Install ompa, a team of bots for the omp coding agent.
1. Run \`omp --version\`. If omp is missing, ask me before running: ${commands.omp}
2. Run: ${commands.ompa}
3. Run \`omp plugin list\` and check that ompa is in it. If it isn't, show me what it printed.
4. Run \`tern --version\`. If I have Tern, also run: ${commands.tern}
5. Tell me to start \`omp\` and type /bots, and to sign in to a model there if I haven't.`;

export interface Fact {
	title: string;
	/** Text between backticks is shown as code. */
	text: string;
}

export const demo = "A demo of the screen you get in omp, in ompa's colors. The bots follow a script, and nothing you type leaves this page.";

export const asking: Fact = {
	title: "It asks you in the chat",
	text: "A question comes up right over the message box, with the chat still in sight. Pick an answer or type your own. A step that needs your OK shows all of what it would do.",
};

export const features: (Fact & { tone?: "scarf" | "rust" | "dark" })[] = [
	{ title: "A space of its own", tone: "scarf", text: "Every bot installs, tries and breaks what it likes in its own container, with the container app you already have. Opening one of your folders or putting a file on your computer asks first." },
	{ title: "They work as a team", text: "Ask for more bots and approve them all at once. Type `@` to bring one in: what they say to each other folds into one line you can open. Or put several in a group." },
	{ title: "Works on a schedule", tone: "rust", text: "Say “every weekday at 9, check my projects for failing tests” and approve it. Routines run with every terminal closed, and after a restart if you want." },
	{ title: "Gets better with use", text: "Bots note how you like things done and make small tools for what comes up twice. The team shares them, and `/learned` shows you all of it." },
	{ title: "Keeps secrets", tone: "dark", text: "Paste a key and ompa offers to hide it: the bot can use it, its model never sees it. Pictures lose their hidden data, such as where they were taken, before a model gets them." },
	{ title: "One long memory", text: "Each bot keeps a single conversation across restarts, as an ordinary omp session." },
];

export const tern = {
	intro: "The same bots and the same chats beside your Tern terminals, at the same time as in omp. This one line is enough: it brings ompa for omp along.",
	tabs: { title: "Work in tabs you can watch", text: "A bot splits a job into tasks and shows you all of them on one card. Allow it once and each starts in a tab of its own. The bot checks what comes back, and sends it back if it isn't right." },
	beside: { title: "Beside your work, not over it", text: "The team sits next to your terminals and shows who is working and who needs you. Click a bot to talk to it, close it to go back." },
	together: { title: "Watch them hand work around", text: "Two bots join, one looks at a file, and both fix it in a group. A real run on a small demo project, sped up." },
	phone: { title: "On your phone too", text: "Every bot and group is a chat in Tern's phone app: write to it, allow or deny a step, answer its questions. Shown here at phone size, drawn by Tern on a Mac." },
};

export const goodToKnow: Fact[] = [
	{ title: "It stays on your computer", text: "Chats and characters are files in omp's folder. ompa has no server; messages go to the model providers you set up in omp." },
	{ title: "It is one of your plugins", text: "It runs on your omp, with your models, sign-ins and settings, and looks like the rest of it." },
	{ title: "It is early", text: "Made and tested on macOS. The omp half should also run on Linux. Tern's screen is for the Mac." },
];
