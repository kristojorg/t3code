// Some agents never offer MCP servers to show their forms, or offer and then dismiss each one.
// For those, the gateway offers in their place and answers `elicitation/create` with a T3 card.
import type {
  McpElicitationAnswer,
  McpElicitationForm,
} from "@t3tools/provider-core/server/McpProviderSessions";
import * as Deferred from "effect/Deferred";
import * as Effect from "effect/Effect";
import * as FiberMap from "effect/FiberMap";
import * as Option from "effect/Option";
import * as Schema from "effect/Schema";
import * as Stream from "effect/Stream";

const JsonRecord = Schema.Record(Schema.String, Schema.Unknown);
const Initialize = Schema.fromJsonString(
  Schema.StructWithRest(
    Schema.Struct({
      method: Schema.Literal("initialize"),
      params: Schema.StructWithRest(
        Schema.Struct({ capabilities: Schema.optionalKey(JsonRecord) }),
        [JsonRecord],
      ),
    }),
    [JsonRecord],
  ),
);
const decodeInitialize = Schema.decodeUnknownOption(Initialize);
const encodeInitialize = Schema.encodeSync(Initialize);
const isJsonRecord = Schema.is(JsonRecord);

/** MCP reads a client that names no mode as one that shows forms. */
const showsForms = (elicitation: unknown) =>
  isJsonRecord(elicitation) && (elicitation.form !== undefined || elicitation.url === undefined);

/**
 * The agent's `initialize`, offering forms on its behalf; undefined when the agent shows them
 * itself or this is another message. T3 can't open links for it, so that mode is not offered.
 */
export const offerForms = (
  body: Uint8Array,
  agentDismissesForms: boolean,
): Uint8Array | undefined => {
  const message = Option.getOrUndefined(decodeInitialize(new TextDecoder().decode(body)));
  if (message === undefined) return undefined;
  const { capabilities } = message.params;
  if (!agentDismissesForms && showsForms(capabilities?.elicitation)) return undefined;
  return new TextEncoder().encode(
    encodeInitialize({
      ...message,
      params: { ...message.params, capabilities: { ...capabilities, elicitation: { form: {} } } },
    }),
  );
};

const RequestId = Schema.Union([Schema.String, Schema.Number]);
type RequestId = typeof RequestId.Type;
const FormMessage = Schema.fromJsonString(
  Schema.Union([
    Schema.Struct({
      method: Schema.Literal("elicitation/create"),
      id: RequestId,
      params: Schema.Struct({
        mode: Schema.optionalKey(Schema.String),
        message: Schema.String,
        requestedSchema: Schema.optionalKey(Schema.Unknown),
      }),
    }),
    Schema.Struct({
      method: Schema.Literal("notifications/cancelled"),
      params: Schema.Struct({ requestId: RequestId }),
    }),
  ]),
);
const decodeFormMessage = Schema.decodeUnknownOption(FormMessage);

const eventData = (lines: ReadonlyArray<string>) =>
  lines
    .flatMap((line) => (line.startsWith("data:") ? [line.slice(5).replace(/^ /, "")] : []))
    .join("\n");

export interface FormReply {
  readonly id: RequestId;
  readonly result?: McpElicitationAnswer;
  readonly error?: { readonly code: number; readonly message: string };
}

/**
 * Relays a server's event stream without its form requests, which `ask` answers and `reply` takes
 * back to the server. A card lasts no longer than the stream that brought it: when the agent hangs
 * up or the call ends, the card goes and the server is told the form was cancelled.
 */
export const answerForms = <E>(
  events: Stream.Stream<Uint8Array, E>,
  options: {
    readonly ask: (
      form: Omit<McpElicitationForm, "serverName">,
    ) => Effect.Effect<McpElicitationAnswer>;
    /** False when the server didn't take the reply. */
    readonly reply: (reply: FormReply) => Effect.Effect<boolean>;
  },
): Stream.Stream<Uint8Array, E> =>
  Stream.unwrap(
    Effect.gen(function* () {
      const asking = yield* FiberMap.make<RequestId>();
      const abandoned = new Set<RequestId>();
      const undelivered = yield* Deferred.make<void>();

      const answer = (id: RequestId, form: Omit<McpElicitationForm, "serverName">) =>
        Effect.uninterruptibleMask((restore) =>
          restore(options.ask(form)).pipe(
            Effect.onInterrupt(() =>
              abandoned.has(id)
                ? Effect.void
                : Effect.asVoid(options.reply({ id, result: { action: "cancel" } })),
            ),
            Effect.flatMap((result) => options.reply({ id, result })),
            // The server would wait for this answer forever, and the agent for its tool.
            Effect.flatMap((delivered) =>
              delivered ? Effect.void : Deferred.succeed(undelivered, undefined),
            ),
          ),
        );

      /** Whether the event was meant for whoever shows the forms, which is not the agent. */
      const intercept = Effect.fnUntraced(function* (event: ReadonlyArray<string>) {
        const data = eventData(event);
        // Most events are results and progress; only these two are worth decoding.
        if (!data.includes("elicitation") && !data.includes("cancelled")) return false;
        const message = Option.getOrUndefined(decodeFormMessage(data));
        if (message === undefined) return false;
        if (message.method === "notifications/cancelled") {
          const { requestId } = message.params;
          if (!FiberMap.hasUnsafe(asking, requestId)) return false;
          abandoned.add(requestId);
          yield* FiberMap.remove(asking, requestId);
          return true;
        }
        const { id, params } = message;
        yield* FiberMap.run(
          asking,
          id,
          (params.mode ?? "form") === "form"
            ? answer(id, { message: params.message, requestedSchema: params.requestedSchema })
            : options.reply({ id, error: { code: -32602, message: "Only forms can be shown." } }),
          { onlyIfMissing: true },
        );
        return true;
      });

      const textOf = (event: ReadonlyArray<string>) => `${event.join("\n")}\n\n`;
      return events.pipe(
        Stream.decodeText,
        Stream.splitLines,
        Stream.mapAccumEffect(
          (): Array<string> => [],
          (event, line) => {
            if (line !== "") {
              event.push(line);
              return Effect.succeed([event, []] as const);
            }
            return intercept(event).pipe(
              Effect.map((withheld) => [[], withheld ? [] : [textOf(event)]] as const),
            );
          },
          { onHalt: (event) => (event.length === 0 ? [] : [event.join("\n")]) },
        ),
        Stream.encodeText,
        Stream.interruptWhen(Deferred.await(undelivered)),
      );
    }),
  );
