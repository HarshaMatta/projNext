import {
  canonicalJson,
  type Json,
  payloadHash,
  strictJson,
  validateMutation,
  validatePlan,
} from "../_shared/mutation_json.ts";
import { DomainError } from "../_shared/domain_error.ts";

function assert(value: unknown, message = "Assertion failed"): asserts value {
  if (!value) throw new Error(message);
}
function equal(a: unknown, b: unknown) {
  assert(
    JSON.stringify(a) === JSON.stringify(b),
    `${JSON.stringify(a)} != ${JSON.stringify(b)}`,
  );
}
function rejects(body: () => unknown) {
  try {
    body();
  } catch (error) {
    assert(error instanceof DomainError && error.status === 400);
    return;
  }
  throw new Error("Expected invalid_request");
}
const create = {
  mutationId: "m",
  workspaceId: "w",
  entityId: "t",
  action: "create_task",
  expectedRevision: 0,
  data: { title: "Synthetic" },
};

Deno.test("strict JSON rejects duplicates including escaped keys and nested objects", () => {
  for (
    const raw of [
      '{"a":1,"a":2}',
      '{"a":1,"\\u0061":2}',
      '{"nested":{"x":1,"x":2}}',
    ]
  ) rejects(() => strictJson(raw));
  equal(
    strictJson('{"__proto__":{"x":1},"constructor":2}'),
    JSON.parse('{"__proto__":{"x":1},"constructor":2}'),
  );
});
Deno.test("strict JSON rejects malformed syntax, Unicode and unsafe numeric values", () => {
  for (
    const raw of [
      '{"a":1,}',
      "[1,]",
      "true false",
      "+1",
      "01",
      "1e400",
      "9007199254740993",
      "-9007199254740993",
      '"\\ud800"',
      '"\\udc00"',
      '"\ud800"',
      '"raw\nnewline"',
      '{"x" 1}',
      "",
    ]
  ) rejects(() => strictJson(raw));
  equal(strictJson(' [ null, true, false, -0, 1.25, "\\ud83d\\ude00" ] '), [
    null,
    true,
    false,
    0,
    1.25,
    "😀",
  ]);
  rejects(() => strictJson("[".repeat(66) + "0" + "]".repeat(66)));
});
Deno.test("RFC 8785 canonical serialization and SHA-256 known vector", async () => {
  equal(
    canonicalJson(
      JSON.parse(
        '{"numbers":[333333333.33333329,1E30,4.50,2e-3,0.000000000000000000000000001],"string":"€$\\u000f\\nA\\u0027B\\u0022\\u005c\\\\\\"/","literals":[null,true,false]}',
      ),
    ),
    '{"literals":[null,true,false],"numbers":[333333333.3333333,1e+30,4.5,0.002,1e-27],"string":"€$\\u000f\\nA\'B\\"\\\\\\\\\\"/"}',
  );
  equal(
    await payloadHash(strictJson('{"b":2,"a":1}')),
    "43258cff783fe7036d8a43033f830adfc60ec037382473548ac742b888292777",
  );
  equal(await payloadHash({ a: 1, b: 2 }), await payloadHash({ b: 2, a: 1 }));
  assert(await payloadHash({ due: null }) !== await payloadHash({}));
  assert(await payloadHash({ x: "é" }) !== await payloadHash({ x: "e\u0301" }));
  equal(
    canonicalJson({ "\ue000": 1, "😀": 2, "a": 3 }),
    '{"a":3,"😀":2,"":1}',
  );
});
Deno.test("mutation schemas enforce explicit fields, nullable types and calendar validity", () => {
  validateMutation(create);
  const update = {
    ...create,
    action: "update_task",
    expectedRevision: 1,
    data: { due: null, tags: [], estimateSeconds: null },
  };
  validateMutation(update);
  for (
    const patch of [
      {},
      { title: null },
      { title: " " },
      { status: "completed" },
      { recurrence: null },
      { fieldStates: [] },
      { due: { kind: "date", date: "2026-02-30" } },
      { due: { kind: "instant", at: "2026-11-06T25:00:00Z" } },
      { due: { kind: "instant", at: "2026-02-30T12:00:00Z" } },
      { links: ["relative/path"] },
      { estimateSeconds: 0 },
      { spentSeconds: -1 },
      { priority: "P5" },
      { title: "\u0000" },
    ]
  ) rejects(() => validateMutation({ ...update, data: patch as Json }));
  for (
    const field of [
      "actorId",
      "actorKind",
      "revision",
      "createdAt",
      "reviewRequired",
    ]
  ) rejects(() => validateMutation({ ...create, [field]: "forged" }));
  for (
    const key of ["__proto__", "constructor", "toString", "hasOwnProperty"]
  ) {
    const root = JSON.stringify(create).slice(0, -1) + "," +
      JSON.stringify(key) + ":{} }";
    rejects(() => validateMutation(strictJson(root)));
    const nested = JSON.stringify(create).replace(
      '"title":"Synthetic"',
      '"title":"Synthetic",' + JSON.stringify(key) + ":{}",
    );
    rejects(() => validateMutation(strictJson(nested)));
  }
  rejects(() => validateMutation({ ...create, expectedRevision: 1 }));
  rejects(() =>
    validateMutation({
      ...create,
      data: { title: "x", recurrence: { kind: "linked" } },
    })
  );
});
Deno.test("plans bind one workspace, unique operation IDs and supported effect types", () => {
  const plan = {
    mutationId: "prepare",
    planId: "plan",
    workspaceId: "w",
    expectedRevision: 0,
    effects: [create],
  };
  validatePlan(plan);
  for (
    const effects of [
      [],
      [create, create],
      [{ ...create, mutationId: "prepare" }],
      [{ ...create, workspaceId: "other" }],
      [{ ...create, action: "delete_task" }],
      Array.from(
        { length: 101 },
        (_, i) => ({ ...create, mutationId: "m" + i }),
      ),
    ]
  ) {
    rejects(() => validatePlan({ ...plan, effects }));
  }
});
Deno.test("runtime schema subset exactly matches the frozen public contract", async () => {
  const subset = JSON.parse(
    await Deno.readTextFile(
      new URL("../_shared/mutation_contract.json", import.meta.url),
    ),
  );
  const frozen = JSON.parse(
    await Deno.readTextFile(
      new URL(
        "../../../planning/next-v2/contracts/openapi.draft.json",
        import.meta.url,
      ),
    ),
  );
  for (const [key, schema] of Object.entries(subset)) {
    equal(schema, frozen.components.schemas[key]);
  }
});
