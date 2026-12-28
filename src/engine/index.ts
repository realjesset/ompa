/**
 * The engine: an extension of a headless `omp` that `../launch.ts` starts.
 * Living inside omp gives the bots the user's omp version, sign-ins, models and settings, all in one process.
 */
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";
import { logger, VERSION } from "@oh-my-pi/pi-coding-agent";
import { postmortem } from "@oh-my-pi/pi-utils";
import manifest from "../../package.json";
import { Vault } from "./secrets";
import { Server } from "./server";
import { Team } from "./team";

/** With no screen open and nothing to do, the engine ends after this long; the next screen starts it. */
const IDLE_MS = Number(process.env.OMPA_IDLE_MS ?? 5 * 60_000);

export default function engine(pi: ExtensionAPI): void {
	let started = false;
	pi.on("session_start", async (_event, ctx) => {
		if (started) return;
		started = true;
		try {
			await start(pi, ctx);
		} catch (error) {
			logger.error("ompa: the engine did not start", { error: error instanceof Error ? error.stack : String(error) });
			process.exit(1);
		}
	});
}

async function start(pi: ExtensionAPI, ctx: ExtensionContext): Promise<void> {
	let closed: Promise<void> | undefined;
	const close = (): Promise<void> => {
		server.close();
		return server.team.close();
	};
	const end = async () => {
		await (closed ??= close());
		process.exit(0);
	};
	const server = new Server(`${manifest.version}+${VERSION}`, () => void setTimeout(end, 20));
	// Before the team loads: a second engine must not touch the first one's files.
	if (!(await server.listen())) process.exit(0);
	server.team = new Team({ settings: pi.pi.settings, modelRegistry: ctx.modelRegistry, vault: new Vault(pi.pi.settings) }, server.news, server.watched, server.streamed);
	let quiet = 0;
	setInterval(() => {
		if (server.clients || !server.team.idle) quiet = Date.now();
		else if (Date.now() - quiet >= IDLE_MS) void end();
	}, Math.min(IDLE_MS, 15_000));
	quiet = Date.now();
	// omp ends the process on a signal, once what is registered here is done.
	postmortem.register("ompa", () => (closed ??= close()), { exitOnly: true });
}
