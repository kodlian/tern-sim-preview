#!/usr/bin/env bun
// Stands in for xcrun: one list of simulators, and an Xcode that behaves as $FAKE/xcode says.
import { appendFileSync, readFileSync } from "node:fs";
import { createInterface } from "node:readline";

const SLOW_MS = 2500;
const fake = process.env.FAKE!;
const mode = () => readFileSync(`${fake}/xcode`, "utf8");
const answer = (id: number, body: object) => console.log(JSON.stringify({ jsonrpc: "2.0", id, ...body }));
const refuse = (id: number, text: string) => answer(id, { result: { isError: true, content: [{ type: "text", text }] } });

if (process.argv[2] === "simctl") {
	const device = (name: string) => ({ udid: `ID-${name}`, name, state: "Shutdown" });
	console.log(JSON.stringify({
		devices: {
			"com.apple.CoreSimulator.SimRuntime.watchOS-27-3": [device("Watch")],
			"com.apple.CoreSimulator.SimRuntime.iOS-9-3": [device("Old Phone")],
			"com.apple.CoreSimulator.SimRuntime.iOS-27-3": [device("New Phone")],
		},
	}));
	process.exit();
}

for await (const line of createInterface({ input: process.stdin })) {
	const { id, method, params } = JSON.parse(line);
	if (method === "initialize") {
		answer(id, mode() === "refuses" ? { error: { message: "Access denied" } } : { result: {} });
	} else if (params?.name === "XcodeOpenWorkspace") {
		answer(id, { result: { structuredContent: { workspaceIdentifier: mode() === "reopened" ? "second" : "first" } } });
	} else if (params?.name === "RenderPreview") {
		const { workspaceIdentifier, sourceFilePath, previewDefinitionIndexInFile, previewVariantOverrides, preferredRenderDestination: on } = params.arguments;
		appendFileSync(`${fake}/asked`, JSON.stringify([previewDefinitionIndexInFile, previewVariantOverrides, on]) + "\n");
		if (mode() === "reopened" && workspaceIdentifier !== "second") {
			refuse(id, `Unknown workspace identifier '${workspaceIdentifier}'.`);
		} else if (!sourceFilePath.startsWith("App/")) {
			refuse(id, "SourceFileNotFoundInProjectError: File not found");
		} else if (mode() === "watch") {
			refuse(id, 'PreviewFailedError: Preview errored.\n\n|  ProductCannotRunOnTargetDestination: This app cannot run on the selected target device.\n|  buildablePlatformNames: ["watchos", "watchsimulator"]');
		} else if (mode() === "A fails" && sourceFilePath.endsWith("A.swift")) {
			setTimeout(() => refuse(id, "/x/A.swift:2:3: error: bad thing"), SLOW_MS);
		} else {
			if (mode() === "A fails") await Bun.sleep(SLOW_MS);
			answer(id, { result: { structuredContent: { snapshot: { path: `${fake}/picture.png` }, renderedDestination: on?.deviceModelName === "Big Phone" || on?.identifier === "ID-Big" ? { deviceModelName: "Big Phone", identifier: "ID-Big" } : { deviceModelName: "Fake Phone", identifier: "ID-Fake" } } } });
		}
	}
}
