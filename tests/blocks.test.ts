// Runs both blocks in a Tern without a window, with stand-ins for Xcode and the simulators: `bun test`.
import { afterEach, expect, test } from "bun:test";
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";

const PLUGIN = `${import.meta.dir}/..`;
const PIXEL = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
const WAIT_MS = 15_000;
// Without a window, Tern's timers stand still while commands keep coming.
const QUIET_MS = 1000;
let stop: (() => Promise<void>) | undefined;

afterEach(async () => {
	await stop?.();
	stop = undefined;
}, 20_000);

// Swaps text in the plugin's copy, and fails once the plugin no longer has it.
function swap(file: string, from: string, to: string) {
	const source = readFileSync(file, "utf8");
	if (!source.includes(from)) throw new Error(`${file} has no ${from}`);
	writeFileSync(file, source.replaceAll(from, to));
}

async function tern(block: "Simulator" | "SwiftUI Preview", { xcode = "works", opens = "", asks = ["", "", ""], bun = true } = {}) {
	// Short, as a socket's path has a length limit.
	const dir = realpathSync(mkdtempSync("/tmp/sim-preview-"));
	const repo = `${dir}/repo`;
	const plugin = `${dir}/plugin`;
	for (const folder of [`${repo}/App`, `${repo}/App.xcodeproj`, plugin, `${dir}/config`]) mkdirSync(folder, { recursive: true });
	for (const name of readdirSync(PLUGIN)) {
		if (/\.(luau|toml)$|^(watch\.ts|icons)$/.test(name)) cpSync(`${PLUGIN}/${name}`, `${plugin}/${name}`, { recursive: true });
	}
	cpSync(`${import.meta.dir}/xcrun.ts`, `${dir}/xcrun`);
	chmodSync(`${dir}/xcrun`, 0o755);
	for (const file of ["xcode.luau", "simulator.luau"]) swap(`${plugin}/${file}`, "/usr/bin/xcrun", `${dir}/xcrun`);
	if (opens) swap(`${plugin}/preview.luau`, "init = function(cx, args, saved)", `init = function(cx, args, saved) args = { "${dir}/${opens}", "${asks.join('", "')}" }`);
	if (!bun) swap(`${plugin}/preview.luau`, '{ "bun"', '{ "no-such-bun"');
	writeFileSync(`${dir}/picture.png`, Buffer.from(PIXEL, "base64"));
	writeFileSync(`${dir}/xcode`, xcode);
	symlinkSync(repo, `${dir}/l`);

	const save = (path: string) => {
		mkdirSync(`${repo}/${path}`.replace(/\/[^/]*$/, ""), { recursive: true });
		writeFileSync(`${repo}/${path}`, `#Preview("P") { Text("${Math.random()}") }\n`);
	};
	save("App/A.swift");
	await Bun.sleep(1100); // files are listed by the second they changed
	save("App/B.swift");
	Bun.spawnSync(["git", "init", "-q"], { cwd: repo });

	const { TERN_PANE, TERN_WINDOW_KEY, ...inherited } = process.env;
	const env = { ...inherited, FAKE: dir, TERN_CONFIG_DIR: `${dir}/config`, TERN_DAEMON_SOCKET: `${dir}/daemon`, STENCIL_LOG_DIR: `${dir}/logs`, STENCIL_LOG: "warn" };
	const socket = `${dir}/control`;
	const server = Bun.spawn(["tern", "serve", "--control", socket, "--out", `${dir}/shots`], { cwd: repo, env, stdout: "ignore", stderr: "ignore" });
	stop = async () => {
		server.kill();
		await server.exited;
		rmSync(dir, { recursive: true, force: true });
	};

	const control = async (...command: string[]) => {
		const child = Bun.spawn(["tern", "ctl", "--control", socket, ...command], { env: { ...env, STENCIL_LOG: "error" }, stderr: "ignore" });
		return new Response(child.stdout).text();
	};
	const says = () => control("tree");
	const until = async (what: string) => {
		const end = Date.now() + WAIT_MS;
		let said = "";
		while (Date.now() < end) {
			said = await says();
			if (said.includes(what)) return said;
			await Bun.sleep(QUIET_MS);
		}
		throw new Error(`Never says "${what}":\n${said.slice(-3000)}`);
	};
	const reload = () => control("plugins", "load", plugin);

	for (let i = 0; !existsSync(socket) && i < 100; i++) await Bun.sleep(100);
	await reload();
	await control("palette", `New ${block}`);
	await control("key", "Enter");
	return {
		repo, save, says, until, reload,
		xcode: (mode: string) => writeFileSync(`${dir}/xcode`, mode),
		asked: () => readFileSync(`${dir}/asked`, "utf8").trim().split("\n").map((line) => JSON.parse(line)),
		errors: () => readdirSync(`${dir}/logs`).flatMap((name) => readFileSync(`${dir}/logs/${name}`, "utf8").split("\n")).filter((line) => line.includes("handler failed")),
	};
}

test("the simulator list comes back after a reload, with phones first", async () => {
	const t = await tern("Simulator");
	const said = await t.until("Watch");
	const places = ["New Phone", "Old Phone", "Watch"].map((name) => said.indexOf(name));
	expect(places).toEqual([...places].sort((a, b) => a - b));
	expect(said).toContain("Refresh");
	await t.reload();
	await Bun.sleep(1000);
	await t.until("New Phone");
	expect(t.errors()).toEqual([]);
}, 60_000);

test("a preview comes back after a reload", async () => {
	const t = await tern("SwiftUI Preview");
	await t.until("Fake Phone");
	await t.reload();
	await Bun.sleep(1000);
	await t.until("Fake Phone");
	expect(t.errors()).toEqual([]);
}, 60_000);

test("a preview whose file is gone moves on to another", async () => {
	const t = await tern("SwiftUI Preview");
	await t.until("B.swift");
	await t.until("Fake Phone");
	renameSync(`${t.repo}/App/B.swift`, `${t.repo}/gone`);
	await t.reload();
	await t.until("A.swift");
	await t.until("Fake Phone");
}, 60_000);

test("Xcode is asked again after it refused", async () => {
	const t = await tern("SwiftUI Preview", { xcode: "refuses" });
	await t.until("Access denied");
	t.xcode("works");
	t.save("App/B.swift");
	await t.until("Fake Phone");
	expect(await t.says()).not.toContain("Access denied");
}, 60_000);

test("a project Xcode closed is opened again", async () => {
	const t = await tern("SwiftUI Preview");
	await t.until("Fake Phone");
	t.xcode("reopened");
	t.save("App/A.swift");
	await t.until("A.swift");
	await t.until("Fake Phone");
	expect(await t.says()).not.toContain("Unknown workspace");
}, 60_000);

test("an error stays with its own file", async () => {
	const t = await tern("SwiftUI Preview", { xcode: "A fails" });
	await t.until("Fake Phone");
	t.save("App/A.swift");
	await t.until("A.swift:2: bad thing");
	t.save("App/B.swift");
	expect(await t.until("B.swift")).not.toContain("bad thing");
	await t.until("Fake Phone");
	// A fails while B is already chosen.
	t.save("App/A.swift");
	await t.until("A.swift");
	t.save("App/B.swift");
	await t.until("B.swift");
	for (let i = 0; i < 5; i++) {
		expect(await t.says()).not.toContain("bad thing");
		await Bun.sleep(QUIET_MS);
	}
}, 60_000);

test("saves in another worktree are left alone", async () => {
	const t = await tern("SwiftUI Preview");
	await t.until("Fake Phone");
	t.save(".worktrees/other/App/C.swift");
	await Bun.sleep(2000);
	expect(await t.says()).not.toContain("C.swift");
	t.save("App/A.swift");
	await t.until("A.swift");
}, 60_000);

test("a file reached through a link finds its project", async () => {
	const t = await tern("SwiftUI Preview", { opens: "l/App/A.swift" });
	await t.until("Fake Phone");
}, 60_000);

test("a preview shows with the look and device it was opened with, and keeps them", async () => {
	const t = await tern("SwiftUI Preview", { opens: "repo/App/A.swift", asks: ["1", "dark", "Big Phone"] });
	await t.until("Big Phone");
	const dark = { "Color Scheme": "Dark Appearance" };
	expect(t.asked()[0]).toEqual([0, dark, { deviceModelName: "Big Phone" }]);
	const before = t.asked().length;
	t.save("App/A.swift");
	for (const end = Date.now() + WAIT_MS; t.asked().length === before && Date.now() < end; ) await Bun.sleep(QUIET_MS);
	expect(t.asked().length).toBeGreaterThan(before);
	expect(t.asked().at(-1)).toEqual([0, dark, { identifier: "ID-Big" }]);
}, 60_000);

test("a device or preview that isn't there is said", async () => {
	const t = await tern("SwiftUI Preview", { opens: "repo/App/A.swift", asks: ["", "", "No Phone"] });
	await t.until("Xcode has no No Phone for this preview");
	await t.until("Fake Phone");
	await stop?.();
	const other = await tern("SwiftUI Preview", { opens: "repo/App/A.swift", asks: ["3", "", ""] });
	await other.until("There is no preview 3 in this file, only 1");
}, 60_000);

test("a watch app's preview says why it can't show", async () => {
	const t = await tern("SwiftUI Preview", { xcode: "watch" });
	await t.until("Previews of a watch app can't be shown here yet");
}, 60_000);

test("without Bun a preview still shows", async () => {
	const t = await tern("SwiftUI Preview", { bun: false });
	await t.until("Fake Phone");
}, 60_000);
