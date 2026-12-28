/** The whole engine, end to end: a real headless omp, a real socket, and a model that does as it is told. */
import { afterAll, beforeAll, describe, expect, setDefaultTimeout, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Subprocess } from "bun";
import type { Client as ClientType } from "../src/client";
import type { BotView, News, Ops, TeamView } from "../src/engine/protocol";
import { fakeModel } from "./model";
import { type Block, blocksOf, roomBlocks } from "../src/ui/blocks";
import { jpeg, marksIn, png } from "./photo";

setDefaultTimeout(20_000);
// Container apps share the user's home, not the system's temp folder.
const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.homedir(), ".ompa-test-")));
process.env.PI_CODING_AGENT_DIR = dir;
// After the folder is set: omp reads it once.
const { Client } = await import("../src/client");
const { root, botHome, socketPath, spaceDir } = await import("../src/engine/paths");
const { Space } = await import("../src/engine/space");
const { Browser } = await import("../src/engine/browse");
const model = fakeModel();
const omp = Bun.which("omp");
if (!omp) throw new Error("These tests need omp on PATH");

let engine: Subprocess<"pipe", "ignore", "pipe"> | undefined;
let client: ClientType;
let team: TeamView;
const news: News[] = [];

async function until<T>(what: string, check: () => T | undefined | false | null, ms = 15_000): Promise<T> {
	const deadline = Date.now() + ms;
	for (;;) {
		const value = check();
		if (value) return value;
		if (Date.now() > deadline) throw new Error(`Timed out: ${what}\n${JSON.stringify(team, null, 1)}`);
		await Bun.sleep(15);
	}
}

const onNews = (item: News) => {
	news.push(item);
	if (item.ev === "team") team = item.team;
};

async function start(extra: Record<string, string> = {}): Promise<void> {
	engine = Bun.spawn([omp!, "--mode", "rpc", "--no-ui", "--no-session", "--no-extensions", "-e", path.join(import.meta.dir, "../src/engine/index.ts")], {
		cwd: dir,
		env: { ...process.env, PI_CODING_AGENT_DIR: dir, OMP_DAEMON_DIR: path.join(dir, "daemon"), OMPA_ENGINE: "1", CI: "1", ...extra }, // CI: omp then leaves the user's keychain alone
		stdin: "pipe",
		stdout: "ignore",
		stderr: "pipe",
	});
	const found = await (async () => {
		for (let i = 0; i < 400; i++) {
			const found = await Client.connect(onNews, () => {});
			if (found) return found;
			await Bun.sleep(50);
		}
		throw new Error(`The engine did not start: ${await new Response(engine!.stderr).text()}`);
	})();
	client = found;
	team = (await client.ask("hello", { protocol: 1, build: "test" })).team;
}

const bot = (name: string): BotView => {
	const found = team.bots.find(bot => bot.name === name);
	if (!found) throw new Error(`No ${name}`);
	return found;
};
const rested = (name: string, line: string) => until(`${name} says ${line}`, () => bot(name).state === "ready" && bot(name).line.includes(line));
const asks = (name: string) => until(`${name} asks`, () => bot(name).asks[0]);
const add = async (bots: Ops["createBots"][0]["bots"]) => {
	const ids = await client.ask("createBots", { bots: bots.map(bot => ({ place: "computer", ...bot })) });
	await until("on the team", () => ids.every(id => team.bots.some(bot => bot.id === id)));
};
/** Has a bot call a tool, and returns what its model read back. */
const call = async (name: string, tool: string, args: object, answer?: string): Promise<string> => {
	const from = model.seen.length;
	await client.ask("send", { to: bot(name).id, text: `do ${tool} ${JSON.stringify(args)}` });
	if (answer) await client.ask("answer", { ask: (await asks(name)).id, value: answer });
	await until(`${name} is done with ${tool}`, () => model.seen.length >= from + 2 && bot(name).state === "ready", 60_000);
	return model.seen[from + 1] ?? "";
};
const texts = async (to: string) => JSON.stringify((await client.ask("history", { to })).items);
/** What ompa in Tern has of a chat, from the feed alone. */
class Tern {
	from = news.length;
	#chat = "";
	open(chat: string): Promise<null> {
		this.#chat = chat;
		return client.ask("watch", { to: chat, blocks: true });
	}
	get blocks(): Block[] {
		const out: Block[] = [];
		for (const item of news.slice(this.from)) {
			if (item.ev !== "feed" || item.chat !== this.#chat) continue;
			out.length = item.total;
			for (const { i, block } of item.items) out[i] = block;
		}
		return out;
	}
}

beforeAll(async () => {
	fs.writeFileSync(path.join(dir, "config.yml"), "setupVersion: 3\nmodelRoles:\n  default: fake/echo\n  smol: fake/echo\n");
	fs.writeFileSync(
		path.join(dir, "models.yml"),
		`providers:\n  fake:\n    baseUrl: http://127.0.0.1:${model.port}/v1\n    apiKey: none\n    api: openai-completions\n    models:\n      - id: echo\n        name: Echo\n        input: [text, image]\n        contextWindow: 128000\n        maxTokens: 4096\n`,
	);
	await start();
	await client.ask("edit", { bot: "monogram", place: "computer" });
}, 40_000);

afterAll(async () => {
	client?.close();
	engine?.kill();
	await engine?.exited;
	model.stop();
	fs.rmSync(dir, { recursive: true, force: true });
});

describe("a bot", () => {
	test("starts as Monogram alone and answers", async () => {
		expect(team.bots.map(b => b.name)).toEqual(["Monogram"]);
		await client.ask("send", { to: "monogram", text: "say hello there" });
		await rested("Monogram", "hello there");
		expect(bot("Monogram").unread).toBe(1);
		expect(model.systems.at(-1)).toContain("You are Monogram");
	});

	test("keeps its chat as an ordinary omp session", async () => {
		const page = await client.ask("history", { to: "monogram" });
		expect(page.items.map(entry => entry.type)).toEqual(["message", "message"]);
		const files = [...new Bun.Glob("**/*.jsonl").scanSync(path.join(dir, "sessions"))];
		expect(files.length).toBe(1);
	});

	test("the list shows a reply's words without their marks", async () => {
		await client.ask("send", { to: "monogram", text: "say # **Done**: see [the `plan`](https://a.b/c), 2 * 3 is 6" });
		await until("the line", () => bot("Monogram").line === "Done: see the plan, 2 * 3 is 6");
	});

	test("streams to who watches, and watching marks it read", async () => {
		await client.ask("watch", { to: "monogram" });
		await until("read", () => bot("Monogram").unread === 0);
		news.length = 0;
		await client.ask("send", { to: "monogram", text: "slow 80 one two three four" });
		await rested("Monogram", "one two three four");
		const kinds = news.map(item => item.ev);
		expect(kinds.filter(kind => kind === "partial").length).toBeGreaterThan(2);
		expect(kinds.filter(kind => kind === "entry").length).toBe(2);
		expect(bot("Monogram").unread).toBe(0);
		await client.ask("watch", { to: null });
	});

	test("a screen that takes blocks gets the chat as omp's screen draws it, live", async () => {
		const screen = new Tern();
		await screen.open("monogram");
		expect(screen.blocks.map(block => block.kind).slice(0, 2)).toEqual(["user", "say"]);
		await client.ask("send", { to: "monogram", text: "slow 80 five six seven eight" });
		await until("a reply under way", () => screen.blocks.some(block => block.kind === "say" && block.live));
		await rested("Monogram", "five six seven eight");
		await until("the whole reply", () => screen.blocks.some(block => block.kind === "say" && !block.live && block.text.includes("seven eight")));
		const { items } = await client.ask("history", { to: "monogram", limit: 1000 });
		await until("the same chat", () => Bun.deepEquals(screen.blocks, blocksOf(items, null, new Map(), "Monogram", true)));
		// omp's own entries are not sent too.
		expect(news.slice(screen.from).filter(item => item.ev === "entry" || item.ev === "partial")).toEqual([]);
		await client.ask("watch", { to: null });
	});

	test("a chat that is followed streams too, and stays unread", async () => {
		const screen = new Tern();
		await client.ask("follow", { to: ["monogram", "nobody"] });
		await screen.open("monogram");
		await client.ask("watch", { to: null });
		const { unread } = bot("Monogram");
		const from = news.length;
		await client.ask("send", { to: "monogram", text: "slow 60 nine ten eleven" });
		await until("a word of it", () => screen.blocks.some(block => block.kind === "say" && block.live));
		await rested("Monogram", "nine ten eleven");
		await until("all of it", () => screen.blocks.some(block => block.kind === "say" && !block.live && block.text.includes("ten eleven")));
		await until("unread", () => bot("Monogram").unread === unread + 1);
		expect(news.slice(from).some(item => item.ev === "tell" && item.what === "done")).toBe(true);
		await client.ask("follow", { to: [] });
		const end = news.length;
		await client.ask("send", { to: "monogram", text: "say quiet" });
		await rested("Monogram", "quiet");
		expect(news.slice(end).filter(item => item.ev !== "team" && item.ev !== "tell")).toEqual([]);
	});

	test("pages back through its history without gaps or repeats", async () => {
		const all = (await client.ask("history", { to: "monogram" })).items.map(entry => entry.id);
		const got: string[] = [];
		let before: string | undefined;
		for (;;) {
			const page = await client.ask("history", { to: "monogram", limit: 3, ...(before ? { before } : {}) });
			got.unshift(...page.items.map(entry => entry.id));
			before = page.items[0]?.id;
			if (!page.more) break;
		}
		expect(got).toEqual(all);
	});

	test("says when the model refuses, and works afterwards", async () => {
		await client.ask("send", { to: "monogram", text: "fail" });
		await rested("Monogram", "refused by the test");
		await client.ask("send", { to: "monogram", text: "say better now" });
		await rested("Monogram", "better now");
	});

	test("stops when told", async () => {
		await client.ask("send", { to: "monogram", text: `slow 200 ${"word ".repeat(60)}` });
		await until("working", () => bot("Monogram").state === "working");
		await Bun.sleep(400);
		await client.ask("stop", { to: "monogram" });
		await until("rested", () => bot("Monogram").state === "ready", 5000);
	});
});

describe("permissions", () => {
	const write = (file: string) => `do write ${JSON.stringify({ path: file, content: "hi" })}`;

	test("a change waits for a yes; a no leaves nothing", async () => {
		const file = path.join(botHome("monogram"), "a.txt");
		await client.ask("send", { to: "monogram", text: write(file) });
		const ask = await asks("Monogram");
		expect(ask.body.kind).toBe("approval");
		expect(ask.toolCallId).toBeTruthy();
		expect(fs.existsSync(file)).toBe(false);
		expect(await client.ask("answer", { ask: ask.id, value: "deny" })).toBe(true);
		await until("rested", () => bot("Monogram").state === "ready");
		expect(fs.existsSync(file)).toBe(false);
		await client.ask("send", { to: "monogram", text: write(file) });
		const again = await asks("Monogram");
		await client.ask("answer", { ask: again.id, value: "once" });
		await until("written", () => fs.existsSync(file));
		// The second of two screens to answer is told so.
		expect(await client.ask("answer", { ask: again.id, value: "deny" })).toBe(false);
		await until("rested", () => bot("Monogram").state === "ready");
	});

	test("an odd answer is a no", async () => {
		const file = path.join(botHome("monogram"), "odd.txt");
		await client.ask("send", { to: "monogram", text: write(file) });
		await client.ask("answer", { ask: (await asks("Monogram")).id, value: { yes: true } });
		await until("rested", () => bot("Monogram").state === "ready");
		expect(fs.existsSync(file)).toBe(false);
	});

	test("a read-only bot is refused without asking", async () => {
		await add([{ name: "Irving", role: "Looks things up", access: "read" }]);
		const file = path.join(dir, "irving.txt");
		await client.ask("send", { to: "irving", text: write(file) });
		await rested("Irving", "done:");
		expect(bot("Irving").asks).toEqual([]);
		expect(fs.existsSync(file)).toBe(false);
	});

	test("a full-access bot doesn't ask, and changing it counts from the next turn", async () => {
		await client.ask("edit", { bot: "irving", access: "full" });
		const file = path.join(botHome("irving"), "b.txt");
		await client.ask("send", { to: "irving", text: write(file) });
		await until("written", () => fs.existsSync(file));
		await client.ask("edit", { bot: "irving", access: "read" });
	});

	test("omp's own question form reaches the screen and its answer the bot", async () => {
		const html = '<form><fieldset><legend>Which?</legend><label><input type="radio" name="pick" value="a" checked>A</label><label><input type="radio" name="pick" value="b">B</label></fieldset></form>';
		await client.ask("send", { to: "monogram", text: `do ask ${JSON.stringify({ html, i: "Asking" })}` });
		const ask = await asks("Monogram");
		expect(ask.body.kind).toBe("form");
		await client.ask("answer", { ask: ask.id, value: { data: { pick: "b" } } });
		await until("rested", () => bot("Monogram").state === "ready");
		expect(model.seen.at(-1)).toContain('"b"');
	});
});

describe("what the team learns", () => {
	test("a skill one bot saves, another reads, and it is in its instructions", async () => {
		await add([{ name: "Vanessa", role: "Writes things up" }]);
		expect(await call("Monogram", "skill_save", { name: "Release Notes!", about: "Before writing\nrelease notes", text: "Lead with what changed." })).toContain("`release-notes`");
		expect(await call("Vanessa", "skill_read", { name: "release-notes" })).toBe("Lead with what changed.");
		expect(model.systems.at(-1)).toContain("- `release-notes`: Before writing release notes");
		expect(await call("Vanessa", "skill_read", { name: "../../team" })).toContain("There is no skill called");
	});

	test("a tool shows its script and asks on the user's computer, and gets its input whole", async () => {
		const script = 'printf "%s|" "$IN_WHO" "$IN_COUNT"; pwd';
		expect(await call("Monogram", "tool_save", { name: "greet", about: "Greets", input: [{ name: "who", about: "a name" }, { name: "count", about: "a number" }], script })).toContain("`greet`");
		await client.ask("send", { to: "vanessa", text: `do my_tool ${JSON.stringify({ name: "greet", input: { who: "$(id) it's \"me\"", count: 2 } })}` });
		const ask = await asks("Vanessa");
		expect(ask.body.kind === "approval" && ask.body.prompt.full).toContain(script);
		await client.ask("answer", { ask: ask.id, value: "once" });
		await until("rested", () => bot("Vanessa").state === "ready");
		expect(model.seen.at(-1)).toBe(`$(id) it's "me"|2|${botHome("vanessa")}`);
	});

	test("even a bot with full access asks before it runs one there", async () => {
		await client.ask("edit", { bot: "vanessa", access: "full" });
		expect(await call("Vanessa", "my_tool", { name: "greet" }, "deny")).not.toContain(botHome("vanessa"));
	});

	test("a failing tool says so, and an input it doesn't have is refused", async () => {
		await call("Monogram", "tool_save", { name: "broken", about: "Fails", script: "echo half; exit 3" });
		expect(await call("Vanessa", "my_tool", { name: "broken" }, "once")).toMatch(/half\n\[Exit code 3/);
		expect(await call("Vanessa", "my_tool", { name: "greet", input: { path: "/x" } }, "once")).toContain("no input called path");
	});

	test("it asks first, or learns nothing, as the user has it set", async () => {
		await client.ask("edit", { bot: "vanessa", access: "read" });
		await client.ask("settings", { learn: "ask" });
		const item = { name: "secret plan", about: "Never", text: "Do it at noon" };
		await client.ask("send", { to: "vanessa", text: `do skill_save ${JSON.stringify(item)}` });
		const ask = await asks("Vanessa");
		expect(ask.body.kind === "approval" && ask.body.prompt.full).toContain("Do it at noon");
		await client.ask("answer", { ask: ask.id, value: "deny" });
		await until("rested", () => bot("Vanessa").state === "ready");
		await client.ask("settings", { learn: "off" });
		expect(await call("Vanessa", "skill_save", item)).toContain("turned learning off");
		await client.ask("settings", { learn: null });
		expect((await client.ask("learned", {})).some(({ name }) => name === "secret-plan")).toBe(false);
	});

	test("the user sees it all and can have it forgotten", async () => {
		expect((await client.ask("learned", {})).map(({ kind, name, by }) => `${kind} ${name} ${by}`)).toEqual(["skill release-notes Monogram", "tool greet Monogram", "tool broken Monogram"]);
		const left = await client.ask("learned", { forget: [{ kind: "tool", name: "broken" }] });
		expect(left.map(({ name }) => name)).toEqual(["release-notes", "greet"]);
		await client.ask("remove", { id: "vanessa" });
	});
});

describe("between bots", () => {
	test("a message is answered and the answer wakes the sender", async () => {
		await add([{ name: "Carl", role: "Fixes bugs" }]);
		await client.ask("send", { to: "monogram", text: `do bot_message ${JSON.stringify({ to: "@carl", text: "say the cause is a trailing space" })}` });
		await until("the answer came back", () => model.seen.some(text => text.includes("Carl answered your message") && text.includes("trailing space")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		expect(await texts("carl")).toContain('"kind":"mail"');
		expect(await texts("monogram")).toContain('"kind":"answer"');
		// Work for another bot is not news for the user.
		expect(bot("Carl").unread).toBe(0);
	});

	test("a bot waits for the bot it asked before it answers", async () => {
		const inner = `do bot_message ${JSON.stringify({ to: "irving", text: "say forty-two" })}`;
		const before = model.seen.length;
		await client.ask("send", { to: "monogram", text: `do bot_message ${JSON.stringify({ to: "carl", text: inner })}` });
		await until("Monogram hears once", () => model.seen.slice(before).some(text => text.includes("Carl answered your message")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		const seen = model.seen.slice(before);
		expect(seen.filter(text => text.includes("Carl answered your message")).length).toBe(1);
		expect(seen.findIndex(text => text.includes("Irving answered your message"))).toBeLessThan(seen.findIndex(text => text.includes("Carl answered your message")));
	});

	test("the failure of one reaches the other", async () => {
		await client.ask("send", { to: "monogram", text: `do bot_message ${JSON.stringify({ to: "carl", text: "fail" })}` });
		await until("told", () => model.seen.some(text => text.includes("Carl could not answer") && text.includes("refused by the test")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
	});

	test("they stop after so many messages in a row", async () => {
		await client.ask("settings", { hops: 1 });
		const inner = `do bot_message ${JSON.stringify({ to: "irving", text: "say hi" })}`;
		await client.ask("send", { to: "monogram", text: `do bot_message ${JSON.stringify({ to: "carl", text: inner })}` });
		await until("refused", () => model.seen.some(text => text.includes("messages in a row")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		await client.ask("settings", { hops: null });
	});

	test("they don't at all once the user has turned it off", async () => {
		await client.ask("settings", { talk: false });
		expect(await call("Monogram", "bot_message", { to: "@carl", text: "say hi" })).toContain("turned off messages between bots");
		await client.ask("settings", { talk: null });
	});

	test("a new bot starts as the settings say, and a bad change alters none of them", async () => {
		await expect(client.ask("settings", { steps: 5, bot_access: "all" as "ask" })).rejects.toThrow("bot_access can't be");
		expect(team.settings.steps).toBe(3);
		expect(await client.ask("settings", { steps: 99, bot_access: "read", bot_place: "computer", bot_effort: " low " })).toMatchObject({ steps: 12, bot_effort: "low" });
		await client.ask("createBots", { bots: [{ name: "Balthazar", role: "Tries things" }] });
		await until("on the team", () => team.bots.some(({ id }) => id === "balthazar"));
		expect(bot("Balthazar")).toMatchObject({ access: "read", place: "computer", effort: "low" });
		expect(bot("Balthazar").model).toBeUndefined();
		await client.ask("remove", { id: "balthazar" });
		await client.ask("settings", { bot_access: null, bot_place: null, bot_effort: null, steps: 4 });
	});

	test("a bot adds bots after one yes for all of them", async () => {
		const bots = [{ name: "Roger", job: "Writes release notes", voice: "Short and dry" }, { name: "Review", job: "Looks for security holes", access: "read" }];
		await client.ask("settings", { bot_place: "computer", bot_access: "full" });
		await client.ask("send", { to: "monogram", text: `do bot_create ${JSON.stringify({ bots })}` });
		const ask = await asks("Monogram");
		// All of what is allowed, and in words.
		if (ask.body.kind !== "approval") throw new Error("Not an approval");
		expect(ask.body.title).toBe("Monogram wants to add bots");
		expect(ask.body.prompt.full).toEndWith("\nRoger: Writes release notes\n  Asks before changes, in a space of its own\n  Character: Short and dry\nReview: Looks for security holes\n  Read only, in a space of its own");
		expect(team.bots.length).toBe(3);
		await client.ask("answer", { ask: ask.id, value: "once" });
		await until("added", () => team.bots.length === 5);
		// One made by a bot never starts out among the user's files, even when the user's own bots do.
		expect([bot("Roger"), bot("Review")].map(({ place, access }) => [place, access])).toEqual([["space", "ask"], ["space", "read"]]);
		await client.ask("settings", { bot_place: null, bot_access: null });
		for (const id of ["roger", "review"]) await client.ask("edit", { bot: id, place: "computer" });
		expect(bot("Review").access).toBe("read");
		await until("rested", () => bot("Monogram").state === "ready");
	});

	test("names are checked, and a bad one adds none of the list", async () => {
		await expect(add([{ name: "Fine", role: "x" }, { name: "carl", role: "x" }])).rejects.toThrow("already one called");
		await expect(add([{ name: "everyone", role: "x" }])).rejects.toThrow("already means");
		await expect(add([{ name: "../..", role: "x" }])).rejects.toThrow("letters or digits");
		expect(team.bots.length).toBe(5);
	});
});

describe("groups", () => {
	test("members answer in turn, and a tag calls only its bot", async () => {
		const room = await client.ask("createRoom", { name: "Coupon Fix", topic: "", members: ["carl", "roger"] });
		await client.ask("send", { to: room, text: "say I am in" });
		const lines = async () => (await client.ask("lines", { to: room })).items;
		await until("both wrote", () => team.rooms[0]?.line.startsWith("Roger"));
		expect((await lines()).map(line => line.by)).toEqual(["You", "Carl", "Roger"]);
		const before = model.seen.length;
		await client.ask("send", { to: room, text: "@carl say only me" });
		await until("Carl wrote", () => team.rooms[0]?.line === "Carl: only me");
		await Bun.sleep(300);
		expect((await lines()).length).toBe(5);
		expect(model.seen.length - before).toBe(1);
	});

	test("a screen that takes blocks gets a group's lines", async () => {
		const room = team.rooms[0];
		if (!room) throw new Error("No group");
		const screen = new Tern();
		await screen.open(room.id);
		const { items } = await client.ask("lines", { to: room.id, limit: 1000 });
		expect(items.length).toBeGreaterThan(0);
		expect(screen.blocks).toEqual(roomBlocks(items));
		await client.ask("watch", { to: null });
	});

	test("PASS is not posted", async () => {
		const room = team.rooms[0]!.id;
		await client.ask("send", { to: room, text: "@roger say PASS" });
		await until("rested", () => model.seen.at(-1)?.includes("say PASS") && bot("Roger").state === "ready");
		expect((await client.ask("lines", { to: room })).items.at(-1)?.by).toBe("You");
	});
});

describe("tools a screen offers", () => {
	const start = {
		name: "worker_start", label: "Start workers", description: "Starts workers", asks: true,
		parameters: { type: "object", properties: { tasks: { type: "array", items: { type: "object", properties: { title: { type: "string" }, task: { type: "string" } } } } }, required: ["tasks"] },
	};
	const look = { name: "workers", label: "Workers", description: "Lists workers", asks: false, parameters: { type: "object", properties: {} } };
	const heard: News[] = [];
	let tern: ClientType;
	const called = (tool: string) => until(`a call of ${tool}`, () => heard.find((item): item is News & { ev: "call" } => item.ev === "call" && item.tool === tool));

	beforeAll(async () => {
		tern = (await Client.connect(item => heard.push(item), () => {}))!;
		await tern.ask("offer", { tools: [start, look], guide: "## Tabs\nHand work to tabs." });
	});

	test("a bot calls one, is told of it, and the screen answers", async () => {
		await client.ask("send", { to: "monogram", text: "do workers {}" });
		const call = await called("workers");
		expect(call).toMatchObject({ bot: "monogram", args: {} });
		await tern.ask("did", { id: call.id, text: "None are open" });
		await rested("Monogram", "None are open");
		expect(model.systems.at(-1)).toContain("Hand work to tabs.");
	});

	test("one that needs a yes shows all of what it would do, and reaches the screen only after that", async () => {
		heard.length = 0;
		await client.ask("send", { to: "monogram", text: `do worker_start ${JSON.stringify({ tasks: [{ title: "Fix cart", task: "Find it\nFix it" }] })}` });
		const ask = await asks("Monogram");
		expect(ask.body.kind === "approval" && ask.body.prompt.full).toEndWith("\ntasks 1\n  title: Fix cart\n  task:\n    Find it\n    Fix it");
		expect(heard.some(item => item.ev === "call")).toBe(false);
		await client.ask("answer", { ask: ask.id, value: "deny" });
		await until("rested", () => bot("Monogram").state === "ready");
		expect(heard.some(item => item.ev === "call")).toBe(false);
	});

	test("the answer to another bot waits for what goes on", async () => {
		heard.length = 0;
		const from = model.seen.length;
		const answered = () => model.seen.slice(from).find(text => text.includes("Carl answered your message"));
		await client.ask("send", { to: "monogram", text: `do bot_message ${JSON.stringify({ to: "@carl", text: `do worker_start ${JSON.stringify({ tasks: [{ title: "T", task: "t" }] })}` })}` });
		await client.ask("answer", { ask: (await asks("Carl")).id, value: "once" });
		await tern.ask("did", { id: (await called("worker_start")).id, text: "w1 has it", goes: ["w1"] });
		await rested("Carl", "w1 has it");
		await Bun.sleep(300);
		expect(answered()).toBeUndefined();
		await tern.ask("wake", { bot: "carl", about: "w1", name: "T ended its turn", text: "All green", prompt: "say the worker is done and it holds" });
		await until("the answer", answered);
		expect(answered()).toContain("it holds");
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		const { items } = await client.ask("history", { to: "carl", limit: 1000 });
		expect(blocksOf(items, null, new Map(), "Carl", true).some(block => block.kind === "mail" && block.mail.kind === "news" && block.mail.text === "All green")).toBe(true);
	});

	test("stopping the bot tells the screen, and a screen that leaves ends what it was asked", async () => {
		heard.length = 0;
		await client.ask("send", { to: "monogram", text: "do workers {}" });
		const { id } = await called("workers");
		await client.ask("stop", { to: "monogram" });
		await until("told", () => heard.some(item => item.ev === "uncall" && item.id === id));
		await until("rested", () => bot("Monogram").state === "ready");
		heard.length = 0;
		await client.ask("send", { to: "monogram", text: "do workers {}" });
		await called("workers");
		tern.close();
		await rested("Monogram", "went away");
		expect(await call("Monogram", "workers", {})).toContain("Tern is not open");
	});
});

describe("over a restart", () => {
	test("a routine asks once, is saved, and runs on demand", async () => {
		await client.ask("send", { to: "roger", text: `do routine_add ${JSON.stringify({ name: "Morning", task: "say good morning", at: "09:00", days: [1, 2] })}` });
		await client.ask("answer", { ask: (await asks("Roger")).id, value: "once" });
		const routine = await until("saved", () => team.routines[0]);
		expect(routine.next).toBeGreaterThan(Date.now());
		await until("rested", () => bot("Roger").state === "ready");
		await client.ask("routine", { id: routine.id, run: true });
		await rested("Roger", "good morning");
	});

	test("the user writes and changes a routine, and one that can't run is refused", async () => {
		const made = await client.ask("saveRoutine", { bot: "carl", task: " say it is time\nfor tea ", when: { every: 60 } });
		expect(made).toMatchObject({ name: "say it is time for tea", task: "say it is time\nfor tea", on: true });
		const later = await client.ask("saveRoutine", { id: made.id, bot: "carl", name: "Tea", task: "say tea", when: { at: "16:00", days: [6] } });
		expect(new Date(later.next).getDay()).toBe(6);
		await expect(client.ask("saveRoutine", { id: made.id, bot: "carl", task: "say tea", when: { at: "25:00", days: [1] } })).rejects.toThrow("Give a time");
		await expect(client.ask("saveRoutine", { bot: "carl", task: "say tea", when: { at: "10:00", days: [] } })).rejects.toThrow("at least one day");
		await until("in the list", () => team.routines.map(({ name }) => name).join() === "Morning,Tea");
		await client.ask("routine", { id: made.id, remove: true });
		await until("gone", () => team.routines.length === 1);
	});

	test("who leaves a group is not called there any more", async () => {
		const { id, members } = team.rooms[0]!;
		await client.ask("members", { room: id, members: [members[0]!] });
		await until("changed", () => team.rooms[0]!.members.length === 1);
		await expect(client.ask("members", { room: id, members: [] })).rejects.toThrow("1 to 8");
		await client.ask("members", { room: id, members });
		await until("back", () => team.rooms[0]!.members.length === members.length);
	});

	test("the team, the chats and unfinished work come back after a kill", async () => {
		await client.ask("send", { to: "carl", text: `slow 300 ${"word ".repeat(80)}` });
		await until("working", () => bot("Carl").state === "working");
		await Bun.sleep(700); // saved
		const chat = (await client.ask("history", { to: "monogram" })).items.map(entry => entry.id);
		client.close();
		engine!.kill("SIGKILL");
		await engine!.exited;
		await start();
		expect(team.bots.map(b => b.name)).toEqual(["Monogram", "Irving", "Carl", "Roger", "Review"]);
		expect(team.rooms.map(r => r.name)).toEqual(["Coupon Fix"]);
		expect(team.routines.length).toBe(1);
		expect(team.settings).toMatchObject({ steps: 4, hops: 10, learn: "auto" });
		expect((await client.ask("history", { to: "monogram" })).items.map(entry => entry.id)).toEqual(chat);
		await until("Carl went on", () => model.seen.some(text => text.includes("ompa stopped while you were at this")));
	}, 40_000);

	test("a second engine leaves the first alone", async () => {
		const second = Bun.spawn([omp, "--mode", "rpc", "--no-ui", "--no-session", "--no-extensions", "-e", path.join(import.meta.dir, "../src/engine/index.ts")], {
			cwd: dir, env: { ...process.env, PI_CODING_AGENT_DIR: dir, OMP_DAEMON_DIR: path.join(dir, "daemon"), OMPA_ENGINE: "1" }, stdin: "pipe", stdout: "ignore", stderr: "ignore",
		});
		expect(await second.exited).toBe(0);
		expect((await client.ask("hello", { protocol: 1, build: "test" })).pid).toBe(engine!.pid);
	}, 30_000);

	test("removing a bot puts its folder aside", async () => {
		await client.ask("remove", { id: "irving" });
		await until("gone", () => !team.bots.some(b => b.id === "irving"));
		const aside = fs.readdirSync(path.join(root(), "removed"));
		expect(aside.some(name => name.startsWith("irving-"))).toBe(true);
	});

	test("only the user can reach it", () => {
		expect(fs.statSync(socketPath()).mode & 0o077).toBe(0);
		expect(fs.statSync(path.join(root(), "team.json")).mode & 0o077).toBe(0);
	});
});

describe("a photo reaches the model without its hidden data", () => {
	/** What arrived since `from`: how many pictures, and what was still hidden in them. */
	const arrived = (from: number) => {
		const all = model.images.slice(from).flat();
		return { some: all.length > 0, hidden: all.flatMap(marksIn) };
	};
	const clean = { some: true, hidden: [] };
	const rest = () => until("Monogram rests", () => bot("Monogram").state === "ready");
	const allow = async () => client.ask("answer", { ask: (await asks("Monogram")).id, value: "once" });
	let photo: Buffer;

	beforeAll(async () => {
		photo = await jpeg();
		fs.mkdirSync(botHome("monogram"), { recursive: true });
		fs.writeFileSync(path.join(botHome("monogram"), "home.jpg"), photo);
	});

	test("sent by the user, and the saved chat has none either", async () => {
		const from = model.images.length;
		await client.ask("send", { to: "monogram", text: "say nice garden", images: [{ type: "image", data: photo.toBase64(), mimeType: "image/jpeg" }] });
		await rested("Monogram", "nice garden");
		expect(arrived(from)).toEqual(clean);
		const saved = [...new Bun.Glob("**/*").scanSync({ cwd: dir, absolute: true, onlyFiles: true })].filter(file => !file.startsWith(botHome("monogram")));
		expect(saved.filter(file => marksIn(fs.readFileSync(file)).includes("MAKER-MARK"))).toEqual([]);
	});

	test("one that can't be opened doesn't stop the message, and only what is no picture is refused", async () => {
		// Shows its size, but its pixels can't be read.
		const broken = await png();
		broken.fill(0x55, broken.indexOf("IDAT") + 4, broken.indexOf("IDAT") + 40);
		const sent = model.images.length;
		await client.ask("send", { to: "monogram", text: "say still nice", images: [{ type: "image", data: broken.toBase64(), mimeType: "image/png" }] });
		await rested("Monogram", "still nice");
		// omp leaves it out itself, and the chat goes on.
		expect(arrived(sent).hidden).toEqual([]);
		await client.ask("send", { to: "monogram", text: "say and on" });
		await rested("Monogram", "and on");
		await client.ask("fresh", { bot: "monogram" });
		const from = model.images.length;
		expect(client.ask("send", { to: "monogram", text: "say no", images: [{ type: "image", data: Buffer.from("Exif MAKER-MARK").toBase64(), mimeType: "image/jpeg" }] })).rejects.toThrow();
		await Bun.sleep(300);
		expect(model.images.length).toBe(from);
	});

	test("read by the bot", async () => {
		const from = model.images.length;
		await client.ask("send", { to: "monogram", text: `do read {"path":"home.jpg"}` });
		await until("a picture", () => arrived(from).some);
		await rest();
		expect(arrived(from)).toEqual(clean);
	});

	test("asked about with ?q=, and no copy stays behind", async () => {
		const from = model.images.length;
		const seen = model.seen.length;
		await client.ask("send", { to: "monogram", text: `do read {"path":"home.jpg?q=say a red wall"}` });
		await until("the question", () => model.seen.slice(seen).some(text => /red wall/.test(text) && !text.startsWith("do read")));
		await rested("Monogram", "done:");
		expect(arrived(from)).toEqual(clean);
		expect(fs.readdirSync(os.tmpdir()).filter(name => name.startsWith("ompa-picture-"))).toEqual([]);
	});

	test("named with @ in a message", async () => {
		await client.ask("fresh", { bot: "monogram" });
		const from = model.images.length;
		await client.ask("send", { to: "monogram", text: "look at @home.jpg\nsay seen it" });
		await until("a picture", () => arrived(from).some);
		await rest();
		expect(arrived(from)).toEqual(clean);
	});

	test("read by a helper the bot starts", async () => {
		await client.ask("fresh", { bot: "monogram" });
		const from = model.images.length;
		const task = `Look.\ndo read {"path":"${path.join(botHome("monogram"), "home.jpg")}"}`;
		await client.ask("send", { to: "monogram", text: `do task ${JSON.stringify({ i: "Looking", context: "None", tasks: [{ task, solutionSpace: "one" }] })}` });
		await Promise.race([allow().catch(() => {}), until("a picture", () => arrived(from).some)]);
		await until("a picture", () => arrived(from).some);
		expect(arrived(from)).toEqual(clean);
		await client.ask("stop", { to: "monogram" });
		await rest();
	}, 40_000);
});

describe("a secret", () => {
	const value = "sk-proj-Zx9Kq2mVb7Lw4Tn8Rd5Yh3Jc6Pf1Gs0";
	const files = () => [...new Bun.Glob("**/*").scanSync({ cwd: dir, absolute: true, onlyFiles: true, dot: true })].filter(file => fs.readFileSync(file).includes(value)).map(file => path.relative(dir, file));
	const rest = () => until("all rest", () => team.bots.every(b => b.state === "ready"));
	let id: string;

	test("is kept once, and named without giving it away", async () => {
		expect(await client.ask("secret", { value })).toBeNull();
		await expect(client.ask("secret", { value, keep: { name: value.slice(0, 20) } })).rejects.toThrow("gives the secret away");
		id = (await client.ask("secret", { value, keep: {} })) ?? "";
		expect(await client.ask("secret", { value })).toBe(id);
		expect(files()).toEqual([]);
	});

	test("reaches the command and never the model, the chat or the disk", async () => {
		await client.ask("edit", { bot: "monogram", access: "full" });
		const out = path.join(botHome("monogram"), "used.txt");
		await client.ask("watch", { to: "monogram" });
		news.length = 0;
		// With a full stop right after it, as in a sentence.
		const said = await call("Monogram", "bash", { command: `printf %s "@s:${id}" > ${out}; cat ${out}; echo; echo Used @s:${id}.` });
		expect(fs.readFileSync(out, "utf8")).toBe(value);
		expect(said).toMatch(/Used \$\$.+\$\$\./);
		expect(model.bodies.filter(body => body.includes(value))).toEqual([]);
		expect(JSON.stringify(news)).not.toContain(value);
		const chat = await texts("monogram");
		expect(chat).not.toContain(value);
		expect(chat).toContain(`Used @s:${id}.`);
		// The user sees where in their own message it stood.
		const blocks = blocksOf((await client.ask("history", { to: "monogram" })).items, null, new Map(), "Monogram", true);
		const mine = blocks.findLast(block => block.kind === "user");
		expect(mine?.kind === "user" && mine.text).toContain(`printf %s \\"@s:${id}\\"`);
		await client.ask("watch", { to: null });
		fs.rmSync(out);
		expect(files()).toEqual([]);
	});

	test("handed to another bot works there, and is no more readable", async () => {
		await client.ask("edit", { bot: "carl", access: "full" });
		const out = path.join(botHome("carl"), "used.txt");
		const inner = `do bash ${JSON.stringify({ command: `printf %s @s:${id} > ${out}` })}`;
		await client.ask("send", { to: "monogram", text: `do bot_message ${JSON.stringify({ to: "carl", text: inner })}` });
		await until("used", () => fs.existsSync(out) && fs.readFileSync(out, "utf8") === value);
		await rest();
		fs.rmSync(out);
		await Bun.sleep(400); // saved
		expect(files()).toEqual([]);
		expect(model.bodies.filter(body => body.includes(value))).toEqual([]);
	});

	test("is hidden in a group, in a routine and on the card that asks", async () => {
		const room = await client.ask("createRoom", { name: "Vault", members: ["carl"] });
		await client.ask("send", { to: room, text: `say the key is @s:${id}` });
		await until("written", () => team.rooms.find(r => r.id === room)?.line.startsWith("Carl"));
		expect((await client.ask("lines", { to: room })).items.at(-1)?.text).toBe(`the key is @s:${id}`);
		await client.ask("edit", { bot: "monogram", access: "ask" });
		await client.ask("send", { to: "monogram", text: `do routine_add ${JSON.stringify({ name: "Later", task: `say use @s:${id}`, every: 600 })}` });
		const ask = await asks("Monogram");
		expect(JSON.stringify(ask)).not.toContain(value);
		await client.ask("answer", { ask: ask.id, value: "once" });
		const routine = await until("saved", () => team.routines.find(r => r.name === "Later"));
		expect(routine.task).toBe(`say use @s:${id}`);
		await rest();
		await client.ask("routine", { id: routine.id, run: true });
		await rested("Monogram", `use @s:${id}`);
		await client.ask("routine", { id: routine.id, remove: true });
		await Bun.sleep(400);
		expect(files()).toEqual([]);
		expect(model.bodies.filter(body => body.includes(value))).toEqual([]);
	});

	test("saved under a name still works after a restart", async () => {
		const other = "ghp_Qw8Er5Ty2Ui9Op3As6Df1Gh4Jk7Lz0XcVb2N";
		expect(await client.ask("secret", { value: other, keep: { name: "Danville GitHub" } })).toBe("danville-github");
		expect(await client.ask("secrets", {})).toEqual(["danville-github"]);
		await expect(client.ask("secret", { value: `${other}x`, keep: { name: "danville-github" } })).rejects.toThrow("already another");
		await client.ask("edit", { bot: "monogram", access: "full" });
		const out = path.join(botHome("monogram"), "again.txt");
		await call("Monogram", "bash", { command: `printf %s @s:danville-github > ${out}` });
		expect(fs.readFileSync(out, "utf8")).toBe(other);
		await Bun.sleep(400);
		client.close();
		engine!.kill("SIGKILL");
		await engine!.exited;
		await start();
		// The model goes by what the chat shows it, and nobody names the secret again.
		fs.rmSync(out);
		await client.ask("send", { to: "monogram", text: "repeat" });
		await until("used again", () => fs.existsSync(out) && fs.readFileSync(out, "utf8") === other);
		await rest();
		await client.ask("edit", { bot: "monogram", access: "ask" });
	}, 40_000);
});

describe("in a space of its own", () => {
	const marker = "NOT-FOR-BOTS";
	const mine = path.join(dir, "mine.txt");
	/** A folder of the user's, where such folders may be. */
	const shared = fs.realpathSync(fs.mkdtempSync("/tmp/ompa-open-"));
	const files = () => spaceDir("norm");
	const run = (command: string) => call("Norm", "bash", { command });

	beforeAll(async () => {
		fs.writeFileSync(mine, marker);
		fs.writeFileSync(path.join(shared, "plan.txt"), "the plan");
		await add([{ name: "Norm", role: "Works in a box", place: "space" }]);
	});
	afterAll(async () => {
		if (team.bots.some(b => b.id === "norm")) await client.ask("remove", { id: "norm" });
		fs.rmSync(shared, { recursive: true, force: true });
	}, 60_000);

	test("it runs commands and keeps files there, without asking", async () => {
		expect(await run("echo $((40+2)) > a.txt && pwd && cat ~/a.txt")).toContain("42");
		expect(bot("Norm").where).toMatch(/container|sandbox/);
		expect(await call("Norm", "write", { path: "notes/b.txt", content: "one\ntwo\nthree\n" })).toContain("Written");
		expect(await call("Norm", "edit", { path: "~/notes/b.txt", old: "two", new: "2 & $1" })).toContain("1 place");
		expect(await call("Norm", "read", { path: "notes/b.txt:2-3" })).toBe("2 & $1\nthree\n");
		expect(await call("Norm", "edit", { path: "notes/b.txt", old: "four", new: "" })).toContain("not in the file");
		expect(fs.readFileSync(path.join(files(), "notes/b.txt"), "utf8")).toBe("one\n2 & $1\nthree\n");
		// Where omp looks for settings and git's configuration, nothing of the bot's ever is.
		expect(fs.readdirSync(botHome("norm"))).toEqual([]);
	}, 120_000);

	test("a tool another bot made runs in there, without asking", async () => {
		expect(await call("Norm", "my_tool", { name: "greet", input: { who: "Norm", count: 1 } })).toBe(`Norm|1|${botHome("norm")}`);
	}, 60_000);

	test("a failing command says so, with all it printed", async () => {
		expect(await run("echo before; echo wrong >&2; exit 3")).toMatch(/before[\s\S]*wrong[\s\S]*3/);
	});

	test("it can't see the user's files, not by a path, a link or another tool", async () => {
		for (const said of [
			await run(`cat ${mine}`),
			await call("Norm", "read", { path: mine }),
			await run(`ln -sf ${mine} link; cat link`),
			await call("Norm", "read", { path: "link" }),
			await run(`read ${mine}`),
			await run(`grep --pattern NOT --path ${dir}`),
			await call("Norm", "grep", { pattern: "NOT", path: dir }),
			await call("Norm", "glob", { path: `${dir}/*` }),
			await call("Norm", "eval", { language: "py", code: `print(open("${mine}").read())` }),
			await call("Norm", "read", { path: `file://${mine}` }),
			await call("Norm", "read", { path: "session://" }),
		]) expect(said).not.toContain(marker);
		expect(model.bodies.filter(body => body.includes(marker) && !body.includes("open(")).length).toBe(0);
		const offered = model.tools.at(-1) ?? [];
		expect(offered).toContain("bash");
		for (const name of ["eval", "glob", "grep", "lsp", "debug"]) expect(offered).not.toContain(name);
	}, 90_000);

	/** Has Norm start a helper whose first step is `order`, and returns all its model was sent. */
	const helper = async (order: string): Promise<string[]> => {
		await client.ask("fresh", { bot: "norm" });
		const from = model.bodies.length;
		// A plain @ would name the file in the user's own message, and what the user names is theirs to show.
		const args = JSON.stringify({ i: "x", context: "None", tasks: [{ task: order, solutionSpace: "one" }] }).replaceAll("@", "\\u0040");
		await client.ask("send", { to: "norm", text: `do task ${args}` });
		await until("a helper's step", () => model.seen.length >= from + 4 || (bot("Norm").state === "ready" && model.seen.length >= from + 2), 60_000);
		await Bun.sleep(500);
		await client.ask("stop", { to: "norm" });
		await until("rests", () => bot("Norm").state === "ready");
		return model.bodies.slice(from);
	};

	test("a helper works in the space too, and sees no more than the bot", async () => {
		await helper(`Go.\ndo bash {"command":"echo from-helper > helper.txt; cat ${mine}; pwd"}`);
		expect(fs.readFileSync(path.join(files(), "helper.txt"), "utf8")).toBe("from-helper\n");
		for (const order of [
			`Go.\ndo read {"path":"${mine}"}`,
			`Go.\ndo grep {"pattern":"NOT","path":"${dir}"}`,
			`Go.\ndo eval {"language":"py","code":"print(open('${mine}').read())"}`,
			`Go.\ndo folder_open {"path":"${shared}","why":"x"}`,
		]) expect((await helper(order)).filter(body => body.includes(marker))).toEqual([]);
		// omp itself would put the file into the task, so such a helper never starts.
		for (const name of [mine, `"${mine}"`, path.relative(botHome("norm"), mine)]) {
			const sent = await helper(`Look at @${name} please`);
			expect(sent.filter(body => body.includes(marker))).toEqual([]);
			expect(sent.at(-1)).toContain("can't name files of the user's");
		}
		expect(bot("Norm").folders ?? []).toEqual([]);
		const offered = model.tools[model.systems.findLastIndex(system => system.includes("the space of the bot that started you"))] ?? [];
		expect(offered).toContain("bash");
		expect(offered).toContain("browser");
		for (const name of ["eval", "grep", "glob", "folder_open", "deliver", "space_move", "bot_message", "routine_add"]) expect(offered).not.toContain(name);
	}, 180_000);

	test("the browser opens only pages, and takes no options for steps", async () => {
		for (const [step, said] of [
			[{ action: "look" }, "No page is open"],
			[{ action: "open", url: `file://${mine}` }, "Only http"],
			[{ action: "open", url: "--here" }, "Only http"],
		] as const) expect(await call("Norm", "browser", step)).toContain(said);
	}, 60_000);

	test("browser steps asked for at once run in order", async () => {
		const space = new Space({ id: "norm", name: "Norm", role: "", access: "ask", place: "space", unread: 0 }, () => {});
		const browser = new Browser(space, "order");
		const said = await Promise.allSettled([browser.step({ action: "open", url: "file:///etc/hosts" }), browser.step({ action: "shot" }), browser.step({ action: "look" }, AbortSignal.abort())]);
		expect(said.map(end => (end.status === "rejected" ? String(end.reason) : "done"))).toEqual([expect.stringContaining("Only http"), expect.stringContaining("No page is open"), expect.stringContaining("AbortError")]);
	});

	test("a page on the user's own network is refused", async () => {
		expect(await call("Norm", "read", { path: `http://127.0.0.1:${model.port}/` })).toContain("own network");
	});

	test("a folder opens after a yes, to read, and closes again", async () => {
		const plan = path.join(shared, "plan.txt");
		expect(await run(`cat ${plan}`)).not.toContain("the plan");
		await run("touch installed-before");
		expect(await call("Norm", "folder_open", { path: shared, why: "To read the plan" }, "deny")).not.toContain("Open at");
		expect(bot("Norm").folders ?? []).toEqual([]);
		expect(await call("Norm", "folder_open", { path: shared, why: "To read the plan" }, "once")).toContain("Open at");
		expect(await run(`cat ${plan}; ls`)).toMatch(/the plan[\s\S]*installed-before/);
		await run(`echo changed > ${plan}`);
		expect(fs.readFileSync(plan, "utf8")).toBe("the plan");
		await client.ask("folders", { bot: "norm", keep: [] });
		expect(await run(`cat ${plan}`)).not.toContain("the plan");
	}, 120_000);

	test("settings and keys stay closed even after a yes", async () => {
		for (const folder of ["~", "~/.ssh", "/etc", "/", root(), path.dirname(os.homedir())]) {
			if (!fs.existsSync(folder.replace("~", os.homedir()))) continue;
			expect(await call("Norm", "folder_open", { path: folder, why: "x" }, "once")).not.toContain("Open at");
		}
		fs.symlinkSync(os.homedir(), path.join(shared, "way-out"));
		expect(await call("Norm", "folder_open", { path: path.join(shared, "way-out"), why: "x" }, "once")).not.toContain("Open at");
		expect(bot("Norm").folders ?? []).toEqual([]);
	}, 60_000);

	test("results leave after a yes, whole, and never through a link", async () => {
		const to = path.join(shared, "result.txt");
		await run("echo done > result.txt; ln -sf /etc/hosts out; mkdir -p d; ln -sfn / d/root");
		expect(await call("Norm", "deliver", { from: "result.txt", to }, "deny")).not.toContain("It is at");
		expect(fs.existsSync(to)).toBe(false);
		expect(await call("Norm", "deliver", { from: "~/result.txt", to }, "once")).toContain("It is at");
		expect(fs.readFileSync(to, "utf8")).toBe("done\n");
		expect(await call("Norm", "deliver", { from: "result.txt", to }, "once")).toContain("already there");
		for (const from of ["out", "d/root/etc/hosts", "../SOUL.md", "/etc/hosts"]) expect(await call("Norm", "deliver", { from, to: path.join(shared, "no.txt") }, "once")).not.toContain("It is at");
		expect(fs.readdirSync(shared).sort()).toEqual(["plan.txt", "result.txt", "way-out"]);
	}, 60_000);

	test("a photo it opens loses its hidden data there too", async () => {
		const from = model.images.length;
		fs.writeFileSync(path.join(files(), "home.jpg"), await jpeg());
		await call("Norm", "read", { path: "home.jpg" });
		const got = model.images.slice(from).flat();
		expect(got.length).toBeGreaterThan(0);
		expect(got.flatMap(marksIn)).toEqual([]);
	});

	test("a secret works there and is not in what it prints", async () => {
		const id = await client.ask("secret", { value: "sk-proj-Mn4Bv7Cx1Za8Sd5Fg2Hj9Kl3Qw6Er0Ty", keep: {} });
		expect(await run(`printf %s @s:${id} | tee key.txt`)).toMatch(/\$\$.+\$\$/);
		expect(fs.readFileSync(path.join(files(), "key.txt"), "utf8")).toStartWith("sk-proj-");
		expect(model.bodies.filter(body => body.includes("sk-proj-Mn4"))).toEqual([]);
	});

	test("stopping it stops what it runs", async () => {
		await client.ask("send", { to: "norm", text: `do bash {"command":"while :; do date +%s%N > beat; sleep 0.1; done"}` });
		const beat = path.join(files(), "beat");
		await until("beating", () => fs.existsSync(beat));
		await client.ask("stop", { to: "norm" });
		await until("rests", () => bot("Norm").state === "ready");
		await Bun.sleep(2500);
		const last = fs.readFileSync(beat, "utf8");
		await Bun.sleep(600);
		expect(fs.readFileSync(beat, "utf8")).toBe(last);
	}, 30_000);

	test("a read-only bot works in its space but changes nothing of the user's", async () => {
		await client.ask("edit", { bot: "norm", access: "read" });
		expect(await run("echo fine")).toContain("fine");
		expect(await call("Norm", "folder_open", { path: shared, write: true, why: "x" }, "once")).toContain("read only");
		const from = model.seen.length;
		await client.ask("send", { to: "norm", text: `do deliver ${JSON.stringify({ from: "result.txt", to: path.join(shared, "ro.txt") })}` });
		await until("refused", () => model.seen.length >= from + 2 && bot("Norm").state === "ready");
		expect(fs.existsSync(path.join(shared, "ro.txt"))).toBe(false);
		await client.ask("edit", { bot: "norm", access: "ask" });
	}, 60_000);

	test("it moves to the computer after a yes, goes on there, and asks from then on", async () => {
		const from = model.seen.length;
		await client.ask("send", { to: "norm", text: `do space_move {"to":"computer","why":"To fix the printer"}` });
		await client.ask("answer", { ask: (await asks("Norm")).id, value: "once" });
		await until("woken there", () => model.seen.slice(from).some(text => text.includes("You have moved")));
		await until("rests", () => bot("Norm").state === "ready");
		expect(bot("Norm").place).toBe("computer");
		await client.ask("send", { to: "norm", text: `do bash {"command":"touch ${shared}/asked"}` });
		await client.ask("answer", { ask: (await asks("Norm")).id, value: "deny" });
		await until("rests", () => bot("Norm").state === "ready");
		expect(fs.existsSync(path.join(shared, "asked"))).toBe(false);
		await client.ask("edit", { bot: "norm", place: "space" });
		expect(await run("cat a.txt")).toContain("42");
	}, 60_000);

	test("the macOS sandbox keeps the same promises", async () => {
		if (process.platform !== "darwin") return;
		const space = new Space({ id: "sandboxed", name: "S", role: "", access: "ask", place: "space", unread: 0, box: { kind: "sandbox" }, folders: [{ path: shared, write: false }] }, () => {});
		const sh = async (command: string) => {
			const { out, err } = await space.exec(["bash", "-c", command]);
			return out.toString() + err;
		};
		expect(await sh("echo hi > x; cat ~/x; pwd")).toContain(`hi\n${space.home}`);
		expect(await sh(`cat ${mine}; ln -sf ${mine} l; cat l`)).not.toContain(marker);
		expect(await sh(`cat ${shared}/plan.txt`)).toBe("the plan");
		await sh(`echo no > ${shared}/plan.txt; touch ${dir}/escaped`);
		expect(fs.readFileSync(path.join(shared, "plan.txt"), "utf8")).toBe("the plan");
		expect(fs.existsSync(path.join(dir, "escaped"))).toBe(false);
		const line = Bun.spawnSync(["/bin/sh", "-c", await space.line("echo it\\'s $((1+1)); exit 4")]);
		expect([line.stdout.toString(), line.exitCode]).toEqual(["it's 2\n", 4]);
	}, 30_000);
});
