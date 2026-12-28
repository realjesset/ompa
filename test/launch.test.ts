/** The engine as a screen starts it: by one terminal, and still there when that one is gone. */
import { afterAll, expect, setDefaultTimeout, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import manifest from "../package.json";
import tern from "../plugin/plugin.toml";
import { fakeModel } from "./model";

setDefaultTimeout(150_000);
// A socket path is short, so not the system's long temp folder.
const dir = fs.realpathSync(fs.mkdtempSync("/tmp/ompa-l-"));
const model = fakeModel();
const env = { ...process.env, PI_CODING_AGENT_DIR: dir, OMPA_IDLE_MS: "25000" } as Record<string, string>;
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
	const told = Promise.withResolvers<string>();
	using ear = Bun.serve({
		port: 0,
		hostname: "127.0.0.1",
		async fetch(request) {
			told.resolve(await request.text());
			return new Response();
		},
	});
	fs.writeFileSync(file, `import { engine } from ${JSON.stringify(path.join(import.meta.dir, "../src/launch.ts"))};
export default pi => pi.on("session_start", async () => {
	let text, heard = () => {};
	try { const client = await engine(news => heard(news), () => {}); text = await (async () => { ${body} })(); }
	catch (error) { text = "ERROR " + error.stack; }
	await fetch(${JSON.stringify(ear.url.href)}, { method: "POST", body: String(text) });
});`);
	const omp = Bun.spawn(["omp", "--mode", "rpc", "--no-session", "--no-extensions", "-e", file], { cwd: dir, env, stdin: "pipe", stdout: "ignore", stderr: "pipe" });
	const errors = new Response(omp.stderr).text();
	try {
		return await Promise.race([told.promise, omp.exited.then(async code => `omp ended with ${code}: ${await errors}`)]);
	} finally {
		omp.kill("SIGKILL");
		await omp.exited;
	}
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
	const first = await terminal(`await client.ask("send", { to: "monogram", text: "slow 400 ${"on ".repeat(14)}finished" }); ${hello}`);
	expect(first).toMatch(/^\d+$/);
	const pid = Number(first);
	expect(alive(pid)).toBe(true);
	const line = await terminal(`const finished = team => team.bots[0].line.includes("finished");
	const later = Promise.withResolvers();
	heard = news => { if (news.ev === "team" && finished(news.team)) later.resolve(); };
	const { team, pid } = await client.ask("hello", { protocol: 1, build: "t" });
	if (!finished(team)) await later.promise;
	return pid`);
	expect(Number(line)).toBe(pid);
	// Nothing to do and nobody looking. A real wait: the engine is a detached process with a clock of its own,
	// not a child whose end we could await, and connecting to it would keep it alive.
	for (let i = 0; i < 1000 && alive(pid); i++) await Bun.sleep(50);
	expect(alive(pid)).toBe(false);
	// The next terminal starts it again, with the chat.
	const again = await terminal(`return JSON.stringify([(await client.ask("hello", { protocol: 1, build: "t" })).pid, (await client.ask("history", { to: "monogram" })).items.length])`);
	const [next, entries] = JSON.parse(again) as [number, number];
	expect(next).not.toBe(pid);
	expect(entries).toBe(2);
	// A screen that isn't omp's, over a pipe, finds that same engine.
	const pipe = Bun.spawn(["/bin/sh", path.join(import.meta.dir, "../src/connect.sh")], { env, stdin: "pipe", stdout: "pipe", stderr: "inherit" });
	pipe.stdin.write(`${JSON.stringify({ id: 1, op: "hello", params: { protocol: 1, build: "t" } })}\n`);
	pipe.stdin.flush();
	const reader = pipe.stdout.getReader();
	const decoder = new TextDecoder();
	let said = "";
	while (!said.includes("\n")) {
		const { value, done } = await reader.read();
		if (done) break;
		said += decoder.decode(value, { stream: true });
	}
	pipe.kill();
	expect(JSON.parse(said.split("\n")[0] ?? "").result.pid).toBe(next);
});

// The Tern half puts ompa into omp when that is the older one: apart, it would do so at every start.
test("both halves are the same version", () => {
	expect(tern.version).toBe(manifest.version);
});
