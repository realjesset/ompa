/** A screen's line to the engine. */
import * as net from "node:net";
import { socketPath } from "./engine/paths";
import type { News, Op, Ops, Reply } from "./engine/protocol";

export class Client {
	readonly #waiting = new Map<number, { resolve(value: unknown): void; reject(error: Error): void }>();
	#next = 1;
	closed = false;

	private constructor(
		readonly socket: net.Socket,
		news: (news: News) => void,
		gone: () => void,
	) {
		socket.setEncoding("utf8");
		// Never keeps omp from exiting.
		socket.unref();
		let rest: string[] = [];
		socket.on("data", (chunk: string) => {
			const lines = chunk.split("\n");
			// A long message comes in many pieces: join them once, at its end.
			for (let i = 0; i < lines.length - 1; i++) {
				rest.push(lines[i] ?? "");
				const message = JSON.parse(rest.join("")) as News | Reply;
				rest = [];
				if ("ev" in message) news(message);
				else {
					const waiting = this.#waiting.get(message.id);
					this.#waiting.delete(message.id);
					if (message.ok) waiting?.resolve(message.result);
					else waiting?.reject(new Error(message.error));
				}
			}
			const tail = lines.at(-1);
			if (tail) rest.push(tail);
		});
		socket.on("error", () => {});
		socket.on("close", () => {
			this.closed = true;
			for (const { reject } of this.#waiting.values()) reject(new Error("The bots' engine went away"));
			this.#waiting.clear();
			gone();
		});
	}

	/** Connects, or resolves `undefined` when no engine listens. */
	static connect(news: (news: News) => void, gone: () => void): Promise<Client | undefined> {
		const { promise, resolve } = Promise.withResolvers<Client | undefined>();
		const socket = net.connect(socketPath());
		const failed = () => resolve(undefined);
		socket.once("error", failed);
		socket.once("connect", () => {
			socket.off("error", failed);
			resolve(new Client(socket, news, gone));
		});
		return promise;
	}

	ask<K extends Op>(op: K, params: Ops[K][0]): Promise<Ops[K][1]> {
		if (this.closed) return Promise.reject(new Error("The bots' engine is not running"));
		const id = this.#next++;
		const { promise, resolve, reject } = Promise.withResolvers<unknown>();
		this.#waiting.set(id, { resolve, reject });
		this.socket.write(`${JSON.stringify({ id, op, params })}\n`);
		return promise as Promise<Ops[K][1]>;
	}

	close(): void {
		this.socket.destroy();
	}
}
