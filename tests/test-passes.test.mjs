import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {mkdirSync, mkdtempSync, rmSync, writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import {dirname, join} from "node:path";
import {fileURLToPath} from "node:url";
import test from "node:test";

const root = fileURLToPath(new URL("../", import.meta.url));
const script = join(root, "tools", "test_passes.ps1");

function hashCommits(repo, commits) {
  const ps = [
    "$ErrorActionPreference = 'Stop'",
    `. ${JSON.stringify(script)}`,
    "$out = @{}",
    `foreach ($sha in @(${commits.map(c => JSON.stringify(c)).join(",")})) {`,
    "  $entries = @(& git -C " + JSON.stringify(repo) + " -c core.quotepath=false ls-tree -r --full-tree $sha)",
    "  if ($LASTEXITCODE -ne 0) { throw 'git ls-tree failed' }",
    "  $out[$sha] = @{",
    "    place = (Get-TestPassSuiteTree -Suite 'place' -Entries $entries)",
    "    workspace = (Get-TestPassSuiteTree -Suite 'workspace' -Entries $entries)",
    "  }",
    "}",
    "$out | ConvertTo-Json -Compress",
  ].join("\n");
  const raw = execFileSync("powershell.exe", ["-NoProfile", "-Command", ps], {
    encoding: "utf8",
    windowsHide: true,
  });
  return JSON.parse(raw);
}

test("suite-specific pass hashes isolate place-only and workspace-only edits", t => {
  const dir = mkdtempSync(join(tmpdir(), "test-passes-"));
  t.after(() => rmSync(dir, {recursive: true, force: true}));
  const git = (...args) =>
    execFileSync("git", args, {cwd: dir, encoding: "utf8", windowsHide: true}).trim();
  const put = (rel, body) => {
    const full = join(dir, rel);
    mkdirSync(dirname(full), {recursive: true});
    writeFileSync(full, body, "utf8");
  };
  const commit = msg => {
    git("add", "-A");
    git("-c", "user.name=CI", "-c", "user.email=ci@example.org", "commit", "-q", "-m", msg);
    return git("rev-parse", "HEAD");
  };

  git("init", "-q", "-b", "main");
  put("src/client/init.client.luau", "return 1\n");
  put(".cache/map.rbxl", "map-v1");
  put("tests/garden.luau", "return true\n");
  put("tests/flows/screens.luau", "return function() end\n");
  put("tests/pictures.mjs", "export {}\n");
  put("tests/assets.test.mjs", "export {}\n");
  put("tests/open-game.ps1", "Write-Host ok\n");
  put("tests/setup.ps1", "Write-Host ok\n");
  put("tools/run-checks.ps1", "Write-Host run\n");
  put(".mcp.json", "{}\n");
  put(".agents/plugins/roblox-blender/mcp_config.json", "{}\n");
  put("t3.json", "{}\n");
  put("Setup.cmd", "@echo off\n");
  put("Setup T3.cmd", "@echo off\n");
  put("default.project.json", "{}\n");
  put("rokit.toml", "[tools]\n");
  put("design/notes.md", "v1\n");
  put("AGENTS.md", "v1\n");
  const base = commit("base");

  // Place-only changes leave workspace untouched.
  put("src/client/init.client.luau", "return 2\n");
  const srcEdit = commit("src edit");

  put(".cache/map.rbxl", "map-v2");
  const mapEdit = commit("map edit");

  put("tests/garden.luau", "return false\n");
  put("tests/flows/screens.luau", "return function(t) end\n");
  put("tests/pictures.mjs", "export const x = 1\n");
  const placeTestEdit = commit("place test edit");

  // Workspace-only changes leave place untouched.
  put("tests/assets.test.mjs", "export const y = 1\n");
  const wsTestEdit = commit("workspace test edit");

  put(".mcp.json", '{"v":2}\n');
  put(".agents/plugins/roblox-blender/mcp_config.json", '{"v":2}\n');
  put("t3.json", '{"v":2}\n');
  put("Setup T3.cmd", "@echo v2\n");
  const wsConfigEdit = commit("workspace config edit");

  // Shared tools change invalidates both suites.
  put("tools/run-checks.ps1", "Write-Host run2\n");
  const toolsEdit = commit("tools edit");

  // Docs/design edits invalidate neither suite.
  put("design/notes.md", "v2\n");
  put("AGENTS.md", "v2\n");
  const docsEdit = commit("docs edit");

  // Unrecognized paths default to invalidating both suites (fail-safe).
  put("tests/unknown-helper.py", "print(1)\n");
  const unknownEdit = commit("unknown path edit");

  const hashes = hashCommits(dir, [
    base,
    srcEdit,
    mapEdit,
    placeTestEdit,
    wsTestEdit,
    wsConfigEdit,
    toolsEdit,
    docsEdit,
    unknownEdit,
  ]);

  assert.notEqual(hashes[srcEdit].place, hashes[base].place);
  assert.equal(hashes[srcEdit].workspace, hashes[base].workspace);

  assert.notEqual(hashes[mapEdit].place, hashes[srcEdit].place);
  assert.equal(hashes[mapEdit].workspace, hashes[srcEdit].workspace);

  assert.notEqual(hashes[placeTestEdit].place, hashes[mapEdit].place);
  assert.equal(hashes[placeTestEdit].workspace, hashes[mapEdit].workspace);

  assert.equal(hashes[wsTestEdit].place, hashes[placeTestEdit].place);
  assert.notEqual(hashes[wsTestEdit].workspace, hashes[placeTestEdit].workspace);

  assert.equal(hashes[wsConfigEdit].place, hashes[wsTestEdit].place);
  assert.notEqual(hashes[wsConfigEdit].workspace, hashes[wsTestEdit].workspace);

  assert.notEqual(hashes[toolsEdit].place, hashes[wsConfigEdit].place);
  assert.notEqual(hashes[toolsEdit].workspace, hashes[wsConfigEdit].workspace);

  assert.equal(hashes[docsEdit].place, hashes[toolsEdit].place);
  assert.equal(hashes[docsEdit].workspace, hashes[toolsEdit].workspace);

  assert.notEqual(hashes[unknownEdit].place, hashes[docsEdit].place);
  assert.notEqual(hashes[unknownEdit].workspace, hashes[docsEdit].workspace);
});
