/** What the demo's bots know, say and do. */
import { block, type Block, type Bot, type Part, ROOM, ROUTINES, type Step, Team, type Turn, type View } from "./team";

// ─── The first screen, the same when the page is built and when it wakes up ─

const say = (id: string, by: string, at: string, ...parts: Part[]): Block => ({ kind: "say", id, by, at, parts, live: false });
const user = (id: string, text: string): Block => ({ kind: "user", id, text });
const line = (id: string, title: string, text: string): Block => ({ kind: "line", id, title, text });
const done = (id: string, ...steps: [name: string, target: string, out: string][]): Block => ({
	kind: "steps",
	id,
	steps: steps.map(([name, target, out], i): Step => ({ id: `${id}-${i}`, name, target, out, state: "done" })),
});

const BUG = "The login-inator hangs after about an hour. Suspect the token refresh. Reproduce it with a test first.";
const RFC = "May a refresh token be used twice at the same time? Look at RFC 9700.";
const NOTE = "Write the release note for the login-inator fix on fix/login-inator.";

function first(): View {
	const bot = (id: string, name: string, role: string, more: Partial<Bot>): Bot => ({ id, name, role, runs: "claude-opus-5-5", where: "Kiri container", may: "", state: "ready", line: "", at: "19:34", unread: 0, ...more });
	return {
		sel: "monogram",
		list: true,
		making: false,
		news: "",
		used: [],
		bots: [
			bot("monogram", "Monogram", "Runs the agency", { line: "Roger is on it. Wait at expiry, before and after:" }),
			bot("carl", "Carl", "Fixes bugs, unpaid", {
				state: "needs",
				where: "this Mac",
				may: "asks first",
				ask: { id: "ask-carl", ...PUSH },
			}),
			bot("irving", "Irving", "Researches, keeps a scrapbook of it all", { state: "working", may: "read only", at: "19:36" }),
			bot("roger", "Roger", "Announces releases, as mayor", { state: "needs", ask: { id: "ask-roger", ...WHO } }),
		],
		room: { id: ROOM, name: "104 Days", topic: "What we ship this summer", line: "Irving: It is: rfc-editor.org/rfc/rfc9700", unread: 2 },
		routines: [
			{ id: "r1", bot: "irving", name: "Whatcha Doin", task: "Read the issues opened since yesterday and tell me the three that matter, with links.", when: "weekdays at 08:30", next: "Wed 08:30", on: true },
			{ id: "r2", bot: "carl", name: "Self-Destruct Check", task: "Run the whole test suite on main. Only write when something fails.", when: "daily at 02:00", next: "Wed 02:00", on: true },
			{ id: "r3", bot: "roger", name: "Mayor's Address", task: "Collect what was merged into the draft of the next release note.", when: "every 4h", next: "", on: false },
		],
		logs: {
			monogram: [
				user("m1", "People in Danville say the login-inator hangs after an hour. Find out why and fix it."),
				say("m2", "Monogram", "18:55", "Carl takes the bug, Irving checks what the OAuth docs say about refresh tokens. I put it together."),
				line("m3", "Monogram messaged Carl", BUG),
				line("m4", "Monogram messaged Irving", RFC),
				line("m5", "Irving answered", "No. With rotation, a second use of the same refresh token **revokes the whole family** (RFC 9700, 4.14.2)."),
				line("m6", "Carl answered", "Two requests refresh at once, the second one is refused and the page waits for ever. Fixed with one shared refresh; 14 tests pass."),
				say(
					"m7", "Monogram", "19:25",
					"Found and fixed. Two requests noticed the expired token **at the same moment** and both refreshed it. The server takes the second use for theft and ends the session.",
					{ table: [["Check", "Before", "After"], ["50 requests at expiry", "49 refused", "0 refused"], ["Refresh calls", "50", "1"], ["Tests", "13", "14"]] },
					"Carl has it on `fix/login-inator`. Shall I ask Roger for the release note?",
				),
				user("m8", "yes, and show me how the wait times look now"),
				say("m9", "Monogram", "19:34", "Roger is on it. Wait at expiry, before and after:", { bars: [{ label: "before", value: 100, text: "30 s", tone: "bad" }, { label: "after", value: 4, text: "0.2 s", tone: "good" }] }),
			],
			carl: [
				line("c1", "Monogram messaged Carl", BUG),
				done("c2", ["Read", "src/auth/refresh.ts", "export async function refresh(token: string) {"], ["Grep", "refresh\\(", "src/auth/refresh.ts:1\nsrc/http.ts:48"], ["Edit", "src/auth/refresh.ts", "- const fresh = await refresh(token);\n+ refreshing ??= refresh(token).finally(() => (refreshing = undefined));\n+ const fresh = await refreshing;"], ["Bash", "bun test src/auth", "14 pass\n0 fail"]),
				say("c3", "Carl", "19:24", "Two requests refresh at once; the second is refused and the page waits for ever. Fixed with one shared refresh, 14 tests pass."),
				user("c4", "Push it and open a pull request, please."),
				done("c5", ["Bash", "git status --short", " M src/auth/refresh.ts\n M test/refresh.test.ts"], ["Bash", "bun run lint", "no problems"]),
			],
			irving: [
				line("i1", "Monogram messaged Irving", RFC),
				done("i2", ["Search", "RFC 9700 refresh token rotation reuse", "rfc-editor.org/rfc/rfc9700"], ["Read", "rfc-editor.org/rfc/rfc9700", "4.14.2 Refresh Token Protection"]),
				say("i3", "Irving", "19:06", "No. With rotation, a second use of the same refresh token **revokes the whole family** (RFC 9700, 4.14.2)."),
				user("i4", "Which login-inators get this right? Compare a few."),
			],
			roger: [
				line("r1", "Monogram messaged Roger", NOTE),
				done("r2", ["Read", "CHANGELOG.md", "## 2.4.0"]),
				say("r3", "Roger", "19:35", "Before I write it: who reads this one?"),
			],
			[ROOM]: [
				user("g1", "Can 2.4.1 go out today? @carl @roger"),
				say("g2", "Carl", "18:07", "Yes, once the refresh fix is merged. Tests pass; nothing else is open for 2.4.1."),
				say("g3", "Roger", "18:08", "Note is drafted: **the login-inator no longer hangs** when a session is renewed in two tabs at once. @irving is the RFC link public?"),
				say("g4", "Irving", "18:09", "It is: rfc-editor.org/rfc/rfc9700"),
				{ kind: "note", id: "g5", text: "Everyone has answered" },
			],
		},
	};
}

const PUSH = { kind: "approval" as const, title: "Carl wants to run a command", detail: "Command: git push -u origin fix/login-inator", options: ["Approve", "Approve git push for this session", "Deny"] };
const WHO = { kind: "question" as const, title: "Who reads this release note?", options: ["The citizens of Danville", "The other scientists"] };

// ─── What is going on when the page opens ─

function opening(team: Team): void {
	void team.run("carl", async turn => {
		if ((await turn.ask(PUSH)) === "Deny") return turn.say("Not pushed. The fix stays on `fix/login-inator` on this Mac until you say so.");
		await turn.steps(["Bash", "git push -u origin fix/login-inator", 1600, "branch 'fix/login-inator' set up to track 'origin/fix/login-inator'"], ["Bash", "gh pr create --fill", 1400, "danville/login-inator/pull/128"]);
		await turn.say("Pushed, and pull request **#128** is open. It has the fix and the test that failed before it.");
	});
	void team.run("roger", async turn => {
		const reader = await turn.ask(WHO);
		await turn.steps(["Read", "src/auth/refresh.ts", 900, "refreshing ??= refresh(token)"], ["Edit", "CHANGELOG.md", 1500, "+ ## 2.4.1"]);
		if (reader === WHO.options[0]) await turn.say("Citizens of Danville! **The login-inator no longer hangs** after an hour. Leave as many tabs open as you like.");
		else if (reader === WHO.options[1]) await turn.say("**2.4.1:** requests that find an expired token now share one refresh, so rotation no longer revokes the session. See RFC 9700, 4.14.2.");
		else await turn.say(`Written for “${reader}”: **the login-inator no longer hangs** after an hour, however many tabs are open.`);
	});
	void team.run("irving", async turn => {
		await turn.steps(["Search", "oauth client library single flight refresh", 3500, "3 good matches"], ["Read", "the docs of three of them", 3500, "refresh, rotation, reuse"], ["Read", "their tests for expired tokens", 3000, "2 of 3 have one"]);
		await turn.say("Compared three. Two of them share one refresh between requests:", { table: [["Login-inator", "Shares a refresh", "Tests it"], ["A", "yes", "yes"], ["B", "yes", "yes"], ["C", "no", "no"]] }, "I'd copy how A does it.");
	});
}

// ─── What they do with a message ─

const SLOW = "The sign-up page takes 4 s to open. Find out why and fix it.";
const EVERY = "Every weekday at 9, check my projects for failing tests";

/** For anything the script doesn't know: said as it is, no pretending. */
const honest = (what: string): string => `This is a demo and I only know my lines, so nothing real happened there. In your omp ${what}`;

type Job = (turn: Turn, text: string) => Promise<void>;

function slowPage(team: Team): void {
	const measured = team.run("irving", async turn => {
		turn.line("Monogram messaged Irving", "What does the sign-up page load, and what of it is slow?");
		await turn.steps(["Browser", "localhost:3000/sign-up", 1800, "214 requests, 4.1 s"], ["Read", "src/pages/sign-up.tsx", 1200, "countries.map(country => <Flag …/>)"]);
		await turn.say("214 requests, and 211 of them are **flags for the country list**, one by one.");
	});
	const fixed = team.run("carl", async turn => {
		turn.line("Monogram messaged Carl", "The sign-up page takes 4 s to open. Write a test for it, then fix it.");
		await turn.steps(["Read", "src/pages/sign-up.tsx", 1200, "countries.map(country => <Flag …/>)"], ["Write", "test/sign-up.test.ts", 1500, "expect(requests).toBeLessThan(10)"], ["Edit", "src/components/flag.tsx", 1800, "- <img src={`/flags/${code}.svg`} />\n+ <use href={`/flags.svg#${code}`} />"], ["Bash", "bun test", 2000, "23 pass\n0 fail"]);
		await turn.say("All flags now come in one file. The new test failed before and passes now, with the 22 others.");
	});
	void Promise.all([measured, fixed]).then(ends => {
		if (ends.includes("gone")) return;
		void team.run("monogram", async turn => {
			if (ends.includes("stopped")) return turn.say("You stopped part of this, so the sign-up page isn't finished. Say when it should go on.");
			turn.line("Irving answered", "214 requests, and 211 of them are flags for the country list, one by one.");
			turn.line("Carl answered", "All flags now come in one file. 23 tests pass.");
			await turn.say(
				"The sign-up page opens in **0.6 s** now. It asked for every country's flag one by one; Carl put them in one file.",
				{ bars: [{ label: "before", value: 100, text: "4.1 s", tone: "bad" }, { label: "after", value: 15, text: "0.6 s", tone: "good" }] },
				{ table: [["Check", "Before", "After"], ["Requests", "214", "3"], ["Tests", "22", "23"]] },
				"It is on `fix/sign-up`. Nothing is pushed until you say so.",
			);
		});
	});
}

function everyone(team: Team): string {
	const others = team.view().bots.filter(bot => bot.id !== "monogram");
	const at = (bot: Bot): string => (bot.ask ? (bot.ask.kind === "approval" ? `needs your OK: ${bot.ask.title.replace(`${bot.name} wants to `, "")}` : `asks: ${bot.ask.title}`) : bot.state === "working" ? "is working" : "is free");
	return others.map(bot => `**${bot.name}** ${at(bot)}`).join("\n");
}

const jobs: Record<string, Job> = {
	async monogram(turn, text) {
		const { team } = turn;
		if (/\b(every|daily|weekdays?|weekly|each (day|morning)|routine|schedule|remind)/i.test(text)) {
			const answer = await turn.ask({ kind: "approval", title: "Monogram wants to add a routine", detail: `Weekdays at 09:00, by Carl\n${text}`, options: ["Approve", "Deny"] });
			if (answer === "Deny") return turn.say("No routine then.");
			const { routines } = team.view();
			team.set({ routines: [...routines, { id: `r${routines.length + 1}`, bot: "carl", name: "Morning Check", task: text, when: "weekdays at 09:00", next: "Wed 09:00", on: true }] });
			await turn.steps(["Add routine", "Morning Check", 700, "weekdays at 09:00"]);
			return turn.say("Done. Carl does it at 9 with every terminal closed. It is under **Routines**, where you can pause it or run it now.");
		}
		if (/\b(who|every(one|body)|status|doing|progress|busy|working on)\b/i.test(text)) {
			await turn.steps(["Team", "", 700, everyone(team).replace(/\*\*/g, "")]);
			return turn.say(`Right now:\n${everyone(team)}`);
		}
		if (/\b(bots?|hire|recruit|teammates?|another agent|new agent)\b/i.test(text)) {
			await turn.say("Gladly. What is it called, and what is it for?");
			return team.set(team.view().sel === "monogram" ? { making: true } : {});
		}
		if (/^\W*(hi|hey|hello|yo|sup|good (morning|evening))\b/i.test(text)) return turn.say("Hello. Tell me what you want done, and I'll see who takes it. Or ask what everyone is doing.");
		if (/\b(slow|fix|bugs?|broken?|breaks?|crash\w*|errors?|fail\w*|hangs?|loads?|sign-?up)\b/i.test(text)) {
			const same = /sign-?up|slow/i.test(text);
			const waits = team.bot("carl")?.ask;
			await turn.say(`${same ? "" : "In this demo I can show you that with a slow sign-up page. "}Irving measures what is slow, Carl fixes it. I put it together.${waits ? "\nCarl waits for **your OK** on another job first: open the chat with Carl and answer." : ""}`);
			turn.send("irving", "What does the sign-up page load, and what of it is slow?");
			turn.send("carl", "The sign-up page takes 4 s to open. Write a test for it, then fix it.");
			return slowPage(team);
		}
		await turn.steps(["Team", "who could take this", 900, everyone(team).replace(/\*\*/g, "")]);
		await turn.say(honest("I'd split that up, hand it to the others and ask you only what is yours to decide. Here I can fix a slow page, set up a routine, or tell you what everyone is doing."));
	},
	async carl(turn, text) {
		if (/\b(what|how|show|change[ds]?|diff|explain|why)\b/i.test(text)) {
			await turn.steps(["Bash", "git diff main --stat", 900, " src/auth/refresh.ts   | 5 ++++-\n test/refresh.test.ts  | 18 ++++++++++++++++++"]);
			return turn.say("One line does it. The first request refreshes the token, the others wait for the same one:", { code: "refreshing ??= refresh(token).finally(() => (refreshing = undefined));\nconst fresh = await refreshing;" }, "The test opens 50 requests on an expired token. Before, 49 were refused.");
		}
		await turn.steps(["Read", "src/index.ts", 900, "export { login } from \"./auth\""], ["Edit", "src/index.ts", 1300, "+ // the fix would be here"], ["Bash", "bun test", 1600, "23 pass\n0 fail"]);
		await turn.say(honest("I'd work like that: read, change, run the tests, and ask before anything is pushed."));
	},
	async irving(turn, text) {
		if (/\b(sign-?in|log-?in|passkeys?|passwords?|compare|auth\w*)\b/i.test(text)) {
			await turn.steps(["Search", "passkeys vs magic links vs passwords", 1500, "9 results"], ["Read", "the passkey guide", 1300, "phishing resistant"], ["Read", "what people say after switching", 1300, "fewer support mails"]);
			return turn.say("Three ways to sign people in:", { table: [["Way", "Phishing", "Effort"], ["Passkeys", "safe", "medium"], ["Mail link", "mostly safe", "low"], ["Password", "at risk", "high, done well"]] }, "I'd take **passkeys**, with a mail link for whoever has none.");
		}
		await turn.steps(["Search", text.slice(0, 60), 1500, "a demo doesn't search"], ["Read", "the best three", 1500, ""]);
		await turn.say(honest("I'd search the web, read the sources and come back with links. I only look, I never change your files."));
	},
	async roger(turn, text) {
		if (/\b(post|tweet|announce\w*|mail|note|blog|shorter|draft|write)\b/i.test(text)) {
			await turn.steps(["Read", "CHANGELOG.md", 800, "## 2.4.1"], ["Write", "drafts/post.md", 1400, "42 words"]);
			return turn.say("Here is a short one:", "“Your login used to give up after an hour. **We gave it a talking-to.** The login-inator now renews itself once, for all your tabs. Update to 2.4.1.”", "Say who reads it and I'll change the tone.");
		}
		await turn.steps(["Read", "CHANGELOG.md", 900, "## 2.4.1"], ["Write", "drafts/announcement.md", 1400, ""]);
		await turn.say(honest("I'd write that up from what was really merged and ask who it is for."));
	},
};

/** Bots the visitor made. */
const newcomer: Job = async (turn, text) => {
	const me = turn.team.bot(turn.id);
	if (/\b(what|who|how|help|can you)\b/i.test(text)) return turn.say(`My job is: “${me?.role}”. In your omp I'd get a container of my own to try things in, my own long memory, and any model you like.`);
	await turn.steps(["Read", "character.md", 800, me?.role ?? ""], ["Bash", "ls", 900, "an empty, safe place to work"]);
	await turn.say(honest(`I'd get to work on that right away, as “${me?.role}”.`));
};

export const team = new Team(first, opening);

/** Says something in the open chat, as the user. */
export function send(text: string): void {
	const { sel } = team.view();
	team.set({ notice: undefined, list: false });
	team.put(sel, block.user(text));
	if (sel === ROOM) return void inGroup(text);
	const bot = team.bot(sel);
	if (!bot) return;
	if (bot.ask) team.put(sel, block.note(`${bot.name} reads this once you have answered below`));
	const other = team.view().bots.find(other => other.id !== sel && new RegExp(`(^|\\s)@${other.id}(?![\\p{L}\\p{N}_-])`, "iu").test(text));
	if (!other) return void team.run(sel, turn => (jobs[sel] ?? newcomer)(turn, text));
	const task = text.replace(new RegExp(`@${other.id}[,:]?\\s*`, "giu"), "").trim() || text;
	void team.run(sel, async turn => {
		await turn.say(`${other.name} can do that. I'll pass it on.${team.bot(other.id)?.ask ? ` ${other.name} waits for your answer first.` : ""}`);
		turn.send(other.id, task);
		void team
			.run(other.id, async turn => {
				turn.line(`${bot.name} messaged ${other.name}`, task);
				await (jobs[other.id] ?? newcomer)(turn, task);
			})
			.then(end => {
				if (end !== "done") return;
				void team.run(sel, async turn => {
					turn.line(`${other.name} answered`, team.bot(other.id)?.line ?? "");
					await turn.say(`${other.name} is done. The whole answer is in the chat with ${other.name}.`);
				});
			});
	});
}

const GROUP: Record<string, (text: string) => string> = {
	monogram: () => "I'll keep the list. Carl first, then Irving checks, and Roger tells everyone.",
	carl: text => (/ship|release|out|today|week/i.test(text) ? "From me: **2.4.1 can go** as soon as pull request 128 is merged. All tests pass." : "I can take it. I'd start with a test that shows it."),
	irving: text => (/ship|release|out|today|week/i.test(text) ? "I read the issues from this week. Nothing in there should hold it back." : "I'll look up how others solved it and put the links here."),
	roger: text => (/ship|release|out|today|week/i.test(text) ? "The note is ready. **Say the word and I announce it.**" : "Once it works I'll write the announcement. With confetti."),
};

/** The members answer one after another; those named with an `@` alone, if there are any. */
async function inGroup(text: string): Promise<void> {
	const members = ["monogram", "carl", "irving", "roger"];
	const named = members.filter(id => new RegExp(`@${id}\\b`, "i").test(text));
	for (const id of named.length ? named : members) {
		if (team.bot(id)?.ask) {
			team.put(ROOM, block.note(`${team.name(id)} waits for your answer in its own chat`));
			continue;
		}
		const end = await team.run(id, async turn => {
			team.room({ writing: id });
			await turn.wait(900);
			await turn.sayIn(ROOM, GROUP[id]!(text));
			team.room({ writing: undefined });
		});
		if (end === "gone") return;
	}
	team.put(ROOM, block.note("Everyone has answered"));
}

/** The form for a new bot was sent. */
export function hire(name: string, role: string): boolean {
	const bot = team.hire(name, role);
	if (!bot) return false;
	team.open(bot.id);
	void team.run(bot.id, async turn => {
		await turn.steps(["Set up space", "Kiri container", 2400, "ready in 2.4 s"]);
		await turn.say(`Hello, I'm **${bot.name}**. My job: “${bot.role}”. I have a container of my own now, so nothing of yours can break. What's first?`);
	});
	return true;
}

export function toggleRoutine(id: string): void {
	const { routines } = team.view();
	team.set({ routines: routines.map(routine => (routine.id === id ? { ...routine, on: !routine.on } : routine)) });
}

const FOUND: Record<string, Part[]> = {
	r1: ["Three matter today: **#131** sign-up is slow, **#129** dark mode forgets itself, **#126** a typo in the mayor's name."],
	r2: ["All 23 tests pass on `main`. At night I'd keep quiet about that."],
	r3: ["Two things were merged since the last note. Both are in the draft."],
};

export function runRoutine(id: string): void {
	const routine = team.view().routines.find(routine => routine.id === id);
	if (!routine) return;
	const name = team.name(routine.bot);
	team.set({ notice: undefined, news: `${routine.name} is running` });
	void team.run(routine.bot, async turn => {
		turn.line(`${routine.name}, routine`, routine.task);
		await turn.steps(["Bash", id === "r1" ? "gh issue list" : id === "r3" ? "git log --merges" : "bun test", 2200, "done"]);
		await turn.say(...(FOUND[id] ?? ["All of your projects pass their tests this morning."]));
	});
	if (team.bot(routine.bot)?.ask) team.set({ notice: `${name} runs it once you have answered ${name}'s question` });
}

/** What the box takes that starts with a slash. */
export const commands = [
	{ id: "/new", note: "Start a new conversation; the old one stays in omp" },
	{ id: "/stop", note: "Stop what it is doing" },
	{ id: "/model", note: "Which model it runs on" },
	{ id: "/access", note: "What it may do without asking: ask, read, full" },
];

/** Runs `text` if it is a command. */
export function command(text: string): boolean {
	const [name, ...rest] = text.split(/\s+/);
	if (!commands.some(command => command.id === name)) return false;
	const { sel, logs } = team.view();
	const bot = team.bot(sel);
	const value = rest.join(" ");
	const refuse = (why: string): true => (team.set({ notice: why }), true);
	team.set({ notice: undefined });
	if (!bot) return refuse(`${name} is for a chat with one bot`);
	if (name === "/stop") team.stop(sel);
	else if (name === "/new") {
		if (bot.state !== "ready") return refuse(`${bot.name} is in the middle of something. /stop ends that`);
		team.set({ logs: { ...logs, [sel]: [] } });
		team.change(sel, { line: bot.role });
	} else if (name === "/model") {
		if (!value) return refuse("Write /model and the name of one, for example /model gemini-4-neon");
		team.change(sel, { runs: value.slice(0, 40) });
	} else {
		const may = { ask: "asks first", read: "read only", full: "full access" }[value];
		if (!may) return refuse("Write /access ask, /access read or /access full");
		team.change(sel, { may });
	}
	return true;
}

export interface Suggestion {
	label: string;
	/** What is said in `chat`; without one, that chat is opened. */
	text?: string;
	chat: string;
}

const LINES: Suggestion[] = [
	{ chat: "monogram", label: "Fix a slow page", text: SLOW },
	{ chat: "monogram", label: "What is everyone doing?", text: "What is everyone doing right now?" },
	{ chat: "monogram", label: "Check my tests every morning", text: EVERY },
	{ chat: "carl", label: "What did you change?", text: "What did you change?" },
	{ chat: "irving", label: "Compare ways to sign in", text: "Compare a few ways to sign people in" },
	{ chat: "roger", label: "Write a post about it", text: "Write a short post about the login fix" },
	{ chat: ROOM, label: "Can we ship this week?", text: "Can 2.4.1 ship this week?" },
];

/** What there is to try from here: first whoever waits for an answer, then things to say in this chat, else to Monogram. */
export function suggestions({ sel, bots, used }: View): Suggestion[] {
	const waiting = bots.find(bot => bot.ask && bot.id !== sel);
	const left = LINES.filter(line => !used.includes(line.label));
	const here = left.filter(line => line.chat === sel);
	const asked = bots.find(bot => bot.id === sel)?.ask !== undefined;
	return [
		...(waiting ? [{ chat: waiting.id, label: waiting.ask?.kind === "approval" ? `${waiting.name} needs your OK` : `${waiting.name} has a question` }] : []),
		...(asked ? [] : here.length ? here : left.filter(line => line.chat === "monogram")),
	].slice(0, 3);
}

export function take({ chat, label, text }: Suggestion): void {
	team.open(chat);
	if (!text) return;
	team.set({ used: [...team.view().used, label] });
	send(text);
}

export { ROUTINES };
