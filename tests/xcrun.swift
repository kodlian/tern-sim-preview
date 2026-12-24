// Stands in for xcrun: one list of simulators, and an Xcode that behaves as $FAKE/xcode says.
import Foundation

typealias Object = [String: Any]

let slow = 2.5
let fake = ProcessInfo.processInfo.environment["FAKE"]!
func mode() -> String { try! String(contentsOfFile: fake + "/xcode", encoding: .utf8) }

func say(_ object: Object) {
    print(String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!)
    fflush(stdout)
}
func answer(_ id: Any, _ result: Object) { say(["jsonrpc": "2.0", "id": id, "result": result]) }
func refuse(_ id: Any, _ text: String) { answer(id, ["isError": true, "content": [["type": "text", "text": text]]]) }

if CommandLine.arguments.dropFirst().first == "simctl" {
    func device(_ name: String) -> Object { ["udid": "ID-" + name, "name": name, "state": "Shutdown"] }
    say(["devices": [
        "com.apple.CoreSimulator.SimRuntime.watchOS-27-3": [device("Watch")],
        "com.apple.CoreSimulator.SimRuntime.iOS-9-3": [device("Old Phone")],
        "com.apple.CoreSimulator.SimRuntime.iOS-27-3": [device("New Phone")],
    ]])
    exit(0)
}

func render(_ id: Any, _ asked: Object) {
    let file = asked["sourceFilePath"] as! String
    let on = asked["preferredRenderDestination"] as? [String: String] ?? [:]
    let line = try! JSONSerialization.data(withJSONObject: asked, options: .sortedKeys) + Data("\n".utf8)
    let log = fake + "/asked"
    if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }
    let handle = FileHandle(forWritingAtPath: log)!
    handle.seekToEndOfFile()
    handle.write(line)
    handle.closeFile()

    if mode() == "reopened", asked["workspaceIdentifier"] as? String != "second" {
        return refuse(id, "Unknown workspace identifier 'first'.")
    }
    if !file.hasPrefix("App/") { return refuse(id, "SourceFileNotFoundInProjectError: File not found") }
    if mode() == "watch" {
        return refuse(id, "PreviewFailedError: Preview errored.\n\n|  ProductCannotRunOnTargetDestination: This app cannot run on the selected target device.\n|  buildablePlatformNames: [\"watchos\", \"watchsimulator\"]")
    }
    if mode() == "A fails" {
        Thread.sleep(forTimeInterval: slow)
        if file.hasSuffix("A.swift") { return refuse(id, "/x/A.swift:2:3: error: bad thing") }
    }
    let big = on["deviceModelName"] == "Big Phone" || on["identifier"] == "ID-Big"
    answer(id, ["structuredContent": [
        "snapshot": ["path": fake + "/picture.png"],
        "renderedDestination": big ? ["deviceModelName": "Big Phone", "identifier": "ID-Big"] : ["deviceModelName": "Fake Phone", "identifier": "ID-Fake"],
    ]])
}

while let line = readLine() {
    let message = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! Object
    guard let id = message["id"] else { continue }
    let params = message["params"] as? Object ?? [:]
    if message["method"] as? String == "initialize" {
        if mode() == "refuses" { say(["jsonrpc": "2.0", "id": id, "error": ["message": "Access denied"]]) } else { answer(id, [:]) }
    } else if params["name"] as? String == "XcodeOpenWorkspace" {
        answer(id, ["structuredContent": ["workspaceIdentifier": mode() == "reopened" ? "second" : "first"]])
    } else if params["name"] as? String == "RenderPreview" {
        render(id, params["arguments"] as! Object)
    }
}
