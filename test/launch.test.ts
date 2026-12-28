/** The engine as a screen starts it: by one terminal, and still there when that one is gone. */
import { afterAll, expect, setDefaultTimeout, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { fakeModel } from "./model";

setDefaultTimeout(60_000);
// A socket path is short, so not the system's long temp folder.
const dir = fs.realpathSync(fs.mkdtempSync("/tmp/ompa-l-"));
const model = fakeModel();
const env = { ...process.env, PI_CODING_AGENT_DIR: dir, OMPA_IDLE_MS: "9000" } as Record<string, string>;
const alive = (pid: number) => {
	try {
		process.kill(pid, 0);
		return true;
	} catch {
		return false;
	}
};

/** A terminal's omp with a tiny extension that uses ompa's launcher as the screens do. */
async function terminal(body: string): Promise<string> {
	const file = path.join(dir, `probe-${Bun.hash(body)}.ts`);
	const out = `${file}.out`;
	fs.writeFileSync(file, `import { engine } from ${JSON.stringify(path.join(import.meta.dir, "../src/launch.ts"))};
export default pi => pi.on("session_start", async () => {
	let text;
	try { const client = await engine(() => {}, () => {}); text = await (async () => { ${body} })(); }
	catch (error) { text = "ERROR " + error.stack; }
	await Bun.write(${JSON.stringify(out)}, String(text));
});`);
	const omp = Bun.spawn(["omp", "--mode", "rpc", "--no-session", "--no-extensions", "-e", file], { cwd: dir, env, stdin: "pipe", stdout: "ignore", stderr: "ignore" });
	for (let i = 0; i < 700 && !fs.existsSync(out); i++) await Bun.sleep(50);
	await Bun.sleep(50);
	omp.kill("SIGKILL");
	await omp.exited;
	return fs.readFileSync(out, "utf8");
}
const hello = `return (await client.ask("hello", { protocol: 1, build: "t" })).pid`;

afterAll(async () => {
	await terminal(`await client.ask("quit", {})`);
	model.stop();
	fs.rmSync(dir, { recursive: true, force: true });
});

test("outlives its terminal, is shared, and ends by itself", async () => {
	fs.writeFileSync(path.join(dir, "config.yml"), "setupVersion: 3\nmodelRoles:\n  default: fake/echo\n");
	fs.writeFileSync(path.join(dir, "models.yml"), `providers:\n  fake:\n    baseUrl: http://127.0.0.1:${model.port}/v1\n    apiKey: none\n    api: openai-completions\n    models:\n      - id: echo\n        name: Echo\n        contextWindow: 128000\n        maxTokens: 4096\n`);
	// Six seconds of work, begun in a terminal that is killed at once.
	const first = await terminal(`await client.ask("send", { to: "foreman", text: "slow 400 ${"on ".repeat(14)}finished" }); ${hello}`);
	expect(first).toMatch(/^\d+$/);
	const pid = Number(first);
	expect(alive(pid)).toBe(true);
	const line = await terminal(`for (let i = 0; i < 200; i++) { const { team, pid } = await client.ask("hello", { protocol: 1, build: "t" }); if (team.bots[0].line.includes("finished")) return pid; await Bun.sleep(50); } return "never"`);
	expect(Number(line)).toBe(pid);
	// Nothing to do and nobody looking.
	for (let i = 0; i < 400 && alive(pid); i++) await Bun.sleep(50);
	expect(alive(pid)).toBe(false);
	// The next terminal starts it again, with the chat.
	const again = await terminal(`return JSON.stringify([(await client.ask("hello", { protocol: 1, build: "t" })).pid, (await client.ask("history", { to: "foreman" })).items.length])`);
	const [next, entries] = JSON.parse(again) as [number, number];
	expect(next).not.toBe(pid);
	expect(entries).toBe(2);
});
