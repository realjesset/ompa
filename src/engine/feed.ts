/**
 * A chat for a screen that can't read omp's session entries, such as ompa's in Tern: the blocks omp's own screen
 * draws (`../ui/blocks.ts`), each with its place in the whole conversation, and after that only those that change.
 */
import type { SessionEntry } from "@oh-my-pi/pi-coding-agent";
import { type Block, blocksOf, type LiveTool, roomBlocks } from "../ui/blocks";
import { type FeedNews, MAIL, type RoomLine } from "./protocol";

/** Blocks sent at once, and per step back in time. A multiple of the groups Tern's panel draws. */
export const FEED_PAGE = 240;

export interface BotChat {
	entries: readonly SessionEntry[];
	partial: unknown;
	tools: ReadonlyMap<string, LiveTool>;
	name: string;
	resting: boolean;
}

/** Where a new turn begins, with a block of its own: nothing after it adds to a block before it. */
const starts = (entry: SessionEntry): boolean => (entry.type === "custom_message" ? entry.customType === MAIL : entry.type === "message" && entry.message.role === "user");

export class Feed {
	#sent: Block[] = [];
	#lo: number | undefined;
	/** The blocks of every turn that is over, and the entries they are made of. */
	#past: { blocks: Block[]; entries: number; last: string | undefined } = { blocks: [], entries: 0, last: undefined };

	constructor(readonly chat: string) {}

	/** Everything of a long chat again for each word of a reply would be slow, so only its last turn is read anew. */
	#bot({ entries, partial, tools, name, resting }: BotChat): Block[] {
		const turn = Math.max(0, entries.findLastIndex(starts));
		const past = this.#past;
		if (past.entries !== turn || past.last !== entries[turn - 1]?.id) {
			this.#past = { blocks: blocksOf(entries.slice(0, turn), null, tools, name, resting), entries: turn, last: entries[turn - 1]?.id };
		}
		return [...this.#past.blocks, ...blocksOf(entries.slice(turn), partial, tools, name, resting)];
	}

	/** What a screen has to be told to show `source`; undefined when it shows it already. */
	next(source: BotChat | readonly RoomLine[], back = false): FeedNews | undefined {
		const blocks = "partial" in source ? this.#bot(source) : roomBlocks(source);
		const had = this.#lo;
		let lo = had ?? Math.max(0, blocks.length - FEED_PAGE);
		if (back) lo = Math.max(0, lo - FEED_PAGE);
		// The conversation was begun anew.
		if (lo > blocks.length) lo = 0;
		const items: FeedNews["items"] = [];
		for (let i = lo; i < blocks.length; i++) {
			const block = blocks[i];
			const old = had !== undefined && i >= had ? this.#sent[i] : undefined;
			if (block && block !== old && !(old && Bun.deepEquals(block, old))) items.push({ i, block });
		}
		const total = blocks.length;
		const same = had === lo && total === this.#sent.length && !items.length;
		this.#sent = blocks;
		this.#lo = lo;
		return same ? undefined : { ev: "feed", chat: this.chat, lo, total, items };
	}
}
