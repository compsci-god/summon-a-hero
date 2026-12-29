import assert from "node:assert/strict";
import test from "node:test";
import {
  Group,
  computeBackoffMs,
  httpStatusFromMessage,
  isMcpTimeoutError,
  isRetryableError,
  parseRetryAfter,
  parseRetryAfterHeader,
  retryWithBackoff,
  runPool,
} from "../tools/group.mjs";

test("parseRetryAfter handles seconds, HTTP dates, and header text", () => {
  const now = Date.parse("2026-12-25T00:00:00.000Z");
  assert.equal(parseRetryAfterHeader("5", now), 5000);
  assert.equal(parseRetryAfterHeader("Fri, 25 Dec 2026 00:00:12 GMT", now), 12000);
  assert.equal(parseRetryAfterHeader("GET /x -> 503", now), undefined);
  assert.equal(parseRetryAfter("5", now), 5000);
  assert.equal(parseRetryAfter("1.5", now), 1500);
  assert.equal(parseRetryAfter("0", now), 0);
  assert.equal(parseRetryAfter("GET /x -> 429\nRetry-After: 7\n{}", now), 7000);
  assert.equal(parseRetryAfter('{"retry-after":"3"}', now), 3000);
  assert.equal(parseRetryAfter("Fri, 25 Dec 2026 00:00:12 GMT", now), 12000);
  assert.equal(parseRetryAfter("Fri, 25 Dec 2026 00:00:00 GMT", now), 0);
  assert.equal(parseRetryAfter("GET /x -> 503", now), undefined);
  assert.equal(parseRetryAfter("execute_luau -> 429", now), undefined);
  assert.equal(parseRetryAfter("not a delay", now), undefined);
  assert.equal(parseRetryAfter("GET /x -> 500\nserver error", now), undefined);
});

test("httpStatusFromMessage and isRetryableError classify transient errors", () => {
  assert.equal(httpStatusFromMessage("POST /assets/v1/assets -> 429 too many"), 429);
  assert.equal(httpStatusFromMessage("HTTP 503 Service Unavailable"), 503);
  assert.equal(httpStatusFromMessage("asset 123429500 failed"), undefined);

  assert.equal(isRetryableError(Error("GET /x -> 429")), true);
  assert.equal(isRetryableError(Error("GET /x -> 502")), true);
  assert.equal(isRetryableError(Error("GET /x -> 408")), true);
  assert.equal(isRetryableError(Error("GET /x -> 403")), false);
  assert.equal(isRetryableError(Error("GET /x -> 404")), false);
  assert.equal(isRetryableError(Error("socket hang up"), { allowNetwork: true }), true);
  assert.equal(isRetryableError(Error("socket hang up"), { allowNetwork: false }), false);
});

test("computeBackoffMs uses exponential equal jitter and honors Retry-After", () => {
  assert.equal(computeBackoffMs(1, { baseDelayMs: 500, maxDelayMs: 15000, random: () => 0 }), 250);
  assert.equal(computeBackoffMs(1, { baseDelayMs: 500, maxDelayMs: 15000, random: () => 1 }), 500);
  assert.equal(computeBackoffMs(3, { baseDelayMs: 500, maxDelayMs: 15000, random: () => 1 }), 2000);
  assert.equal(computeBackoffMs(10, { baseDelayMs: 500, maxDelayMs: 15000, random: () => 1 }), 15000);
  assert.equal(computeBackoffMs(1, { retryAfterMs: 9000, maxRetryAfterMs: 60000 }), 9000);
  assert.equal(computeBackoffMs(1, { retryAfterMs: 90000, maxRetryAfterMs: 60000 }), 60000);
  assert.equal(computeBackoffMs(1, { retryAfterMs: 90000, maxRetryAfterMs: 0 }), 90000);
});

test("retryWithBackoff retries 429 with Retry-After and stops on 400", async () => {
  const waits = [];
  let calls = 0;
  const result = await retryWithBackoff(
    async () => {
      calls++;
      if (calls === 1) throw Error("GET /x -> 429\nRetry-After: 2");
      if (calls === 2) throw Error("GET /x -> 503");
      return "ok";
    },
    { maxRetries: 4, baseDelayMs: 100, random: () => 1, sleep: async ms => waits.push(ms) }
  );
  assert.equal(result, "ok");
  assert.equal(calls, 3);
  assert.deepEqual(waits, [2000, 200]);

  let badCalls = 0;
  await assert.rejects(
    retryWithBackoff(
      async () => {
        badCalls++;
        throw Error("POST /x -> 400 invalid");
      },
      { maxRetries: 3, sleep: async () => {} }
    ),
    /400/
  );
  assert.equal(badCalls, 1);

  const warnings = [];
  const origWarn = console.warn;
  console.warn = msg => warnings.push(String(msg));
  try {
    const waitsCapped = [];
    let cappedCalls = 0;
    await assert.rejects(
      retryWithBackoff(
        async () => {
          cappedCalls++;
          if (cappedCalls === 1) throw Error("GET /x -> 429\nRetry-After: 90");
          throw Error("GET /x -> 503");
        },
        {
          maxRetries: 1,
          maxRetryAfterMs: 60000,
          baseDelayMs: 100,
          random: () => 1,
          sleep: async ms => waitsCapped.push(ms),
        }
      ),
      error => {
        assert.match(error.message, /503/);
        assert.match(error.message, /Stopped retrying after 1 retries/);
        assert.match(error.message, /AUTOMATOES_RETRY_MAX/);
        return true;
      }
    );
    assert.deepEqual(waitsCapped, [60000]);
    assert.equal(warnings.length, 1);
    assert.match(warnings[0], /Capped Retry-After delay from 90000ms to 60000ms/);
    assert.match(warnings[0], /AUTOMATOES_RETRY_MAX_AFTER_MS/);
  } finally {
    console.warn = origWarn;
  }
});

test("runPool bounds concurrency and preserves input order", async () => {
  let active = 0;
  let peak = 0;
  const output = await runPool([50, 10, 40, 20, 30], 2, async (ms, index) => {
    active++;
    peak = Math.max(peak, active);
    await new Promise(resolve => setTimeout(resolve, ms / 5));
    active--;
    return index;
  });
  assert.equal(peak, 2);
  assert.deepEqual(output, [0, 1, 2, 3, 4]);
});

test("Group.cloud retries POST only on 429 and 503, and retries GET on 5xx", async () => {
  const waits = [];
  const counts = {};
  const bump = key => (counts[key] = (counts[key] ?? 0) + 1);
  const bridge = {
    text: async (_studio, _tool, args) => {
      const key = `${args.method} ${args.endpoint}`;
      const n = bump(key);
      if (key === "POST /assets/v1/assets") {
        if (n === 1) return "POST /assets/v1/assets -> 429\nRetry-After: 1";
        if (n === 2) return "POST /assets/v1/assets -> 503";
        return 'POST /assets/v1/assets -> 200\n{"operationId":"op1","done":false}';
      }
      if (key === "POST /assets/v1/err500") return "POST /assets/v1/err500 -> 500";
      if (key === "POST /assets/v1/err502") return "POST /assets/v1/err502 -> 502";
      if (key === "POST /assets/v1/err504") return "POST /assets/v1/err504 -> 504";
      if (key === "POST /assets/v1/err408") return "POST /assets/v1/err408 -> 408";
      if (key === "POST /assets/v1/ambiguous") {
        throw Error("MCP timeout for open_cloud_invoke");
      }
      if (key === "GET /assets/v1/operations/op1") {
        if (n === 1) return "GET /assets/v1/operations/op1 -> 502";
        return 'GET /assets/v1/operations/op1 -> 200\n{"done":true}';
      }
      throw Error("unexpected " + key);
    },
    close() {},
  };
  const g = new Group(bridge, "studio1", undefined, {
    baseDelayMs: 100,
    sleep: async ms => waits.push(ms),
    random: () => 1,
  });
  const ok = await g.cloud("POST", "/assets/v1/assets");
  assert.deepEqual(ok, { operationId: "op1", done: false });
  assert.equal(counts["POST /assets/v1/assets"], 3);
  assert.deepEqual(waits, [1000, 200]);

  for (const status of [500, 502, 504, 408]) {
    await assert.rejects(g.cloud("POST", `/assets/v1/err${status}`), new RegExp(String(status)));
    assert.equal(counts[`POST /assets/v1/err${status}`], 1);
  }
  await assert.rejects(g.cloud("POST", "/assets/v1/ambiguous"), /timeout/);
  assert.equal(counts["POST /assets/v1/ambiguous"], 1);

  const polled = await g.cloud("GET", "/assets/v1/operations/op1");
  assert.deepEqual(polled, { done: true });
  assert.equal(counts["GET /assets/v1/operations/op1"], 2);
});

test("Group.long scopes _G transfers per request and cleans up on error", async () => {
  const globals = new Map();
  const seenKeys = [];
  const bridge = {
    text: async (_studio, _tool, args) => {
      const code = args.code;
      const setMatch = /_G\.(previewAssets_[A-Za-z0-9_]+)\s*=\s*"([^"]*)"/.exec(code);
      if (setMatch) {
        const [, key, value] = setMatch;
        seenKeys.push(key);
        globals.set(key, value);
        if (value === "boom") {
          globals.set(key, "partial");
          throw Error("simulated failure");
        }
        await new Promise(resolve => setTimeout(resolve, value.startsWith("A") ? 20 : 5));
        return String(Buffer.byteLength(value));
      }
      const clearMatch = /^_G\.(previewAssets_[A-Za-z0-9_]+)\s*=\s*nil$/.exec(code.trim());
      if (clearMatch) {
        globals.delete(clearMatch[1]);
        return "";
      }
      const readMatch = /local text = _G\.(previewAssets_[A-Za-z0-9_]+)/.exec(code);
      const subMatch = /string\.sub\(text, (\d+), (\d+)\)/.exec(code);
      const clearCond = /if (\d+) > #text then/.exec(code);
      if (readMatch && subMatch && clearCond) {
        const key = readMatch[1];
        const text = globals.get(key) ?? "";
        const from = Number(subMatch[1]);
        const to = Number(subMatch[2]);
        if (Number(clearCond[1]) > text.length) globals.delete(key);
        return text.slice(from - 1, to);
      }
      throw Error("unexpected luau: " + code);
    },
    close() {},
  };
  const g = new Group(bridge, "studio1");
  const [a, b] = await Promise.all([
    g.long('_G.previewAssets = "AAAA"\nreturn "4"', "previewAssets"),
    g.long('_G.previewAssets = "BBBBBB"\nreturn "6"', "previewAssets"),
  ]);
  assert.equal(a, "AAAA");
  assert.equal(b, "BBBBBB");
  assert.equal(new Set(seenKeys).size, 2);
  assert.equal(globals.size, 0);

  await assert.rejects(
    g.long('_G.previewAssets = "boom"\nreturn "4"', "previewAssets"),
    /simulated failure/
  );
  assert.equal(globals.size, 0);
});

test("Group.packs batches with configurable concurrency, retries transient failures, and preserves row order", async () => {
  const calls = [];
  const waits = [];
  let firstBatchAttempt = 0;
  const bridge = {
    text: async (_studio, _tool, args) => {
      const code = args.code;
      const workerMatch = /local concurrency = (\d+)/.exec(code);
      const rowsMatch = /JSONDecode\(\[==\[(.+)\]==\]\)/s.exec(code);
      const batch = JSON.parse(rowsMatch[1]);
      calls.push({ concurrency: Number(workerMatch[1]), names: batch.map(r => r.name) });
      if (batch[0].name === "a" && firstBatchAttempt++ === 0) {
        throw Error("execute_luau -> 429\nRetry-After: 1");
      }
      const packs = {};
      for (const row of [...batch].reverse()) packs[row.name] = "pack_" + row.name;
      return JSON.stringify({ __packResult: true, packs, errors: {} });
    },
    close() {},
  };
  const g = new Group(bridge, "studio1", undefined, { sleep: async ms => waits.push(ms), random: () => 1 });
  const rows = [
    { name: "a", mesh: "1", maps: { ColorMap: "2" } },
    { name: "b", mesh: "3", maps: { ColorMap: "4" } },
    { name: "c", mesh: "5", maps: { ColorMap: "6" } },
    { name: "d", mesh: "7", maps: { ColorMap: "8" } },
  ];
  const packed = await g.packs(rows, { concurrency: 2, batchSize: 2 });
  assert.deepEqual(Object.entries(packed), [
    ["a", "pack_a"],
    ["b", "pack_b"],
    ["c", "pack_c"],
    ["d", "pack_d"],
  ]);
  assert.deepEqual(waits, [1000]);
  assert.ok(calls.every(c => c.concurrency === 2));

  // concurrency: 1 restores strictly sequential single-row batches.
  calls.length = 0;
  const seq = await g.packs(rows.slice(0, 2), { concurrency: 1 });
  assert.deepEqual(calls.map(c => c.names), [["a"], ["b"]]);
  assert.deepEqual(Object.entries(seq), [["a", "pack_a"], ["b", "pack_b"]]);
});

test("Group.packs does not retry MCP timeout errors", async () => {
  let attempts = 0;
  const bridge = {
    text: async () => {
      attempts++;
      throw Error("MCP timeout for execute_luau");
    },
    close() {},
  };
  assert.equal(isMcpTimeoutError(Error("MCP timeout for execute_luau")), true);
  assert.equal(isMcpTimeoutError(Error("execute_luau -> 429")), false);
  const g = new Group(bridge, "studio1", undefined, { sleep: async () => {}, random: () => 1 });
  await assert.rejects(
    g.packs([{ name: "a", mesh: "1", maps: { ColorMap: "2" } }], { maxRetries: 5 }),
    /MCP timeout/
  );
  assert.equal(attempts, 1);
});
