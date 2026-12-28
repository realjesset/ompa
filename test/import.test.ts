/** The bots of ompa 0.5 move into a real engine. Their folder is made here as 0.5 made it. */
import { Database } from "bun:sqlite";
import { afterAll, beforeAll, expect, setDefaultTimeout, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import type { Subprocess } from "bun";
import type { Client as ClientType } from "../src/client";
import type { BotView, TeamView } from "../src/engine/protocol";
import { fakeModel } from "./model";

setDefaultTimeout(30_000);
// A socket path is short, so not the system's long temp folder.
const dir = fs.realpathSync(fs.mkdtempSync("/tmp/ompa-i-"));
process.env.PI_CODING_AGENT_DIR = dir;
// After the folder is set: omp reads it once.
const { SessionManager } = await import("@oh-my-pi/pi-coding-agent");
const { Client } = await import("../src/client");
const { root, botDir, spaceDir } = await import("../src/engine/paths");
const model = fakeModel();
const omp = Bun.which("omp");
if (!omp) throw new Error("These tests need omp on PATH");

const old = path.join(dir, "old");
const spaces = path.join(dir, "dot-ompa");
const FILES = 3000;
const SESSION = "0b7f3c52-1d7e-4c11-9a55-3f0a6f1f9d21";
const now = Math.floor(Date.now() / 1000);

let engine: Subprocess<"pipe", "ignore", "ignore"> | undefined;
let client: ClientType;
let team: TeamView;

async function until<T>(what: string, check: () => T | undefined | false | null, ms = 15_000): Promise<T> {
	for (const deadline = Date.now() + ms; Date.now() < deadline; await Bun.sleep(2)) {
		const value = check();
		if (value) return value;
	}
	throw new Error(`Timed out: ${what}\n${JSON.stringify(team, null, 1)}`);
}

async function start(): Promise<void> {
	engine = Bun.spawn([omp!, "--mode", "rpc", "--no-ui", "--no-session", "--no-extensions", "-e", path.join(import.meta.dir, "../src/engine/index.ts")], {
		cwd: dir,
		env: { ...process.env, PI_CODING_AGENT_DIR: dir, OMP_DAEMON_DIR: path.join(dir, "daemon"), OMPA_HOME: spaces, OMPA_ENGINE: "1", CI: "1", TZ: "UTC" }, // CI: omp then leaves the user's keychain alone. TZ: as in `bun test`
		stdin: "pipe", stdout: "ignore", stderr: "ignore",
	});
	for (let i = 0; i < 400; i++) {
		const found = await Client.connect(news => { if (news.ev === "team") team = news.team; }, () => {});
		if (found) {
			client = found;
			team = (await client.ask("hello", { protocol: 3, build: "test" })).team;
			return;
		}
		await Bun.sleep(50);
	}
	throw new Error("The engine did not start");
}

async function kill(): Promise<void> {
	client.close();
	engine!.kill("SIGKILL");
	await engine!.exited;
}

/** The names on the team as the next engine would find it; nothing is saved before the first change. */
const saved = (): string => {
	const file = path.join(root(), "team.json");
	return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")).bots.map((bot: BotView) => bot.name).join() : "";
};

const bot = (name: string): BotView => {
	const found = team.bots.find(bot => bot.name === name);
	if (!found) throw new Error(`No ${name}`);
	return found;
};

/** Every file below `from`: its name, mode, time and bytes. */
const state = (from: string): string[] =>
	fs.readdirSync(from, { recursive: true, encoding: "utf8" }).sort().map(name => {
		const file = path.join(from, name);
		const stat = fs.statSync(file);
		return `${name} ${stat.mode} ${stat.mtimeMs} ${stat.isFile() ? Bun.hash(fs.readFileSync(file)) : ""}`;
	});

function write(file: string, text: string): void {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	fs.writeFileSync(file, text);
}

/** `bots.db` as a killed Tern leaves it, with what was last written still in the file beside it. */
function writeDb(): void {
	const live = path.join(dir, "live.db");
	const db = new Database(live, { create: true });
	db.exec(`PRAGMA locking_mode = EXCLUSIVE; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; BEGIN IMMEDIATE;
		CREATE TABLE IF NOT EXISTS state(key TEXT PRIMARY KEY, body TEXT NOT NULL) WITHOUT ROWID;
		CREATE TABLE IF NOT EXISTS message(bot TEXT NOT NULL, i INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY(bot, i)) WITHOUT ROWID; COMMIT;`);
	const put = (key: string, body: unknown) => db.run("INSERT OR REPLACE INTO state VALUES(?, ?)", [key, JSON.stringify(body)]);
	const say = (i: number, body: object) => db.run("INSERT INTO message VALUES('room-1', ?, ?)", [i, JSON.stringify({ day: "2026-12-20", time: "09:05", ...body })]);
	const shared = { mode: "tabs", questions: [], working: false, ctx: 0.1 };
	put("format", 1);
	put("order", ["bot-1", "room-1", "bot-2"]);
	put("bot:bot-1", { ...shared, name: "Carl", role: "Fixes bugs", model: "fake/echo", effort: "high", access: "Ask for everything", place: "mac", session: SESSION, last: "The tests pass", day: "2026-12-20", time: "09:30", unread: 2, n: 2 });
	put("bot:bot-2", { ...shared, name: "Irving", role: "Reviews security", effort: "medium", access: "Read only", place: "container", session: "11111111-1111-4111-8111-111111111111", last: "Ready", time: "", n: 0 });
	put("bot:room-1", { ...shared, group: true, name: "104 Days", role: "Group", topic: "Summer", members: ["bot-1", "bot-2"], room: { queue: [], seen: {}, said: 0, serial: false, waited: {} }, last: "Carl: On it", unread: 1, n: 4 });
	say(1, { from: "bot-2", event: "joined", text: "Irving joined the group" });
	say(2, { from: "you", text: "Build a rollercoaster" });
	say(3, { from: "bot-1", by: "Carl", text: "On it" });
	say(4, { from: "bot-9", by: "Roger", text: "I left since" });
	const routine = { tone: "muted", bot: "bot-1" };
	put("routines", { made: 4, list: [
		{ ...routine, id: "r1", what: "Check the build", when: { at: "09:00", days: "17" }, on: true, next: now - 86_400, due: true, last: "Done", last_at: now - 90_000 },
		{ ...routine, id: "r2", what: "Look at the mail", when: { every: 30 }, on: true, next: now - 600 },
		{ ...routine, id: "r3", what: "Tidy up", when: { every: 60 }, on: false, next: now - 600 },
		{ ...routine, id: "r4", what: "Call the dentist", when: { once: now + 86_400 }, on: true, next: now + 86_400 },
	] });
	put("post", { made: 0, jobs: [], wakes: [] });
	put("settings", { hops: 4, learn: "ask", bot_place: "mac", browser: "playwright", tell_done: true });
	for (const end of ["", "-wal"]) fs.copyFileSync(live + end, path.join(old, `bots.db${end}`));
	db.close();
}

beforeAll(async () => {
	fs.writeFileSync(path.join(dir, "config.yml"), "setupVersion: 3\nmodelRoles:\n  default: fake/echo\n  smol: fake/echo\n");
	fs.writeFileSync(path.join(dir, "models.yml"), `providers:\n  fake:\n    baseUrl: http://127.0.0.1:${model.port}/v1\n    apiKey: none\n    api: openai-completions\n    models:\n      - id: echo\n        name: Echo\n        contextWindow: 128000\n        maxTokens: 4096\n`);
	write(path.join(old, "souls/bot-1/SOUL.md"), "# Carl\n\nYou are Carl and you whistle.\n");
	write(path.join(old, "souls/bot-2/SOUL.md"), "# Irving\n");
	write(path.join(old, "skills/ship-it.md"), "---\napi: 1\nabout: How we ship\nby: Carl\n---\nRun the tests first.");
	write(path.join(old, "tools/count.json"), JSON.stringify({ api: 1, about: "Counts lines", by: "Irving", input: [{ name: "file", about: "Which" }], script: 'wc -l "$IN_FILE"' }));
	const sessions = path.join(old, "agents/bot-1/sessions");
	fs.mkdirSync(sessions, { recursive: true });
	const manager = SessionManager.create(path.join(old, "agents/bot-1"), sessions, undefined, { sessionId: SESSION });
	const usage = { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
	manager.appendMessage({ role: "user", content: [{ type: "text", text: "The secret word is ferris wheel" }], timestamp: Date.now() });
	manager.appendMessage({ role: "assistant", content: [{ type: "text", text: "I will remember the ferris wheel" }], api: "openai-completions", provider: "fake", model: "echo", usage, stopReason: "stop", timestamp: Date.now() });
	await manager.flush();
	await manager.close();
	for (let i = 0; i < FILES; i++) write(path.join(spaces, `bots/bot-2/home/many/${i}.txt`), `file ${i}`);
	write(path.join(spaces, "bots/bot-2/home/notes.md"), "found nothing");
	fs.symlinkSync("notes.md", path.join(spaces, "bots/bot-2/home/link"));
	write(path.join(spaces, "bots/bot-2/setup.sh"), "apt-get install -y jq");
	writeDb();
	await start();
}, 60_000);

afterAll(async () => {
	client?.close();
	engine?.kill();
	await engine?.exited;
	model.stop();
	fs.rmSync(dir, { recursive: true, force: true });
});

test("no 0.5, or one that is still open, brings nothing and can be tried again", async () => {
	fs.mkdirSync(path.join(dir, "empty"));
	expect(await client.ask("import", { dir: path.join(dir, "empty") })).toBeNull();
	const open = path.join(dir, "open");
	fs.mkdirSync(open);
	const db = new Database(path.join(open, "bots.db"), { create: true });
	db.exec("PRAGMA locking_mode = EXCLUSIVE; PRAGMA journal_mode = WAL; CREATE TABLE state(key TEXT, body TEXT); CREATE TABLE message(bot TEXT, i INTEGER, body TEXT);");
	await expect(client.ask("import", { dir: open })).rejects.toThrow("Another Tern still has your bots open");
	db.close();
	expect(await client.ask("import", { dir: open })).toBeNull();
	expect(team.bots.map(bot => bot.name)).toEqual(["Monogram"]);
});

test("everything arrives once, also after an import that was cut off", async () => {
	const before = [state(old), state(spaces)];
	const [mine] = await client.ask("createBots", { bots: [{ name: "Carl", role: "Was here first", place: "computer" }] });
	await until("saved", () => saved() === "Monogram,Carl");

	client.ask("import", { dir: old }).catch(() => {});
	const importing = path.join(root(), "importing");
	await until("in the middle of the files", () => {
		const stage = fs.existsSync(importing) ? fs.readdirSync(importing).find(name => name.startsWith("irving.")) : undefined;
		return stage && fs.existsSync(path.join(importing, stage, "space/many"));
	});
	await kill();
	expect(saved()).toBe("Monogram,Carl");
	await start();
	// Two windows at once.
	const [result, again] = await Promise.all([client.ask("import", { dir: old }), client.ask("import", { dir: old })]);
	expect(result).toEqual({ bots: ["Carl 2", "Irving"], rooms: ["104 Days"], settings: { hops: 4, learn: "ask", bot_place: "mac", browser: "playwright", tell_done: true } });
	expect(again).toBeNull();
	await until("on the team", () => team.bots.length === 3);

	expect(team.bots.map(({ id, name }) => [id, name])).toEqual([[mine!, "Carl"], ["carl-2", "Carl 2"], ["irving", "Irving"]]);
	expect(bot("Carl").role).toBe("Was here first");
	expect(bot("Carl 2")).toMatchObject({ role: "Fixes bugs", model: "fake/echo", effort: "high", access: "ask", place: "computer", unread: 2, line: "The tests pass", at: new Date("2026-12-20T09:30").getTime() });
	expect(bot("Irving")).toMatchObject({ role: "Reviews security", effort: "medium", access: "read", place: "space", unread: 0, line: "", at: 0 });
	expect(await client.ask("soul", { bot: "carl-2" })).toBe("# Carl\n\nYou are Carl and you whistle.\n");

	expect(fs.readdirSync(path.join(spaceDir("irving"), "many")).length).toBe(FILES);
	expect(fs.readlinkSync(path.join(spaceDir("irving"), "link"))).toBe("notes.md");
	expect(fs.readFileSync(path.join(spaceDir("irving"), "link"), "utf8")).toBe("found nothing");
	expect(fs.readFileSync(path.join(botDir("irving"), "setup.sh"), "utf8")).toBe("apt-get install -y jq");

	expect(team.rooms).toMatchObject([{ name: "104 Days", topic: "Summer", members: ["carl-2", "irving"], unread: 1 }]);
	const lines = (await client.ask("lines", { to: team.rooms[0]!.id })).items;
	expect(lines.map(({ from, by, text }) => [from, by, text])).toEqual([
		["note", "ompa", "Irving joined the group"], ["user", "You", "Build a rollercoaster"], ["carl-2", "Carl", "On it"], ["gone:bot-9", "Roger", "I left since"],
	]);
	expect(lines[0]!.at).toBe(new Date("2026-12-20T09:05").getTime());

	expect(team.routines.map(({ bot, name, on }) => [bot, name, on])).toMatchObject([
		["carl-2", "Check the build", true], ["carl-2", "Look at the mail", true], ["carl-2", "Tidy up", false], ["carl-2", expect.stringMatching(/^Once, .*: Call the dentist$/), false],
	]);
	expect(team.routines.slice(0, 3).map(routine => routine.when)).toEqual([{ at: "09:00", days: [1, 0] }, { every: 30 }, { every: 60 }]);
	expect(team.routines.every(routine => routine.next > Date.now())).toBe(true);
	expect(bot("Carl 2").state).toBe("ready");

	expect(team.settings).toMatchObject({ hops: 4, learn: "ask", bot_place: "computer", browser: "auto", talk: true });
	expect(await client.ask("learned", {})).toEqual([
		{ kind: "skill", name: "ship-it", about: "How we ship", by: "Carl", text: "Run the tests first." },
		{ kind: "tool", name: "count", about: "Counts lines", by: "Irving", input: [{ name: "file", about: "Which" }], text: 'wc -l "$IN_FILE"' },
	]);

	// Of the run that was cut off nothing is left: one copy of the conversation, no notes.
	expect(fs.existsSync(importing)).toBe(false);
	const copies = [...new Bun.Glob("**/*.jsonl").scanSync({ cwd: path.join(dir, "sessions"), absolute: true })].filter(file => fs.readFileSync(file, "utf8").includes("ferris wheel"));
	expect(copies.length).toBe(1);
	expect([state(old), state(spaces)]).toEqual(before);
});

test("a bot goes on with all it knew", async () => {
	const { items } = await client.ask("history", { to: "carl-2" });
	expect(items.length).toBe(2);
	expect(JSON.stringify(items)).toContain("I will remember the ferris wheel");
	await client.ask("send", { to: "carl-2", text: "say still here" });
	await until("an answer", () => bot("Carl 2").line === "still here");
	expect(model.bodies.at(-1)).toContain("The secret word is ferris wheel");
	expect(model.systems.at(-1)).toContain("you whistle");
	const { sessionFile } = JSON.parse(fs.readFileSync(path.join(root(), "team.json"), "utf8")).bots.find((bot: { id: string }) => bot.id === "carl-2");
	expect((await SessionManager.open(sessionFile, undefined, undefined, { suppressBreadcrumb: true })).getCwd()).toBe(path.join(botDir("carl-2"), "home"));
});

test("it stays done after a restart, and a bot removed since stays away", async () => {
	const before = state(old);
	await client.ask("remove", { id: "irving" });
	await until("saved", () => saved() === "Carl,Carl 2");
	await kill();
	await start();
	expect(await client.ask("import", { dir: old })).toBeNull();
	expect(team.bots.map(bot => bot.name)).toEqual(["Carl", "Carl 2"]);
	expect(state(old)).toEqual(before);
});
