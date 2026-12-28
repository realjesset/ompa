/**
 * A bot's own space: a container in the engine this machine already has or, on a Mac without one, a macOS
 * sandbox around one folder. The bot's files are in `space/`, which the container shows at the path omp takes
 * for the bot's home. The real folder at that path stays empty: omp reads settings, extensions and git's
 * configuration from there, and a bot that could write them would run code outside its space.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { botDir, botHome, root, spaceDir } from "./paths";
import type { BotSpec } from "./protocol";

const HOME = os.homedir();
const MAC = process.platform === "darwin";
export const PATH = [process.env.PATH, "/opt/homebrew/bin", "/usr/local/bin", path.join(HOME, ".local/bin")].join(":");
const BASE = "debian:stable-slim";
const MEMORY = "4g";
const START_MS = 60_000;
/** Pulling the first image over a slow line. */
const PULL_S = 900;
const SETUP_S = 1800;
export const NO_ENGINE = "This computer has no container app that ompa knows. Install Docker, Podman or OrbStack, or let the bot work on the computer itself with /where computer.";

export interface Ran {
	code: number;
	out: Buffer;
	err: string;
}

export async function run(argv: string[], { stdin, signal, seconds = 60, env }: { stdin?: string; signal?: AbortSignal; seconds?: number; env?: Record<string, string> } = {}): Promise<Ran> {
	const child = Bun.spawn(argv, {
		cwd: "/",
		env: { ...process.env, PATH, ...env },
		stdin: stdin === undefined ? "ignore" : Buffer.from(stdin),
		stdout: "pipe",
		stderr: "pipe",
		timeout: seconds * 1000,
		killSignal: "SIGKILL",
		...(signal ? { signal } : {}),
	});
	const [out, err, code] = await Promise.all([new Response(child.stdout).arrayBuffer(), new Response(child.stderr).text(), child.exited]);
	return { code, out: Buffer.from(out), err };
}

async function must(argv: string[], what: string, seconds?: number): Promise<void> {
	const { code, err } = await run(argv, { seconds });
	if (code !== 0) throw new Error(`${what}: ${err.trim() || `exit code ${code}`}`);
}

// ─── Container apps ───────────────────────────────────────────────────────

const app = (name: string): string | undefined => ["/Applications", path.join(HOME, "Applications")].map(dir => path.join(dir, `${name}.app`)).find(dir => fs.existsSync(dir));
const which = (name: string): string | undefined => Bun.which(name, { PATH }) ?? undefined;

interface Engine {
	name: string;
	/** Absent for Podman, whose own client finds it. */
	sock?: string;
	installed: () => boolean;
	/** Opens it; its app by default. */
	start?: () => string[];
}

const ENGINES: Engine[] = [
	{ name: "OrbStack", sock: path.join(HOME, ".orbstack/run/docker.sock"), installed: () => !!app("OrbStack") },
	{ name: "Kiri", sock: path.join(HOME, ".kiri/run/docker.sock"), installed: () => !!(app("Kiri") ?? which("kiri")), start: () => [which("kiri") ?? `${app("Kiri")}/Contents/MacOS/kiri`, "engine", "start"] },
	{ name: "Dory", sock: path.join(HOME, ".dory/dory.sock"), installed: () => !!app("Dory") },
	{ name: "Docker", sock: path.join(HOME, ".docker/run/docker.sock"), installed: () => !!app("Docker") },
	{ name: "Colima", sock: path.join(HOME, ".colima/default/docker.sock"), installed: () => !!which("colima"), start: () => ["colima", "start"] },
	{ name: "Rancher Desktop", sock: path.join(HOME, ".rd/docker.sock"), installed: () => !!app("Rancher Desktop") },
	{ name: "Docker", sock: "/var/run/docker.sock", installed: () => false },
	{ name: "Docker", sock: path.join(process.env.XDG_RUNTIME_DIR ?? "/nowhere", "docker.sock"), installed: () => false },
	{ name: "Podman", installed: () => !!which("podman"), start: () => ["podman", "machine", "start"] },
];

/** Any Docker client talks to any of these engines, so the first one found does. */
function docker(): string | undefined {
	const inside = (name: string, file: string): string[] => [app(name)].flatMap(dir => (dir ? [path.join(dir, file)] : []));
	return which("docker") ?? [
		...[".orbstack", ".dory", ".rd", ".docker"].map(dir => path.join(HOME, dir, "bin/docker")),
		...inside("Kiri", "Contents/Resources/bin/docker"),
		...inside("OrbStack", "Contents/MacOS/xbin/docker"),
		...inside("Docker", "Contents/Resources/bin/docker"),
	].find(file => fs.existsSync(file));
}

function client({ sock }: { sock?: string }): string[] | undefined {
	const file = sock ? docker() : which("podman");
	return file ? [file, ...(sock ? ["-H", `unix://${sock}`] : [])] : undefined;
}

async function up(engine: { sock?: string }): Promise<boolean> {
	const cli = client(engine);
	if (!cli || (engine.sock && !fs.existsSync(engine.sock))) return false;
	return (await run([...cli, "info"], { seconds: 6 })).code === 0;
}

/** One that runs, else one that can be started. */
async function findEngine(): Promise<Engine | undefined> {
	for (const engine of ENGINES) if (await up(engine)) return engine;
	return ENGINES.find(engine => engine.installed() && client(engine));
}

// ─── The space ────────────────────────────────────────────────────────────

/**
 * Runs a command in a process group of its own. Its input is a pipe that ends only when this side is gone, however
 * that happened, and then the group is stopped: a killed client would otherwise leave it running in the container.
 */
const INSIDE = `exec 3<&0
setsid bash -c "$1" </dev/null 3<&- & p=$!
( cat <&3 >/dev/null; kill -TERM -$p; sleep 1; kill -KILL -$p ) >/dev/null 2>&1 & w=$!
exec 3<&-
wait $p; s=$?
kill $w 2>/dev/null
exit $s`;

const quote = (text: string): string => `'${text.replaceAll("'", `'\\''`)}'`;
const literal = (text: string): string => text.replace(/[\\"]/g, "\\$&");

/** Programs the user has under their home folder; never the settings or keys next to them. */
const TOOLS = [".bun/bin", ".cargo/bin", ".rustup/toolchains", ".nvm/versions", ".local/share/mise/installs", ".deno/bin", ".pyenv/versions", "go/bin"].map(dir => path.join(HOME, dir));

export class Space {
	#last: Promise<unknown> = Promise.resolve();

	constructor(
		readonly spec: BotSpec,
		/** What is known of the space has changed and wants saving. */
		readonly changed: () => void,
	) {}

	/** The bot's files as this machine sees them. */
	get files(): string {
		return spaceDir(this.spec.id);
	}

	/** The bot's home as the bot sees it. */
	get home(): string {
		return this.spec.box?.kind === "sandbox" ? this.files : botHome(this.spec.id);
	}

	/** Settles, once for good, what the space is. `false`: there is nothing here to make one with. */
	async choose(): Promise<boolean> {
		if (this.spec.box) return true;
		const engine = await findEngine();
		if (!engine && !MAC) return false;
		this.spec.box = engine ? { kind: "container", engine: engine.name, ...(engine.sock ? { sock: engine.sock } : {}) } : { kind: "sandbox" };
		this.changed();
		return true;
	}

	/** Has the space ready, with the user's folders as they are now. */
	ready(): Promise<void> {
		const next = this.#last.then(() => this.#make());
		this.#last = next.catch(() => {});
		return next;
	}

	/** What its container is called. */
	get name(): string {
		return `ompa-${this.spec.id}-${Bun.hash(botDir(this.spec.id)).toString(36)}`;
	}

	get #hold(): string {
		return path.join(botDir(this.spec.id), "hold");
	}

	get #recipe(): string {
		return path.join(botDir(this.spec.id), "setup.sh");
	}

	/** The mounts of a container are fixed for its life; this says which it was made with. */
	get #shape(): string {
		return Bun.hash(JSON.stringify(this.spec.folders ?? [])).toString(36);
	}

	#cli(): string[] {
		const { box } = this.spec;
		const cli = box?.kind === "container" ? client(box) : undefined;
		if (!cli) throw new Error(box?.kind === "container" ? `${box.engine} is not on this computer any more. Install it again, or choose anew where the bot works with /where.` : NO_ENGINE);
		return cli;
	}

	async #make(): Promise<void> {
		fs.mkdirSync(path.join(this.files, ".tmp"), { recursive: true, mode: 0o700 });
		fs.mkdirSync(botHome(this.spec.id), { recursive: true, mode: 0o700 });
		if (!(await this.choose())) throw new Error(NO_ENGINE);
		const { box } = this.spec;
		if (box?.kind !== "container") return;
		const cli = this.#cli();
		const { name } = this;
		const own = `ompa-space/${name}`;
		if (!fs.existsSync(this.#hold)) await must(["mkfifo", "-m", "600", this.#hold], "The space could not be prepared");
		const look = async (): Promise<{ on: boolean; shape: string } | undefined> => {
			const { code, out } = await run([...cli, "inspect", "-f", '{{.State.Running}} {{index .Config.Labels "dev.ompa.folders"}}', name], { seconds: 10 });
			const [on, shape = ""] = out.toString().trim().split(" ");
			return code === 0 ? { on: on === "true", shape } : undefined;
		};
		let state = await look();
		if (!state && !(await up(box))) {
			await this.#start(box.engine, box);
			state = await look();
		}
		if (state && state.shape !== this.#shape) {
			// What is installed stays: the next container goes on from an image of this one.
			await must([...cli, "commit", name, own], "The space could not be saved", PULL_S);
			await must([...cli, "rm", "-f", name], "The space could not be made anew");
			state = undefined;
		}
		if (state?.on) return;
		if (state) return must([...cli, "start", name], "The container did not start");
		const has = async (image: string): Promise<boolean> => (await run([...cli, "image", "inspect", image], { seconds: 20 })).code === 0;
		const image = (await has(own)) ? own : BASE;
		if (image === BASE && !(await has(BASE))) await must([...cli, "pull", "-q", BASE], `${BASE} could not be fetched`, PULL_S);
		const mount = (from: string, to: string, write: boolean): string[] => ["--mount", `type=bind,source=${from},target=${to}${write ? "" : ",readonly"}`];
		await must([
			...cli, "run", "-d", "--init", "--name", name, "--hostname", this.spec.id, "--label", `dev.ompa.folders=${this.#shape}`,
			"--security-opt", "no-new-privileges", "--cap-drop", "NET_RAW", "--cap-drop", "MKNOD", "--pids-limit", "2048", "--memory", MEMORY,
			...mount(this.files, this.home, true), ...(this.spec.folders ?? []).flatMap(folder => mount(folder.path, folder.path, folder.write)),
			"-e", `HOME=${this.home}`, "-e", "LANG=C.UTF-8", "-w", this.home, image, "sleep", "infinity",
		], "The container could not be made", PULL_S);
		// A new engine, or the image is gone: the bot's own recipe brings its tools back.
		if (image === BASE && fs.existsSync(this.#recipe)) await run(this.#argv(["bash", "-s"]), { stdin: fs.readFileSync(this.#recipe, "utf8"), seconds: SETUP_S });
	}

	async #start(name: string, box: { sock?: string }): Promise<void> {
		const engine = ENGINES.find(engine => engine.name === name && engine.sock === box.sock);
		if (engine?.installed()) await run(engine.start?.() ?? ["open", "-ga", name], { seconds: START_MS / 1000 });
		for (const end = Date.now() + START_MS; Date.now() < end; await Bun.sleep(500)) if (await up(box)) return;
		throw new Error(`${name} did not start. Open it once, then try again.`);
	}

	/** `command` as it runs in the space, for this machine. */
	#argv(command: string[]): string[] {
		if (this.spec.box?.kind === "container") return [...this.#cli(), "exec", "-i", "-w", this.home, this.name, ...command];
		const bins = [path.join(HOME, ".bun/bin"), path.join(HOME, ".cargo/bin"), ...new Bun.Glob("*/*/bin").scanSync({ cwd: fs.existsSync(TOOLS[4] ?? "") ? (TOOLS[4] ?? "/") : "/var/empty", absolute: true, onlyFiles: false })];
		const own = [path.join(this.home, ".local/bin"), path.join(this.home, "bin")];
		const cert = ["/opt/homebrew/etc/ca-certificates/cert.pem", "/etc/ssl/cert.pem"].find(file => fs.existsSync(file));
		return [
			"/usr/bin/env", "-i", `HOME=${this.home}`, "USER=bot", `TMPDIR=${path.join(this.home, ".tmp")}`, "LANG=en_US.UTF-8",
			`PATH=${[...own, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", ...bins].join(":")}`, ...(cert ? [`CURL_CA_BUNDLE=${cert}`] : []),
			"/usr/bin/sandbox-exec", "-D", `HOME=${fs.realpathSync(this.files)}`, "-p", this.#profile(), "/bin/bash", "-c", 'cd "$HOME" && exec "$@"', "bash", ...command,
		];
	}

	#profile(): string {
		const allow = (what: string, dir: string): string => `(allow ${what} (subpath "${literal(dir)}"))`;
		return [
			fs.readFileSync(path.join(import.meta.dir, "space.sb"), "utf8"),
			...(this.spec.folders ?? []).map(folder => allow(folder.write ? "file-read* file-write*" : "file-read*", folder.path)),
			...TOOLS.filter(dir => fs.existsSync(dir)).map(dir => allow("file-read*", fs.realpathSync(dir))),
		].join("\n");
	}

	/** The command line that runs `command` in the space, for a shell of this machine. */
	async line(command: string): Promise<string> {
		await this.ready();
		const argv = this.spec.box?.kind === "container"
			? ["/bin/sh", "-c", 'exec "$@" <>"$0"', this.#hold, ...this.#argv(["bash", "-c", INSIDE, "bash", command])]
			: this.#argv(["/bin/bash", "-c", command]);
		return argv.map(quote).join(" ");
	}

	/** Runs a program in the space and waits for it. */
	async exec(command: string[], options: { stdin?: string; signal?: AbortSignal; seconds?: number } = {}): Promise<Ran> {
		await this.ready();
		return run(this.#argv(command), options);
	}

	/** Installs what the bot needs, and keeps the script for a space made anew. */
	async setup(script: string, signal?: AbortSignal): Promise<Ran> {
		const ran = await this.exec(["bash", "-s"], { stdin: `exec 2>&1\n${script}`, seconds: SETUP_S, ...(signal ? { signal } : {}) });
		if (ran.code === 0) fs.writeFileSync(this.#recipe, script, { mode: 0o600 });
		return ran;
	}

	/** A path as the bot writes it, as the space knows it. */
	at(given: string): string {
		if (given === "~") return this.home;
		return path.resolve(this.home, given.replace(/^~\//, ""));
	}

	/** Copies `from`, in the bot's home, to `to` on this machine. Returns where the one before went, if one was there. */
	async deliver(from: string, to: string, replace: boolean): Promise<{ at: string; before?: string }> {
		const files = fs.realpathSync(this.files);
		const src = path.join(files, path.relative(this.home, this.at(from)));
		const stat = fs.lstatSync(src, { throwIfNoEntry: false });
		if (!stat) throw new Error(`There is no ${from} in your home.`);
		if (!stat.isFile() && !stat.isDirectory()) throw new Error("Only files and folders can be delivered, not links.");
		// A link among the folders above it could lead out of the space.
		if (src === files || fs.realpathSync.native(src) !== src || !src.startsWith(files + path.sep)) throw new Error("`from` must be a file or folder in your home.");
		const want = untilde(to).replace(/\/+$/, "");
		if (!path.isAbsolute(want)) throw new Error("`to` must be an absolute path on the user's computer.");
		const parent = realFolder(path.dirname(want));
		const at = path.join(parent, path.basename(want));
		guarded(at);
		if (!same(at, want)) throw new Error(`That path leads to ${at}. Ask for that exact path.`);
		const taken = (): boolean => fs.lstatSync(at, { throwIfNoEntry: false }) !== undefined;
		if (taken() && !replace) throw new Error(`${at} is already there. Choose another name, or ask the user whether to replace it and then set \`replace\`.`);
		// Whole or not at all: it is moved into place once it is all there.
		const stage = fs.mkdtempSync(path.join(parent, ".ompa-delivery-"));
		try {
			const item = path.join(stage, "item");
			await must(["cp", "-RP", src, item], "Copying failed", 600);
			const before = taken() ? await aside(at) : undefined;
			fs.renameSync(item, at);
			return { at, ...(before ? { before } : {}) };
		} finally {
			fs.rmSync(stage, { recursive: true, force: true });
		}
	}

	/** Removes the container and its image. The bot's files stay. */
	async drop(): Promise<void> {
		await this.#last;
		const { box } = this.spec;
		if (box?.kind !== "container" || !(await up(box))) return;
		await run([...this.#cli(), "rm", "-f", this.name]);
		await run([...this.#cli(), "rmi", `ompa-space/${this.name}`]);
	}
}

// ─── The border ───────────────────────────────────────────────────────────

const untilde = (given: string): string => given.replace(/^~(?=\/|$)/, HOME);
const within = (dir: string, file: string): boolean => file === dir || file.startsWith(dir + path.sep);
/** macOS keeps `/tmp` in `/private`. */
const same = (real: string, want: string): boolean => real === want || (MAC && real === `/private${want}`);

function realFolder(dir: string): string {
	const real = fs.existsSync(dir) ? fs.realpathSync.native(dir) : undefined;
	if (!real || !fs.statSync(real).isDirectory()) throw new Error(`There is no folder ${dir} on the user's computer.`);
	return real;
}

/** Settings, keys and the system: not for bots in a space, even if a tired user says yes. */
function guarded(real: string): void {
	const home = fs.realpathSync.native(HOME);
	const own = fs.realpathSync.native(root());
	const [first = ""] = path.relative(home, real).split(path.sep);
	if (within(real, home)) throw new Error(`${real} is too much. Ask for the one folder you need.`);
	if (within(own, real) || within(real, own) || (within(home, real) && (first.startsWith(".") || (MAC && first === "Library")))) {
		throw new Error(`${real} holds the user's settings and keys, which stay closed to bots in a space of their own.`);
	}
	const open = MAC ? /^(\/Volumes\/[^/]+|\/private\/tmp|\/Users\/Shared)\/./ : /^\/(tmp|mnt|media|srv)\/./;
	if (!within(home, real) && !open.test(real)) throw new Error(`${real} is part of the system, which stays closed to bots in a space of their own.`);
}

/** The folder behind `given`, when it may be opened to a bot. */
export function openable(given: string): string {
	const want = untilde(given).replace(/\/+$/, "");
	if (!path.isAbsolute(want)) throw new Error("Give the absolute path.");
	const real = realFolder(want);
	if (/[,\t\n]/.test(real)) throw new Error("Folders with a comma or a tab in their path can't be opened.");
	guarded(real);
	// The user read one path on the card and must not have opened another.
	if (!same(real, want)) throw new Error(`${given} leads to ${real}. Ask for that path, so that the user sees it.`);
	return real;
}

/** Moves the user's own file out of the way: to the Trash on a Mac, else into ompa's folder. */
async function aside(file: string): Promise<string> {
	const dir = MAC ? path.join(HOME, ".Trash") : path.join(root(), "replaced");
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	let to = path.join(dir, path.basename(file));
	for (let n = 2; fs.existsSync(to); n++) to = path.join(dir, `${path.basename(file)} ${n}`);
	await must(["mv", file, to], "The one before could not be moved away", 600);
	return MAC ? "the Trash" : dir;
}
