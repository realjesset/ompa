/** The whole engine, end to end: a real headless omp, a real socket, and a model that does as it is told. */
import { afterAll, beforeAll, describe, expect, setDefaultTimeout, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Subprocess } from "bun";
import type { Client as ClientType } from "../src/client";
import type { BotView, News, Ops, TeamView } from "../src/engine/protocol";
import { fakeModel } from "./model";
import { jpeg, marksIn } from "./photo";

setDefaultTimeout(20_000);
const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "ompa-test-")));
process.env.PI_CODING_AGENT_DIR = dir;
// After the folder is set: omp reads it once.
const { Client } = await import("../src/client");
const { root, botHome, socketPath } = await import("../src/engine/paths");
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
		env: { ...process.env, PI_CODING_AGENT_DIR: dir, OMP_DAEMON_DIR: path.join(dir, "daemon"), OMPA_ENGINE: "1", ...extra },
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
	const ids = await client.ask("createBots", { bots });
	await until("on the team", () => ids.every(id => team.bots.some(bot => bot.id === id)));
};
const texts = async (to: string) => JSON.stringify((await client.ask("history", { to })).items);

beforeAll(async () => {
	fs.writeFileSync(path.join(dir, "config.yml"), "setupVersion: 3\nmodelRoles:\n  default: fake/echo\n  smol: fake/echo\n");
	fs.writeFileSync(
		path.join(dir, "models.yml"),
		`providers:\n  fake:\n    baseUrl: http://127.0.0.1:${model.port}/v1\n    apiKey: none\n    api: openai-completions\n    models:\n      - id: echo\n        name: Echo\n        input: [text, image]\n        contextWindow: 128000\n        maxTokens: 4096\n`,
	);
	await start();
}, 40_000);

afterAll(async () => {
	client?.close();
	engine?.kill();
	await engine?.exited;
	model.stop();
	fs.rmSync(dir, { recursive: true, force: true });
});

describe("a bot", () => {
	test("starts as Foreman alone and answers", async () => {
		expect(team.bots.map(b => b.name)).toEqual(["Foreman"]);
		await client.ask("send", { to: "foreman", text: "say hello there" });
		await rested("Foreman", "hello there");
		expect(bot("Foreman").unread).toBe(1);
		expect(model.systems.at(-1)).toContain("You are Foreman");
	});

	test("keeps its chat as an ordinary omp session", async () => {
		const page = await client.ask("history", { to: "foreman" });
		expect(page.items.map(entry => entry.type)).toEqual(["message", "message"]);
		const files = [...new Bun.Glob("**/*.jsonl").scanSync(path.join(dir, "sessions"))];
		expect(files.length).toBe(1);
	});

	test("streams to who watches, and watching marks it read", async () => {
		await client.ask("watch", { to: "foreman" });
		await until("read", () => bot("Foreman").unread === 0);
		news.length = 0;
		await client.ask("send", { to: "foreman", text: "slow 80 one two three four" });
		await rested("Foreman", "one two three four");
		const kinds = news.map(item => item.ev);
		expect(kinds.filter(kind => kind === "partial").length).toBeGreaterThan(2);
		expect(kinds.filter(kind => kind === "entry").length).toBe(2);
		expect(bot("Foreman").unread).toBe(0);
		await client.ask("watch", { to: null });
	});

	test("pages back through its history without gaps or repeats", async () => {
		const all = (await client.ask("history", { to: "foreman" })).items.map(entry => entry.id);
		const got: string[] = [];
		let before: string | undefined;
		for (;;) {
			const page = await client.ask("history", { to: "foreman", limit: 3, ...(before ? { before } : {}) });
			got.unshift(...page.items.map(entry => entry.id));
			before = page.items[0]?.id;
			if (!page.more) break;
		}
		expect(got).toEqual(all);
	});

	test("says when the model refuses, and works afterwards", async () => {
		await client.ask("send", { to: "foreman", text: "fail" });
		await rested("Foreman", "refused by the test");
		await client.ask("send", { to: "foreman", text: "say better now" });
		await rested("Foreman", "better now");
	});

	test("stops when told", async () => {
		await client.ask("send", { to: "foreman", text: `slow 200 ${"word ".repeat(60)}` });
		await until("working", () => bot("Foreman").state === "working");
		await Bun.sleep(400);
		await client.ask("stop", { to: "foreman" });
		await until("rested", () => bot("Foreman").state === "ready", 5000);
	});
});

describe("permissions", () => {
	const write = (file: string) => `do write ${JSON.stringify({ path: file, content: "hi" })}`;

	test("a change waits for a yes; a no leaves nothing", async () => {
		const file = path.join(botHome("foreman"), "a.txt");
		await client.ask("send", { to: "foreman", text: write(file) });
		const ask = await asks("Foreman");
		expect(ask.body.kind).toBe("approval");
		expect(ask.toolCallId).toBeTruthy();
		expect(fs.existsSync(file)).toBe(false);
		expect(await client.ask("answer", { ask: ask.id, value: "deny" })).toBe(true);
		await until("rested", () => bot("Foreman").state === "ready");
		expect(fs.existsSync(file)).toBe(false);
		await client.ask("send", { to: "foreman", text: write(file) });
		const again = await asks("Foreman");
		await client.ask("answer", { ask: again.id, value: "once" });
		await until("written", () => fs.existsSync(file));
		// The second of two screens to answer is told so.
		expect(await client.ask("answer", { ask: again.id, value: "deny" })).toBe(false);
		await until("rested", () => bot("Foreman").state === "ready");
	});

	test("an odd answer is a no", async () => {
		const file = path.join(botHome("foreman"), "odd.txt");
		await client.ask("send", { to: "foreman", text: write(file) });
		await client.ask("answer", { ask: (await asks("Foreman")).id, value: { yes: true } });
		await until("rested", () => bot("Foreman").state === "ready");
		expect(fs.existsSync(file)).toBe(false);
	});

	test("a read-only bot is refused without asking", async () => {
		await add([{ name: "Scout", role: "Looks things up", access: "read" }]);
		const file = path.join(dir, "scout.txt");
		await client.ask("send", { to: "scout", text: write(file) });
		await rested("Scout", "done:");
		expect(bot("Scout").asks).toEqual([]);
		expect(fs.existsSync(file)).toBe(false);
	});

	test("a full-access bot doesn't ask, and changing it counts from the next turn", async () => {
		await client.ask("edit", { bot: "scout", access: "full" });
		const file = path.join(botHome("scout"), "b.txt");
		await client.ask("send", { to: "scout", text: write(file) });
		await until("written", () => fs.existsSync(file));
		await client.ask("edit", { bot: "scout", access: "read" });
	});

	test("omp's own question form reaches the screen and its answer the bot", async () => {
		const html = '<form><fieldset><legend>Which?</legend><label><input type="radio" name="pick" value="a" checked>A</label><label><input type="radio" name="pick" value="b">B</label></fieldset></form>';
		await client.ask("send", { to: "foreman", text: `do ask ${JSON.stringify({ html, i: "Asking" })}` });
		const ask = await asks("Foreman");
		expect(ask.body.kind).toBe("form");
		await client.ask("answer", { ask: ask.id, value: { data: { pick: "b" } } });
		await until("rested", () => bot("Foreman").state === "ready");
		expect(model.seen.at(-1)).toContain('"b"');
	});
});

describe("between bots", () => {
	test("a message is answered and the answer wakes the sender", async () => {
		await add([{ name: "Patch", role: "Fixes bugs" }]);
		await client.ask("send", { to: "foreman", text: `do bot_message ${JSON.stringify({ to: "@patch", text: "say the cause is a trailing space" })}` });
		await until("the answer came back", () => model.seen.some(text => text.includes("Patch answered your message") && text.includes("trailing space")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		expect(await texts("patch")).toContain('"kind":"mail"');
		expect(await texts("foreman")).toContain('"kind":"answer"');
		// Work for another bot is not news for the user.
		expect(bot("Patch").unread).toBe(0);
	});

	test("a bot waits for the bot it asked before it answers", async () => {
		const inner = `do bot_message ${JSON.stringify({ to: "scout", text: "say forty-two" })}`;
		const before = model.seen.length;
		await client.ask("send", { to: "foreman", text: `do bot_message ${JSON.stringify({ to: "patch", text: inner })}` });
		await until("Foreman hears once", () => model.seen.slice(before).some(text => text.includes("Patch answered your message")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		const seen = model.seen.slice(before);
		expect(seen.filter(text => text.includes("Patch answered your message")).length).toBe(1);
		expect(seen.findIndex(text => text.includes("Scout answered your message"))).toBeLessThan(seen.findIndex(text => text.includes("Patch answered your message")));
	});

	test("the failure of one reaches the other", async () => {
		await client.ask("send", { to: "foreman", text: `do bot_message ${JSON.stringify({ to: "patch", text: "fail" })}` });
		await until("told", () => model.seen.some(text => text.includes("Patch could not answer") && text.includes("refused by the test")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
	});

	test("they stop after so many messages in a row", async () => {
		await client.ask("hops", { most: 1 });
		const inner = `do bot_message ${JSON.stringify({ to: "scout", text: "say hi" })}`;
		await client.ask("send", { to: "foreman", text: `do bot_message ${JSON.stringify({ to: "patch", text: inner })}` });
		await until("refused", () => model.seen.some(text => text.includes("messages in a row")));
		await until("all rest", () => team.bots.every(b => b.state === "ready"));
		await client.ask("hops", { most: 10 });
	});

	test("a bot adds bots after one yes for all of them", async () => {
		const bots = [{ name: "Herald", job: "Writes release notes", voice: "Short and dry" }, { name: "Review", job: "Looks for security holes", access: "read" }];
		await client.ask("send", { to: "foreman", text: `do bot_create ${JSON.stringify({ bots })}` });
		const ask = await asks("Foreman");
		// All of what is allowed, and in words.
		if (ask.body.kind !== "approval") throw new Error("Not an approval");
		expect(ask.body.title).toBe("Foreman wants to add bots");
		expect(ask.body.prompt.full).toEndWith("\nHerald: Writes release notes\n  Character: Short and dry\nReview: Looks for security holes (read only)");
		expect(team.bots.length).toBe(3);
		await client.ask("answer", { ask: ask.id, value: "once" });
		await until("added", () => team.bots.length === 5);
		expect(bot("Review").access).toBe("read");
		await until("rested", () => bot("Foreman").state === "ready");
	});

	test("names are checked, and a bad one adds none of the list", async () => {
		await expect(add([{ name: "Fine", role: "x" }, { name: "patch", role: "x" }])).rejects.toThrow("already one called");
		await expect(add([{ name: "everyone", role: "x" }])).rejects.toThrow("already means");
		await expect(add([{ name: "../..", role: "x" }])).rejects.toThrow("letters or digits");
		expect(team.bots.length).toBe(5);
	});
});

describe("groups", () => {
	test("members answer in turn, and a tag calls only its bot", async () => {
		const room = await client.ask("createRoom", { name: "Coupon Fix", topic: "", members: ["patch", "herald"] });
		await client.ask("send", { to: room, text: "say I am in" });
		const lines = async () => (await client.ask("lines", { to: room })).items;
		await until("both wrote", () => team.rooms[0]?.line.startsWith("Herald"));
		expect((await lines()).map(line => line.by)).toEqual(["You", "Patch", "Herald"]);
		const before = model.seen.length;
		await client.ask("send", { to: room, text: "@patch say only me" });
		await until("Patch wrote", () => team.rooms[0]?.line === "Patch: only me");
		await Bun.sleep(300);
		expect((await lines()).length).toBe(5);
		expect(model.seen.length - before).toBe(1);
	});

	test("PASS is not posted", async () => {
		const room = team.rooms[0]!.id;
		await client.ask("send", { to: room, text: "@herald say PASS" });
		await until("rested", () => model.seen.at(-1)?.includes("say PASS") && bot("Herald").state === "ready");
		expect((await client.ask("lines", { to: room })).items.at(-1)?.by).toBe("You");
	});
});

describe("over a restart", () => {
	test("a routine asks once, is saved, and runs on demand", async () => {
		await client.ask("send", { to: "herald", text: `do routine_add ${JSON.stringify({ name: "Morning", task: "say good morning", at: "09:00", days: [1, 2] })}` });
		await client.ask("answer", { ask: (await asks("Herald")).id, value: "once" });
		const routine = await until("saved", () => team.routines[0]);
		expect(routine.next).toBeGreaterThan(Date.now());
		await until("rested", () => bot("Herald").state === "ready");
		await client.ask("routine", { id: routine.id, run: true });
		await rested("Herald", "good morning");
	});

	test("the team, the chats and unfinished work come back after a kill", async () => {
		await client.ask("send", { to: "patch", text: `slow 300 ${"word ".repeat(80)}` });
		await until("working", () => bot("Patch").state === "working");
		await Bun.sleep(700); // saved
		const chat = (await client.ask("history", { to: "foreman" })).items.map(entry => entry.id);
		client.close();
		engine!.kill("SIGKILL");
		await engine!.exited;
		await start();
		expect(team.bots.map(b => b.name)).toEqual(["Foreman", "Scout", "Patch", "Herald", "Review"]);
		expect(team.rooms.map(r => r.name)).toEqual(["Coupon Fix"]);
		expect(team.routines.length).toBe(1);
		expect((await client.ask("history", { to: "foreman" })).items.map(entry => entry.id)).toEqual(chat);
		await until("Patch went on", () => model.seen.some(text => text.includes("ompa stopped while you were at this")));
	}, 40_000);

	test("a second engine leaves the first alone", async () => {
		const second = Bun.spawn([omp, "--mode", "rpc", "--no-ui", "--no-session", "--no-extensions", "-e", path.join(import.meta.dir, "../src/engine/index.ts")], {
			cwd: dir, env: { ...process.env, PI_CODING_AGENT_DIR: dir, OMP_DAEMON_DIR: path.join(dir, "daemon"), OMPA_ENGINE: "1" }, stdin: "pipe", stdout: "ignore", stderr: "ignore",
		});
		expect(await second.exited).toBe(0);
		expect((await client.ask("hello", { protocol: 1, build: "test" })).pid).toBe(engine!.pid);
	}, 30_000);

	test("removing a bot puts its folder aside", async () => {
		await client.ask("remove", { id: "scout" });
		await until("gone", () => !team.bots.some(b => b.id === "scout"));
		const aside = fs.readdirSync(path.join(root(), "removed"));
		expect(aside.some(name => name.startsWith("scout-"))).toBe(true);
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
	const rest = () => until("Foreman rests", () => bot("Foreman").state === "ready");
	const allow = async () => client.ask("answer", { ask: (await asks("Foreman")).id, value: "once" });
	let photo: Buffer;

	beforeAll(async () => {
		photo = await jpeg();
		fs.mkdirSync(botHome("foreman"), { recursive: true });
		fs.writeFileSync(path.join(botHome("foreman"), "home.jpg"), photo);
	});

	test("sent by the user, and the saved chat has none either", async () => {
		const from = model.images.length;
		await client.ask("send", { to: "foreman", text: "say nice garden", images: [{ type: "image", data: photo.toBase64(), mimeType: "image/jpeg" }] });
		await rested("Foreman", "nice garden");
		expect(arrived(from)).toEqual(clean);
		const saved = [...new Bun.Glob("**/*").scanSync({ cwd: dir, absolute: true, onlyFiles: true })].filter(file => !file.startsWith(botHome("foreman")));
		expect(saved.filter(file => marksIn(fs.readFileSync(file)).includes("MAKER-MARK"))).toEqual([]);
	});

	test("refused when it can't be cleaned", async () => {
		const from = model.images.length;
		expect(client.ask("send", { to: "foreman", text: "say no", images: [{ type: "image", data: Buffer.from("Exif MAKER-MARK").toBase64(), mimeType: "image/jpeg" }] })).rejects.toThrow();
		await Bun.sleep(300);
		expect(model.images.length).toBe(from);
	});

	test("read by the bot", async () => {
		const from = model.images.length;
		await client.ask("send", { to: "foreman", text: `do read {"path":"home.jpg"}` });
		await until("a picture", () => arrived(from).some);
		await rest();
		expect(arrived(from)).toEqual(clean);
	});

	test("asked about with ?q=, and no copy stays behind", async () => {
		const from = model.images.length;
		const seen = model.seen.length;
		await client.ask("send", { to: "foreman", text: `do read {"path":"home.jpg?q=say a red wall"}` });
		await until("the question", () => model.seen.slice(seen).some(text => /red wall/.test(text) && !text.startsWith("do read")));
		await rested("Foreman", "done:");
		expect(arrived(from)).toEqual(clean);
		expect(fs.readdirSync(os.tmpdir()).filter(name => name.startsWith("ompa-picture-"))).toEqual([]);
	});

	test("named with @ in a message", async () => {
		await client.ask("fresh", { bot: "foreman" });
		const from = model.images.length;
		await client.ask("send", { to: "foreman", text: "look at @home.jpg\nsay seen it" });
		await until("a picture", () => arrived(from).some);
		await rest();
		expect(arrived(from)).toEqual(clean);
	});

	test("read by a helper the bot starts", async () => {
		await client.ask("fresh", { bot: "foreman" });
		const from = model.images.length;
		const task = `Look.\ndo read {"path":"${path.join(botHome("foreman"), "home.jpg")}"}`;
		await client.ask("send", { to: "foreman", text: `do task ${JSON.stringify({ i: "Looking", context: "None", tasks: [{ task, solutionSpace: "one" }] })}` });
		await Promise.race([allow().catch(() => {}), until("a picture", () => arrived(from).some)]);
		await until("a picture", () => arrived(from).some);
		expect(arrived(from)).toEqual(clean);
		await client.ask("stop", { to: "foreman" });
		await rest();
	}, 40_000);
});
