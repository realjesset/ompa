/**
 * Starts the engine: the user's own omp, headless, in a session of its own, so it goes on when the
 * terminal closes. Uses only what omp shares with extensions; its daemon's client is not part of that.
 */
import * as fs from "node:fs";
import * as path from "node:path";
import { getAgentDir, VERSION } from "@oh-my-pi/pi-coding-agent";
import { isCompiledBinary } from "@oh-my-pi/pi-utils";
import manifest from "../package.json";
import { Client } from "./client";
import { root } from "./engine/paths";
import { type News, PROTOCOL } from "./engine/protocol";

const START_MS = 30_000;
/** The engine's warnings and crashes; what it says about its work is in omp's own log. */
export const logPath = (): string => path.join(root(), "engine.log");
const MOST_LOG = 1024 * 1024;

function start(): void {
	fs.mkdirSync(root(), { recursive: true, mode: 0o700 });
	// omp's headless mode ends with its input. This pipe never ends: the engine holds both sides of it.
	const pipe = path.join(root(), "engine.in");
	if (!fs.existsSync(pipe)) Bun.spawnSync(["mkfifo", "-m", "600", pipe]);
	const stdin = fs.openSync(pipe, "r+");
	const log = logPath();
	const full = (fs.statSync(log, { throwIfNoEntry: false })?.size ?? 0) > MOST_LOG;
	const stderr = fs.openSync(log, full ? "w" : "a", 0o600);
	try {
		Bun.spawn(
			[
				process.execPath,
				...(isCompiledBinary() ? [] : [Bun.main]),
				...["--mode", "rpc", "--no-ui", "--no-session", "--no-extensions"],
				...["-e", path.join(import.meta.dir, "engine", "index.ts")],
			],
			{
				cwd: root(),
				// The folder of this omp profile.
				env: { ...process.env, PI_CODING_AGENT_DIR: getAgentDir(), OMPA_ENGINE: "1" },
				stdin,
				stdout: "ignore",
				stderr,
				detached: true,
			},
		).unref();
	} finally {
		fs.closeSync(stdin);
		fs.closeSync(stderr);
	}
}

async function until(news: (news: News) => void, gone: () => void): Promise<Client> {
	const deadline = Date.now() + START_MS;
	for (let pause = 25; Date.now() < deadline; pause = Math.min(250, pause * 1.5)) {
		const client = await Client.connect(news, gone);
		if (client) return client;
		await Bun.sleep(pause);
	}
	throw new Error(`The bots' engine did not start. See ${logPath()}`);
}

/** The running engine, started when there is none, and replaced when it is from an older ompa. */
export async function engine(news: (news: News) => void, gone: () => void): Promise<Client> {
	let client = await Client.connect(news, gone);
	if (!client) {
		start();
		client = await until(news, gone);
	}
	const build = `${manifest.version}+${VERSION}`;
	const hello = await client.ask("hello", { protocol: PROTOCOL, build });
	if (hello.protocol > PROTOCOL) {
		client.close();
		throw new Error("The bots run on a newer ompa. Restart omp to use it here");
	}
	// Bots at work are saved and go on in the new engine.
	if (hello.protocol < PROTOCOL || Bun.semver.order(manifest.version, hello.build.split("+")[0] ?? "0.0.0") > 0) {
		const old = client;
		const left = Promise.withResolvers<void>();
		old.socket.once("close", left.resolve);
		await old.ask("quit", {}).catch(() => {});
		await left.promise;
		start();
		client = await until(news, gone);
	}
	return client;
}
