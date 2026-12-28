/**
 * Starts the engine when the user logs in, so that routines go on after a restart: a launch agent of macOS that runs
 * `connect.sh`. With nothing to do the engine ends again by itself.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { getAgentDir } from "@oh-my-pi/pi-coding-agent";
import { logPath } from "../launch";

/** Each omp profile has an engine of its own, and so a launch agent of its own. */
function label(): string {
	const dir = getAgentDir();
	return dir === path.join(os.homedir(), ".omp/agent") ? "dev.ompa.engine" : `dev.ompa.engine.${Bun.hash(dir).toString(36)}`;
}

const file = (): string => path.join(os.homedir(), "Library/LaunchAgents", `${label()}.plist`);
const xml = (text: string): string => text.replace(/[&<>]/g, char => `&#${char.charCodeAt(0)};`);

export function plist(): string {
	const strings = (values: string[]): string => values.map(value => `\t\t<string>${xml(value)}</string>`).join("\n");
	const env = { PI_CODING_AGENT_DIR: getAgentDir(), PATH: process.env.PATH ?? "/usr/bin:/bin" };
	// Through the user's own shell: that is where many keep their models' keys. All of it is one process that ends up as
	// omp, so what macOS asks the user for, such as their Documents, it asks for omp and not for a shell.
	const argv = [process.env.SHELL || "/bin/zsh", "-ilc", 'exec /bin/sh "$0" --engine', path.join(import.meta.dir, "..", "connect.sh")];
	return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${xml(label())}</string>
	<key>ProgramArguments</key>
	<array>
${strings(argv)}
	</array>
	<key>EnvironmentVariables</key>
	<dict>
${Object.entries(env).map(([key, value]) => `\t\t<key>${key}</key>\n\t\t<string>${xml(value)}</string>`).join("\n")}
	</dict>
	<key>RunAtLoad</key>
	<true/>
	<key>StandardErrorPath</key>
	<string>${xml(logPath())}</string>
</dict>
</plist>
`;
}

/** From the next login on. */
export function atLogin(on: boolean): void {
	if (process.platform !== "darwin") {
		if (on) throw new Error("Starting at login works only on a Mac so far");
		return;
	}
	const at = file();
	if (!on) {
		// The engine of this login may be the one that runs right now, and goes on.
		fs.rmSync(at, { force: true });
		return;
	}
	const text = plist();
	if (fs.existsSync(at) && fs.readFileSync(at, "utf8") === text) return;
	fs.mkdirSync(path.dirname(at), { recursive: true });
	fs.writeFileSync(at, text, { mode: 0o644 });
}
