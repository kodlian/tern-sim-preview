// Prints the path of every Swift file saved under a folder, until its input closes.
import { watch } from "node:fs";

// Dot folders hold builds and other worktrees.
const NOT_SOURCES = /(^|\/)(\.[^/]+|DerivedData|node_modules)\//;
watch(process.argv[2]!, { recursive: true }, (_, name) => {
	if (name?.endsWith(".swift") && !NOT_SOURCES.test(name)) console.log(name);
});
process.stdin.on("end", () => process.exit()).resume();
