import * as os from "node:os";
import * as path from "node:path";
import { getAgentDir } from "@oh-my-pi/pi-coding-agent";

/** ompa's own folder, inside omp's: each omp profile has a team of its own. */
export function root(): string {
	return path.join(getAgentDir(), "ompa");
}

/** Where the engine listens. A socket's path can't be long, so a deep folder gets a short one. */
export function socketPath(): string {
	const direct = path.join(root(), "engine.sock");
	if (Buffer.byteLength(direct) <= 100) return direct;
	return path.join(os.tmpdir(), `ompa-${process.getuid?.() ?? 0}-${Bun.hash(direct).toString(36)}.sock`);
}

/** A bot's folder: its character, and the directory its omp session works in. */
export function botDir(id: string): string {
	return path.join(root(), "bots", id);
}
export function botHome(id: string): string {
	return path.join(botDir(id), "home");
}
/** What a bot in a space of its own has written, see `space.ts`. omp never works in here. */
export function spaceDir(id: string): string {
	return path.join(botDir(id), "space");
}
export function soulPath(id: string): string {
	return path.join(botDir(id), "SOUL.md");
}
export function roomPath(id: string): string {
	return path.join(root(), "rooms", `${id}.jsonl`);
}
