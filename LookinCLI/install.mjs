#!/usr/bin/env node
//
// lookin-cli skill installer.
//
//   npx @andy-sheng/lookin-cli-skill      (published)
//   cd Lookin/LookinCLI && npx .          (from a local checkout)
//   node Lookin/LookinCLI/install.mjs     (no npx)
//
// Steps:
//   1. Copy the skill into ~/.claude/skills/lookin-cli/  (always)
//   2. If `lookin-cli` isn't on PATH and the LookinServer sources are reachable,
//      build the binary and symlink it into ~/.local/bin/  (best effort)
//
// macOS only. No third-party dependencies — Node stdlib only.

import { existsSync, mkdirSync, copyFileSync, readdirSync, rmSync, symlinkSync, chmodSync } from "node:fs";
import { homedir, platform } from "node:os";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";

const PKG_DIR = dirname(fileURLToPath(import.meta.url));
const HOME = homedir();

const ok = (m) => process.stdout.write(`\x1b[32m✓\x1b[0m ${m}\n`);
const info = (m) => process.stdout.write(`  ${m}\n`);
const warn = (m) => process.stderr.write(`\x1b[33m⚠\x1b[0m ${m}\n`);

if (platform() !== "darwin") {
  warn("lookin-cli only runs on macOS (it talks to iOS simulators / USB devices). Aborting.");
  process.exit(1);
}

// ── 1. Install the skill ────────────────────────────────────────────────────
const skillSrc = join(PKG_DIR, "skill");
const skillDest = join(HOME, ".claude", "skills", "lookin-cli");
if (!existsSync(join(skillSrc, "SKILL.md"))) {
  warn(`skill/SKILL.md not found in the package at ${skillSrc} — cannot install the skill.`);
  process.exit(1);
}
mkdirSync(skillDest, { recursive: true });
for (const file of readdirSync(skillSrc)) {
  copyFileSync(join(skillSrc, file), join(skillDest, file));
}
ok(`Skill installed → ${skillDest}`);

// ── 2. Ensure the binary is on PATH (best effort) ───────────────────────────
function onPath(cmd) {
  try {
    execFileSync("/usr/bin/which", [cmd], { stdio: "ignore" });
    return true;
  } catch {
    return false;
  }
}

if (onPath("lookin-cli")) {
  ok("lookin-cli already on PATH — nothing to build.");
  done();
}

const buildScript = join(PKG_DIR, "build.sh");
const serverRoot = process.env.LOOKIN_SERVER_ROOT || resolve(PKG_DIR, "..", "..", "LookinServer");
const canBuild = existsSync(buildScript) && existsSync(join(serverRoot, "Src", "Main", "Shared"));

if (!canBuild) {
  warn("lookin-cli is not on PATH and the LookinServer sources aren't reachable from here,");
  warn("so the binary can't be built automatically. Build it from a full Lookin checkout:");
  info("git clone https://github.com/andy-sheng/Lookin.git   # (and the LookinServer repo beside it)");
  info("Lookin/LookinCLI/build.sh                            # → Lookin/LookinCLI/bin/lookin-cli");
  info('then add that bin/ dir to your PATH, or re-run this installer from the checkout.');
  done();
}

try {
  info("Building lookin-cli (clang)…");
  execFileSync("bash", [buildScript], { stdio: "inherit", env: { ...process.env, LOOKIN_SERVER_ROOT: serverRoot } });
} catch (e) {
  warn(`Build failed: ${e.message}`);
  warn(`Run it manually to see the error: ${buildScript}`);
  done();
}

const binPath = join(PKG_DIR, "bin", "lookin-cli");
if (!existsSync(binPath)) {
  warn(`Build reported success but ${binPath} is missing — skipping the PATH link.`);
  done();
}

const localBin = join(HOME, ".local", "bin");
mkdirSync(localBin, { recursive: true });
const link = join(localBin, "lookin-cli");
try {
  rmSync(link, { force: true });
  symlinkSync(binPath, link);
  chmodSync(binPath, 0o755);
  ok(`Binary linked → ${link}`);
} catch (e) {
  warn(`Could not link the binary into ${localBin}: ${e.message}`);
  info(`Binary is at ${binPath} — add its dir to your PATH manually.`);
  done();
}

if (!(process.env.PATH || "").split(":").includes(localBin)) {
  warn(`${localBin} is not on your PATH yet. Add this to your shell profile (~/.zshrc):`);
  info(`export PATH="$HOME/.local/bin:$PATH"`);
}

done();

function done() {
  process.stdout.write("\nDone. In Claude Code, the skill triggers on prompts like \"看一下界面层级\" / \"inspect the UI hierarchy\".\n");
  process.exit(0);
}
