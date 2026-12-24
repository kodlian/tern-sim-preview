// Runs both blocks in a Tern without a window, with stand-ins for Xcode and the simulators: `swift tests/blocks.swift [part of a test's name]`.
import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
func check(_ holds: Bool, _ what: String) throws { if !holds { throw Failure(what) } }

let files = FileManager.default
let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
// Without a window, Tern's timers stand still while commands keep coming.
let quiet = 1.0
let patience = 15.0

func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
func write(_ path: String, _ text: String) throws { try text.write(toFile: path, atomically: false, encoding: .utf8) }

func start(_ command: [String], in folder: String? = nil, env: [String: String]? = nil, output: Any = FileHandle.nullDevice, errors: Any = FileHandle.nullDevice) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = command
    if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder) }
    if let env { process.environment = env }
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    return process
}

// Swaps text in the plugin's copy, and fails once the plugin no longer has it.
func swap(_ file: String, _ from: String, _ to: String) throws {
    let source = read(file)
    try check(source.contains(from), "\(file) has no \(from)")
    try write(file, source.replacingOccurrences(of: from, with: to))
}

struct Setup {
    var xcode = "works"
    var opens: [String] = [] // a file, then its preview, look and device
    var simulator = ""
    var node = true
    var swiftc = true
}

final class Tern {
    let dir: String
    let env: [String: String]
    let server: Process
    var repo: String { dir + "/repo" }

    init(_ block: String, _ setup: Setup = Setup(), xcrun: String) throws {
        // Short, as a socket's path has a length limit, and real, as git names files that way.
        dir = "/private/tmp/sim-preview-\(UInt32.random(in: 0 ... .max))"
        let plugin = dir + "/plugin", repo = dir + "/repo"
        for folder in [repo + "/App", repo + "/App.xcodeproj", plugin, dir + "/config"] {
            try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        for name in try files.contentsOfDirectory(atPath: tests + "/..") where name.hasSuffix(".luau") || ["plugin.toml", "watch.swift", "icons"].contains(name) {
            try files.copyItem(atPath: tests + "/../" + name, toPath: plugin + "/" + name)
        }
        try files.copyItem(atPath: xcrun, toPath: dir + "/xcrun")
        for file in ["/xcode.luau", "/simulator.luau"] { try swap(plugin + file, "/usr/bin/xcrun", dir + "/xcrun") }
        func opening(_ file: String, _ args: [String]) throws {
            let start = "init = function(cx, args, saved)"
            try swap(plugin + file, start, start + " args = { \"" + args.joined(separator: "\", \"") + "\" }")
        }
        if let file = setup.opens.first { try opening("/preview.luau", [dir + "/" + file] + setup.opens.dropFirst()) }
        if !setup.simulator.isEmpty {
            try opening("/simulator.luau", [setup.simulator])
            // This Tern restarts a block it just opened, and a block that comes back opens nothing by itself.
            try swap(plugin + "/simulator.luau", "if saved then nil", "if false then nil")
        }
        if !setup.swiftc { try swap(plugin + "/preview.luau", "swiftc", "no-such-swiftc") }
        if !setup.node { try swap(plugin + "/simulator.luau", "\"npx\"", "\"no-such-npx\"") }
        try pixel.write(to: URL(fileURLWithPath: dir + "/picture.png"))
        try write(dir + "/xcode", setup.xcode)
        try files.createSymbolicLink(atPath: dir + "/l", withDestinationPath: repo)

        var env = ProcessInfo.processInfo.environment.filter { $0.key != "TERN_PANE" && $0.key != "TERN_WINDOW_KEY" }
        env.merge(["FAKE": dir, "TERN_CONFIG_DIR": dir + "/config", "TERN_DAEMON_SOCKET": dir + "/daemon", "STENCIL_LOG_DIR": dir + "/logs", "STENCIL_LOG": "warn"]) { $1 }
        self.env = env
        try Tern.save(repo, "App/A.swift")
        pause(1.1) // files are listed by the second they changed
        try Tern.save(repo, "App/B.swift")
        try start(["git", "init", "-q"], in: repo).waitUntilExit()
        server = try start(["tern", "serve", "--control", dir + "/control", "--out", dir + "/shots"], in: repo, env: env)

        for _ in 0 ..< 100 where !files.fileExists(atPath: dir + "/control") { pause(0.1) }
        try reload()
        try control("palette", "New " + block)
        try control("key", "Enter")
    }

    func stop() {
        server.terminate()
        server.waitUntilExit()
        try? files.removeItem(atPath: dir)
    }

    @discardableResult func control(_ command: String...) throws -> String {
        let pipe = Pipe()
        let quietly = env.merging(["STENCIL_LOG": "error"]) { $1 }
        let process = try start(["tern", "ctl", "--control", dir + "/control"] + command, env: quietly, output: pipe)
        let said = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: said, as: UTF8.self)
    }

    static func save(_ repo: String, _ path: String) throws {
        let file = repo + "/" + path
        try files.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try write(file, "#Preview(\"P\") { Text(\"\(Int.random(in: 0 ... .max))\") }\n")
    }

    // Saves once the watcher, which is built on first use, runs.
    func save(_ path: String) throws {
        let end = Date() + patience
        while true {
            let search = try start(["pgrep", "-f", "^[^ ]*/watch \(repo)"])
            search.waitUntilExit()
            if search.terminationStatus == 0 { break }
            try check(Date() < end, "Nothing watches for saves")
            pause(0.2)
        }
        pause(0.5)
        try Tern.save(repo, path)
    }

    func reload() throws { try control("plugins", "load", dir + "/plugin") }
    func xcode(_ mode: String) throws { try write(dir + "/xcode", mode) }
    func says() throws -> String { try control("tree") }

    @discardableResult func until(_ what: String) throws -> String {
        let end = Date() + patience
        var said = ""
        while Date() < end {
            said = try says()
            if said.contains(what) { return said }
            pause(quiet)
        }
        throw Failure("Never says \"\(what)\":\n\(said.suffix(3000))")
    }

    // What Xcode was asked to draw: which preview, in which look, on what.
    func asked() throws -> [String] {
        try read(dir + "/asked").split(separator: "\n").map { line in
            let one = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let look = (one["previewVariantOverrides"] as? [String: String])?["Color Scheme"] ?? "-"
            let on = (one["preferredRenderDestination"] as? [String: String])?.map { $0.key + "=" + $0.value }.joined() ?? "-"
            return "\(one["previewDefinitionIndexInFile"]!) \(look) \(on)"
        }
    }

    func checkNoErrors() throws {
        for name in try files.contentsOfDirectory(atPath: dir + "/logs") {
            for line in read(dir + "/logs/" + name).split(separator: "\n") { try check(!line.contains("handler failed"), String(line)) }
        }
    }
}

let simulator = "Simulator", preview = "SwiftUI Preview"
let all: [(name: String, block: String, setup: Setup, run: (Tern) throws -> Void)] = [
    ("the simulator list comes back after a reload, with phones first", simulator, Setup(), { t in
        let said = try t.until("Watch")
        let places = ["New Phone", "Old Phone", "Watch"].compactMap { said.range(of: $0)?.lowerBound }
        try check(places.count == 3 && places == places.sorted(), "The simulators are out of order")
        try check(said.contains("Refresh"), "There is no Refresh")
        try t.reload()
        pause(quiet)
        try t.until("New Phone")
        try t.checkNoErrors()
    }),
    ("without Node a simulator says what it needs", simulator, Setup(simulator: "New Phone", node: false), { t in
        try t.until("Simulators need Node")
        try t.checkNoErrors()
    }),
    ("a preview comes back after a reload", preview, Setup(), { t in
        try t.until("Fake Phone")
        try t.reload()
        pause(quiet)
        try t.until("Fake Phone")
        try t.checkNoErrors()
    }),
    ("a preview whose file is gone moves on to another", preview, Setup(), { t in
        try t.until("B.swift")
        try t.until("Fake Phone")
        try files.moveItem(atPath: t.repo + "/App/B.swift", toPath: t.repo + "/gone")
        try t.reload()
        try t.until("A.swift")
        try t.until("Fake Phone")
    }),
    ("Xcode is asked again after it refused", preview, Setup(xcode: "refuses"), { t in
        try t.until("Access denied")
        try t.xcode("works")
        try t.save("App/B.swift")
        try t.until("Fake Phone")
        try check(!t.says().contains("Access denied"), "Still says access is denied")
    }),
    ("a project Xcode closed is opened again", preview, Setup(), { t in
        try t.until("Fake Phone")
        try t.xcode("reopened")
        try t.save("App/A.swift")
        try t.until("A.swift")
        try t.until("Fake Phone")
        try check(!t.says().contains("Unknown workspace"), "Still asks for the closed project")
    }),
    ("an error stays with its own file", preview, Setup(xcode: "A fails"), { t in
        try t.until("Fake Phone")
        try t.save("App/A.swift")
        try t.until("A.swift:2: bad thing")
        try t.save("App/B.swift")
        try check(!t.until("B.swift").contains("bad thing"), "B shows A's error")
        try t.until("Fake Phone")
        // A fails while B is already chosen.
        try t.save("App/A.swift")
        try t.until("A.swift")
        try t.save("App/B.swift")
        try t.until("B.swift")
        for _ in 0 ..< 5 {
            try check(!t.says().contains("bad thing"), "B shows A's late error")
            pause(quiet)
        }
    }),
    ("saves in another worktree are left alone", preview, Setup(), { t in
        try t.until("Fake Phone")
        try t.save(".worktrees/other/App/C.swift")
        pause(2)
        try check(!t.says().contains("C.swift"), "Shows a file of another worktree")
        try t.save("App/A.swift")
        try t.until("A.swift")
    }),
    ("a file reached through a link finds its project", preview, Setup(opens: ["l/App/A.swift"]), { t in
        try t.until("Fake Phone")
    }),
    ("a preview shows with the look and device it was opened with, and keeps them", preview, Setup(opens: ["repo/App/A.swift", "1", "dark", "Big Phone"]), { t in
        try t.until("Big Phone")
        try check(t.asked()[0] == "0 Dark Appearance deviceModelName=Big Phone", "First asked for \(t.asked()[0])")
        let before = try t.asked().count
        try t.save("App/A.swift")
        let end = Date() + patience
        while try t.asked().count == before, Date() < end { pause(quiet) }
        let asked = try t.asked()
        try check(asked.count > before, "Isn't drawn again after a save")
        try check(asked.last == "0 Dark Appearance identifier=ID-Big", "Then asked for \(asked.last!)")
    }),
    ("a device that isn't there is said", preview, Setup(opens: ["repo/App/A.swift", "", "", "No Phone"]), { t in
        try t.until("Xcode has no No Phone for this preview")
        try t.until("Fake Phone")
    }),
    ("a preview that isn't there is said", preview, Setup(opens: ["repo/App/A.swift", "3", "", ""]), { t in
        try t.until("There is no preview 3 in this file, only 1")
    }),
    ("a watch app's preview says why it can't show", preview, Setup(xcode: "watch"), { t in
        try t.until("Previews of a watch app can't be shown here yet")
    }),
    ("without a way to notice saves a preview still shows", preview, Setup(swiftc: false), { t in
        try t.until("Fake Phone")
        try t.until("Previews won't follow your saves")
    }),
]

setvbuf(stdout, nil, _IOLBF, 0)
let xcrun = NSTemporaryDirectory() + "sim-preview-xcrun-\(getpid())"
let build = try start(["swiftc", tests + "/xcrun.swift", "-o", xcrun], errors: FileHandle.standardError)
build.waitUntilExit()
guard build.terminationStatus == 0 else { exit(1) }

let wanted = CommandLine.arguments.dropFirst().first ?? ""
let chosen = all.filter { wanted.isEmpty || $0.name.contains(wanted) }
var failed = 0
for test in chosen {
    do {
        let t = try Tern(test.block, test.setup, xcrun: xcrun)
        defer { t.stop() }
        try test.run(t)
        print("✓ " + test.name)
    } catch {
        failed += 1
        print("✗ \(test.name)\n  \(error)")
    }
}
try? files.removeItem(atPath: xcrun)
print("\(chosen.count - failed) of \(chosen.count) passed")
exit(failed == 0 && !chosen.isEmpty ? 0 : 1)
