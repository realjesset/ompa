/** The tools a bot has beside omp's own. */
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import type { Place } from "./protocol";
import { whenText } from "./routines";
import type { Team } from "./team";

export const say = (text: string) => ({ content: [{ type: "text" as const, text }], details: {} });
/** Asks the user whatever the bot's permission is, and shows them all of what they allow in plain lines. */
export const asks = <T>(about: (args: T) => string) => ({
	approval: () => ({ tier: "exec" as const, policy: "prompt" as const }),
	formatApprovalDetails: (args: unknown) => about(args as T),
});
export const PLACES: Record<Place, string> = { space: "a space of its own", computer: process.platform === "darwin" ? "this Mac" : "this computer" };
/** On one line, so that a text can't pass for another entry of the list. */
export const flat = (text: string) => text.replace(/\s+/g, " ").trim();

/** `seal` takes the user's secrets out of what leaves this chat: omp puts them into a tool's arguments. */
export function teamTools(pi: ExtensionAPI, team: Team, self: string, seal: <T>(value: T) => T): void {
	const { z } = pi.zod;
	/** One made by a bot never starts out among the user's files or free to change them, whatever they have set for their own. */
	const made = (access?: string) => ({ access: access === "read" || (!access && team.settings.bot_access === "read") ? ("read" as const) : ("ask" as const), place: "space" as const });
	pi.registerTool({
		name: "bots",
		label: "Bots",
		description: "Lists the bots on your team, what each does and whether it is at work, and the groups you are in.",
		parameters: z.object({}),
		approval: "read",
		loadMode: "essential",
		execute: async () => say(team.roster(self)),
	});
	pi.registerTool({
		name: "bot_message",
		label: "Message",
		description: "Writes to another bot of the team. Returns at once; its answer wakes you, so end your turn when nothing else is left to do.",
		parameters: z.object({ to: z.string().describe("The bot's @tag"), text: z.string().describe("What you need, complete in itself: it sees nothing of your conversation") }),
		approval: "read",
		loadMode: "essential",
		execute: async (_id, { to, text }) => say(`${team.message(self, to, seal(text))} has it. The answer wakes you.`),
	});
	pi.registerTool({
		name: "bot_create",
		label: "Add bots",
		description: "Adds bots to the user's team, all in one call. Only when the user asked for them. The user approves the list.",
		parameters: z.object({
			bots: z.array(z.object({
				name: z.string(),
				job: z.string().describe("Its one job, in a line"),
				voice: z.string().optional().describe("How it talks"),
				access: z.enum(["ask", "read"]).optional().describe("ask: commands and changes ask the user. read: it can only look. As the user has it set when left out"),
			})).min(1).max(8),
		}),
		...asks<{ bots: { name: string; job: string; voice?: string; access?: string }[] }>(({ bots }) =>
			bots.map(bot => `${flat(bot.name)}: ${flat(bot.job)}\n  ${made(bot.access).access === "read" ? "Read only" : "Asks before changes"}, in ${PLACES.space}${bot.voice ? `\n  Character: ${flat(bot.voice)}` : ""}`).join("\n")),
		loadMode: "essential",
		execute: async (_id, { bots }) => {
			team.createBots(seal(bots as { name: string; job: string; voice?: string; access?: "ask" | "read" }[]).map(({ job, ...bot }) => ({ ...bot, ...made(bot.access), role: job })));
			return say(`On the team now:\n${team.roster(self)}`);
		},
	});
	pi.registerTool({
		name: "group_create",
		label: "Open a group",
		description: "Opens a group chat for work several bots must sort out together, where the user can follow. The user approves it.",
		parameters: z.object({
			name: z.string(),
			topic: z.string().describe("What it is for, in a line"),
			members: z.array(z.string()).min(1).max(8).describe("Their @tags. Add yourself if you take part"),
			first: z.string().describe("Your opening message; tag whoever should start"),
		}),
		...asks<{ name: string; topic: string; members: string[]; first: string }>(({ name, topic, members, first }) =>
			`${flat(name)}: ${flat(topic)}\nWith ${flat(members.join(", "))}\nFirst message: ${first}`),
		loadMode: "essential",
		execute: async (_id, { name, topic, members, first }) => {
			team.mayTalk();
			const ids = (members as string[]).map(member => {
				const id = team.find(member);
				if (!id) throw new Error(`There is no bot called ${member}`);
				return id;
			});
			team.createRoom(name, seal(topic), [...new Set([self, ...ids])]);
			team.postRoom(self, name, seal(first));
			return say(`The group "${name}" is open and your message is in it.`);
		},
	});
	pi.registerTool({
		name: "routine_add",
		label: "Add a routine",
		description: "Wakes you at a time on certain days, or every so many minutes, to do a task in this conversation. Give `at` with `days`, or `every`.",
		parameters: z.object({
			name: z.string(),
			task: z.string().describe("Stands alone months from now: absolute paths, what to report, when to stay quiet"),
			at: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/).optional().describe("HH:MM, 24 hours"),
			days: z.array(z.number().int().min(0).max(6)).min(1).optional().describe("0 is Sunday. Every day when left out"),
			every: z.number().int().min(5).max(10_080).optional().describe("Minutes"),
		}),
		...asks<{ name: string; task: string; at?: string; days?: number[]; every?: number }>(({ name, task, at, days, every }) =>
			`${flat(name)}, ${whenText(at ? { at, days: days ?? [0, 1, 2, 3, 4, 5, 6] } : { every: every ?? 0 })}\n${task}`),
		loadMode: "essential",
		execute: async (_id, { name, task, at, days, every }) => {
			if ((at === undefined) === (every === undefined)) throw new Error("Give either `at` or `every`");
			const routine = team.addRoutine(self, seal(name), seal(task), at !== undefined ? { at, days: days ?? [0, 1, 2, 3, 4, 5, 6] } : { every: every ?? 0 });
			return say(`Saved: ${whenText(routine.when)}. Next: ${new Date(routine.next).toString()}`);
		},
	});
	pi.registerTool({
		name: "routine_list",
		label: "Routines",
		description: "Your routines, with their ids and next runs.",
		parameters: z.object({}),
		approval: "read",
		loadMode: "essential",
		execute: async () => say(team.routines(self).map(r => `${r.id} ${r.name}: ${whenText(r.when)}${r.on ? `, next ${new Date(r.next).toString()}` : ", paused"}\n  ${r.task}`).join("\n") || "You have none."),
	});
	pi.registerTool({
		name: "routine_remove",
		label: "Remove a routine",
		description: "Deletes one of your routines.",
		parameters: z.object({ id: z.string() }),
		approval: "read",
		loadMode: "essential",
		execute: async (_id, { id }) => {
			if (!team.routines(self).some(routine => routine.id === id)) throw new Error("That is not a routine of yours");
			team.routine(id, { remove: true });
			return say("Removed.");
		},
	});
}
