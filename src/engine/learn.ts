/**
 * What the team learns: skills, which are notes on how something is done, and tools, small bash scripts that run
 * where the bot works. All bots share them. They are not in omp's own skill folder on purpose: there the user's other
 * omp sessions would follow what a bot, apart from the user's files for good reason, may have picked up from a web page.
 */
import * as fs from "node:fs";
import * as path from "node:path";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { botHome, root } from "./paths";
import type { BotSpec } from "./protocol";
import { run, type Space } from "./space";
import type { Team } from "./team";
import { asks, flat, say } from "./tools";

const MOST_TEXT = 20_000;
const MOST_ITEMS = 60;
const MOST_OUT = 30_000;
const RUN_S = 600;

interface Input {
	name: string;
	about: string;
}
export interface Learned {
	kind: "skill" | "tool";
	name: string;
	/** When a skill is of use, or what a tool does. */
	about: string;
	/** The bot that saved it. */
	by: string;
	/** The skill's Markdown, or the tool's script. */
	text: string;
	input?: Input[];
}

export const slug = (name: string): string => name.toLowerCase().replace(/[^a-z0-9]+/g, "-").slice(0, 40).replace(/^-+|-+$/g, "");
const short = (text: string, most: number): string => flat(text).slice(0, most);

export class Lessons {
	readonly #items = new Map<string, Learned>();

	constructor() {
		let files: string[] = [];
		try {
			files = fs.readdirSync(this.#dir);
		} catch (error) {
			if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
		}
		for (const file of files.filter(file => file.endsWith(".json")).sort()) {
			const item = JSON.parse(fs.readFileSync(path.join(this.#dir, file), "utf8")) as Learned;
			this.#items.set(this.#key(item.kind, item.name), item);
		}
	}

	get #dir(): string {
		return path.join(root(), "learned");
	}

	#key(kind: Learned["kind"], name: string): string {
		return `${kind}-${slug(name)}`;
	}

	get all(): Learned[] {
		return [...this.#items.values()];
	}

	get(kind: Learned["kind"], name: string): Learned {
		const item = this.#items.get(this.#key(kind, name));
		if (!item) throw new Error(`There is no ${kind} called ${name}.\n${this.list()}`);
		return item;
	}

	/** Keeps it for good, in place of one of that name. Returns the name it goes by. */
	save(item: Learned): string {
		const name = slug(item.name);
		if (!name) throw new Error("The name needs letters or digits");
		if (!item.text.trim()) throw new Error(`The ${item.kind} is empty`);
		if (item.text.length > MOST_TEXT) throw new Error(`Keep it under ${MOST_TEXT} characters`);
		const key = this.#key(item.kind, name);
		if (!this.#items.has(key) && this.#items.size >= MOST_ITEMS) throw new Error(`The team has ${MOST_ITEMS} skills and tools, which is the most. Merge or remove some first`);
		const kept = { ...item, name, about: short(item.about, 200) };
		fs.mkdirSync(this.#dir, { recursive: true, mode: 0o700 });
		const file = path.join(this.#dir, `${key}.json`);
		fs.writeFileSync(`${file}.next`, JSON.stringify(kept, null, "\t"), { mode: 0o600 });
		fs.renameSync(`${file}.next`, file);
		this.#items.set(key, kept);
		return name;
	}

	remove(kind: Learned["kind"], name: string): void {
		const item = this.get(kind, name);
		const key = this.#key(item.kind, item.name);
		fs.rmSync(path.join(this.#dir, `${key}.json`), { force: true });
		this.#items.delete(key);
	}

	list(): string {
		const lines = (kind: Learned["kind"]): string[] =>
			this.all.filter(item => item.kind === kind).map(({ name, about, input }) => `- \`${name}\`: ${about}${input?.length ? `. Input: ${input.map(one => `${one.name} (${one.about})`).join(", ")}` : ""}`);
		const [skills, tools] = [lines("skill"), lines("tool")];
		return [
			...(skills.length ? ["Skills. Read the one that fits with `skill_read` before you start:", ...skills] : []),
			...(tools.length ? ["Tools the team made. Run them with `my_tool`:", ...tools] : []),
		].join("\n") || "Nothing yet.";
	}
}

export function learnTools(pi: ExtensionAPI, team: Team, bot: BotSpec, space: Space, seal: <T>(value: T) => T): void {
	const { z } = pi.zod;
	const { lessons } = team;
	/** As the user has it set when the bot wants to save. */
	const learns = <T>(about: (args: T) => string) => ({
		...asks(about),
		approval: () => (team.settings.learn === "ask" ? { tier: "write" as const, policy: "prompt" as const } : { tier: "read" as const, policy: "allow" as const }),
	});
	const mayLearn = (): void => {
		if (team.settings.learn === "off") throw new Error("The user has turned learning off. Nothing was changed");
	};
	const name = z.string().describe("Two to four words");
	pi.registerTool({
		name: "skill_read",
		label: "Read a skill",
		description: "Reads a skill the team saved.",
		parameters: z.object({ name: z.string().describe("Its name, as listed") }),
		approval: "read",
		loadMode: "essential",
		execute: async (_id, { name }) => say(lessons.get("skill", name).text),
	});
	pi.registerTool({
		name: "skill_save",
		label: "Save a skill",
		description: "Saves how something is done, for the whole team and for good: what worked, in which order, what to avoid, what the user prefers. Replaces one of the same name. Never passwords or keys.",
		parameters: z.object({ name, about: z.string().describe("When to use it, in one line"), text: z.string().describe("The skill in Markdown: short, exact, complete in itself") }),
		...learns<{ name: string; about: string; text: string }>(({ name, about, text }) => `${flat(name)}: ${flat(about)}\n\n${text}`),
		loadMode: "essential",
		execute: async (_id, given) => {
			mayLearn();
			const item = seal(given) as { name: string; about: string; text: string };
			return say(`Saved as \`${lessons.save({ kind: "skill", by: bot.name, ...item })}\`. The other bots see it from their next start.`);
		},
	});
	pi.registerTool({
		name: "tool_save",
		label: "Make a tool",
		description: "Saves a bash script as a tool for the whole team, for something that comes up again. Try the script first. Replaces one of the same name. Never passwords or keys.",
		parameters: z.object({
			name,
			about: z.string().describe("What it does, in one line"),
			input: z.array(z.object({ name: z.string().regex(/^[A-Za-z]\w*$/).describe("Letters and digits"), about: z.string().describe("What to give") })).max(12).optional()
				.describe("Its inputs. The script finds each in the variable IN_<NAME>, in capitals"),
			script: z.string().describe("The bash script. It prints its result"),
		}),
		...learns<{ name: string; about: string; script: string }>(({ name, about, script }) => `${flat(name)}: ${flat(about)}\n\n${script}`),
		loadMode: "essential",
		execute: async (_id, given) => {
			mayLearn();
			const { script, input = [], ...item } = seal(given) as { name: string; about: string; input?: Input[]; script: string };
			const saved = lessons.save({ kind: "tool", by: bot.name, ...item, text: script, input: input.map(one => ({ name: one.name, about: short(one.about, 120) })) });
			return say(`Saved. Run it with \`my_tool\` and the name \`${saved}\`.`);
		},
	});
	pi.registerTool({
		name: "my_tool",
		label: "Run a tool of the team",
		description: "Runs a tool the team made. It runs where you work.",
		parameters: z.object({ name: z.string().describe("Its name, as listed"), input: z.record(z.string(), z.union([z.string(), z.number(), z.boolean()])).optional().describe("A value for each of its inputs") }),
		// On the user's computer it always asks and shows what would run: a bot kept in a space may have written it.
		...asks<{ name: string; input?: Record<string, unknown> }>(({ name, input = {} }) => {
			const values = Object.entries(input).map(([key, value]) => `${flat(key)}: ${flat(String(value))}`);
			return [lessons.get("tool", name).text, ...(values.length ? ["", "With", ...values] : [])].join("\n");
		}),
		...(bot.place === "space" ? { approval: () => ({ tier: "exec" as const, policy: "allow" as const }) } : {}),
		loadMode: "essential",
		execute: async (_id, { name, input = {} }, signal) => {
			const tool = lessons.get("tool", name);
			const unknown = Object.keys(input).find(key => !tool.input?.some(one => one.name === key));
			if (unknown) throw new Error(`\`${tool.name}\` has no input called ${unknown}`);
			const given = (tool.input ?? []).map(one => `IN_${one.name.toUpperCase()}=${input[one.name] ?? ""}`);
			const command = ["env", ...given, "bash", "-c", `exec 2>&1\n${tool.text}`];
			const options = { seconds: RUN_S, ...(signal ? { signal } : {}) };
			const ran = await (bot.place === "space" ? space.exec(command, options) : run(["env", "-C", botHome(bot.id), ...command.slice(1)], options));
			const out = ran.out.toString();
			const said = (out.length > MOST_OUT ? `${out.slice(0, MOST_OUT)}\n[Cut here]` : out).trim();
			if (ran.code !== 0) throw new Error(`${said || ran.err.trim()}\n[Exit code ${ran.code}. If the tool is at fault, mend it with \`tool_save\`.]`);
			return say(said || "Done.");
		},
	});
	pi.registerTool({
		name: "learned_remove",
		label: "Forget",
		description: "Removes a skill or tool of the team that is wrong or no longer needed.",
		parameters: z.object({ kind: z.enum(["skill", "tool"]), name: z.string().describe("Its name, as listed") }),
		...learns<{ kind: string; name: string }>(({ kind, name }) => `The ${kind} ${flat(name)}`),
		loadMode: "essential",
		execute: async (_id, { kind, name }) => {
			mayLearn();
			lessons.remove(kind, name);
			return say("Removed.");
		},
	});
}
