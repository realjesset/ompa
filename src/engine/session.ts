/**
 * One bot's omp session. omp does the work: models, tools, history, compaction, retries and approvals
 * all follow the user's omp settings. ompa adds the bot's character, its team tools, and carries omp's
 * dialogs to whichever screen is open.
 */
import * as fs from "node:fs";
import {
	AgentRegistry,
	type AgentSession,
	type AgentSessionEvent,
	createAgentSession,
	type ExtensionAPI,
	type ExtensionApprovalAnswer,
	type ExtensionContext,
	type ExtensionFormDialogResult,
	type ExtensionUIContext,
	getAgentDir,
	logger,
	type SessionEntry,
	SessionManager,
	type Settings,
} from "@oh-my-pi/pi-coding-agent";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { createNoOpUIContext } from "@oh-my-pi/pi-coding-agent/extensibility/extensions/noop-ui-context";
import { initializeExtensions } from "@oh-my-pi/pi-coding-agent/modes/runtime-init";
import type { ImageContent } from "@oh-my-pi/pi-ai";
import { botHome } from "./paths";
import { type AskAnswer, type AskBody, type BotSpec, MAIL, type MailDetails } from "./protocol";

/** What all bots share of the omp process they live in. */
export interface Host {
	settings: Settings;
	modelRegistry: ExtensionContext["modelRegistry"];
}

export interface Hooks {
	/** omp needs the user. Resolves `undefined` when `signal` aborts or the dialog is closed. */
	ask(body: AskBody, options: { signal?: AbortSignal; toolCallId?: string }): Promise<AskAnswer>;
	entry(entry: SessionEntry): void;
	event(event: AgentSessionEvent): void;
	/** The bot rests: nothing runs and nothing can wake it but a new message. */
	rested(end: { said: string; failed?: string; stopped: boolean }): void;
	tools(pi: ExtensionAPI): void;
	/** Added to omp's system prompt. */
	prompt(): string;
}

/** What a tool call asks for, in words; other tools go by their names. */
const WANTS: Record<string, string> = {
	bash: "run a command",
	write: "write a file",
	edit: "edit a file",
	bot_create: "add bots",
	group_create: "open a group",
	routine_add: "add a routine",
};

/** Entries that belong in a chat; the rest is omp's bookkeeping. */
export function shown(entry: SessionEntry): boolean {
	return entry.type === "message" || entry.type === "custom_message" || entry.type === "compaction";
}

function textOf(content: unknown): string {
	if (typeof content === "string") return content.trim();
	if (!Array.isArray(content)) return "";
	return content
		.flatMap(part => (part?.type === "text" && typeof part.text === "string" ? [part.text] : []))
		.join("\n")
		.trim();
}

export class BotSession {
	#manager: Promise<SessionManager> | undefined;
	#session: Promise<AgentSession> | undefined;
	#live: AgentSession | undefined;
	#said = "";
	#failed: string | undefined;
	#stopped = false;
	#closing: Promise<void> = Promise.resolve();

	constructor(
		readonly spec: BotSpec,
		readonly host: Host,
		readonly hooks: Hooks,
	) {}

	/** The omp session once the bot has been needed. */
	get live(): AgentSession | undefined {
		return this.#live;
	}

	manager(): Promise<SessionManager> {
		this.#manager ??= (async () => {
			// omp lets one process at a time own a session file; the last owner has to be gone.
			await this.#closing;
			const home = botHome(this.spec.id);
			fs.mkdirSync(home, { recursive: true, mode: 0o700 });
			const saved = this.spec.sessionFile;
			const manager = saved && fs.existsSync(saved) ? await SessionManager.open(saved, undefined, undefined, { suppressBreadcrumb: true }) : SessionManager.create(home);
			if (manager.getSessionFile() !== saved) await manager.setSessionName(this.spec.name, "user");
			this.spec.sessionFile = manager.getSessionFile();
			manager.onEntryAppended = entry => {
				if (shown(entry)) this.hooks.entry(entry);
			};
			return manager;
		})();
		this.#manager.catch(() => (this.#manager = undefined));
		return this.#manager;
	}

	#open(): Promise<AgentSession> {
		this.#session ??= this.#create();
		this.#session.catch(() => (this.#session = undefined));
		return this.#session;
	}

	async #create(): Promise<AgentSession> {
		const { spec, host, hooks } = this;
		const home = botHome(spec.id);
		const sessionManager = await this.manager();
		const settings = await host.settings.cloneForCwd(home);
		lookup("tools.approvalMode")?.override(settings, spec.access === "full" ? "yolo" : "always-ask");
		const { session, setToolUIContext } = await createAgentSession({
			cwd: home,
			agentDir: getAgentDir(),
			settings,
			sessionManager,
			modelRegistry: host.modelRegistry,
			authStorage: host.modelRegistry.authStorage,
			// Each bot is the main agent of a tree of its own.
			agentRegistry: new AgentRegistry(),
			...(spec.model ? { modelPattern: spec.model } : {}),
			...(spec.effort ? { thinkingLevel: spec.effort as AgentSession["thinkingLevel"] } : {}),
			appendSystemPrompt: hooks.prompt(),
			extensions: [pi => hooks.tools(pi)],
			interactivePrompts: true,
			bindProcessState: false,
			autoTitle: false,
			agentDisplayName: spec.name,
		});
		const ui = this.#ui();
		const report = (error: unknown) => logger.warn("ompa: an extension failed in a bot", { bot: spec.id, error: String(error) });
		await initializeExtensions(session, {
			mode: "rpc",
			uiContext: ui,
			reportSendError: (_action, error) => report(error),
			reportRuntimeError: error => report(error.error),
		});
		setToolUIContext(ui, true);
		session.subscribe(event => this.#on(event));
		this.#live = session;
		return session;
	}

	#on(event: AgentSessionEvent): void {
		if (event.type === "message_end" && event.message.role === "assistant") {
			const message = event.message;
			this.#failed = message.stopReason === "error" ? message.errorMessage || "The model request failed" : undefined;
			this.#said = textOf(message.content) || this.#said;
		}
		this.hooks.event(event);
		if (event.type === "agent_end") this.#rest();
	}

	#rest(): void {
		const end = { said: this.#said, failed: this.#failed, stopped: this.#stopped };
		this.#said = "";
		this.#failed = undefined;
		this.#stopped = false;
		this.hooks.rested(end);
	}

	/** omp's dialogs, answered by whoever looks at the bot. */
	#ui(): ExtensionUIContext {
		const { ask } = this.hooks;
		const base = createNoOpUIContext(() => false);
		// Getters such as `theme` stay getters.
		return Object.defineProperties(Object.create(base) as ExtensionUIContext, Object.getOwnPropertyDescriptors({
			approve: async (prompt, options): Promise<ExtensionApprovalAnswer> => {
				// A bot that may only look is refused at once; its prompt says so too.
				if (this.spec.access === "read") return "deny";
				const [head = "", ...detail] = prompt.full.split("\n");
				const tool = /^Allow tool: (.+)$/.exec(head)?.[1];
				const value = await ask(
					{
						kind: "approval",
						title: tool ? `${this.spec.name} wants to ${WANTS[tool] ?? `use ${tool}`}` : head,
						detail: detail.join("\n"),
						...(prompt.session ? { session: prompt.session } : {}),
					},
					{ signal: options?.signal, toolCallId: options?.toolCallId },
				);
				return value === "once" || (value === "session" && prompt.session) ? value : "deny";
			},
			formDialog: async (html, options) => ((await ask({ kind: "form", html }, { signal: options?.signal })) ?? undefined) as ExtensionFormDialogResult | undefined,
			select: async (title, options, dialog) => {
				const labels = options.map(option => (typeof option === "string" ? option : option.label));
				const value = await ask({ kind: "select", title, options: labels }, { signal: dialog?.signal });
				return typeof value === "string" && labels.includes(value) ? value : undefined;
			},
			confirm: async (title, message, dialog) => (await ask({ kind: "confirm", title, message }, { signal: dialog?.signal })) === true,
			input: async (title, placeholder, dialog) => {
				const value = await ask({ kind: "input", title, placeholder, secret: dialog?.secret }, { signal: dialog?.signal });
				return typeof value === "string" ? value : undefined;
			},
		} satisfies Partial<ExtensionUIContext>));
	}

	/** Runs `start` on the session. A turn that never began still ends, with why. */
	async #run(start: (session: AgentSession) => Promise<unknown>): Promise<void> {
		try {
			await start(await this.#open());
		} catch (error) {
			// Mid-turn, omp reports the end itself.
			if (this.#live?.isRunActive) throw error;
			this.#failed = error instanceof Error ? error.message : String(error);
			this.#rest();
		}
	}

	/** The user's message: a prompt, or a steer while the bot works. */
	user(text: string, images?: ImageContent[]): Promise<void> {
		return this.#run(session => session.prompt(text, { streamingBehavior: "steer", images, userInitiated: true }));
	}

	/** A message of ompa's, which starts a turn. */
	mail(prompt: string, details: MailDetails): Promise<void> {
		return this.#run(session =>
			session.sendCustomMessage<MailDetails>({ customType: MAIL, content: prompt, display: true, details, attribution: "agent" }, { triggerTurn: true }),
		);
	}

	async stop(): Promise<void> {
		if (!this.#live?.isRunActive) return;
		this.#stopped = true;
		await this.#live.abort();
	}

	/** Ends the omp session; the next message opens it again, with its history and the bot's settings as they are then. */
	close(): Promise<void> {
		const session = this.#session;
		this.#session = undefined;
		this.#manager = undefined;
		this.#live = undefined;
		if (session) this.#closing = session.then(live => live.dispose()).catch(error => logger.warn("ompa: a bot's session did not close cleanly", { bot: this.spec.id, error: String(error) }));
		return this.#closing;
	}
}
