// Prints the path of every Swift file saved under a folder, until its input closes.
import CoreServices
import Foundation

// FSEvents names files by their real path.
let root = String(cString: realpath(CommandLine.arguments[1], nil)!) + "/"
// Dot folders hold builds and other worktrees.
let notSources: Set<Substring> = ["DerivedData", "node_modules"]

func changed(_ path: String) {
    guard path.hasPrefix(root), path.hasSuffix(".swift") else { return }
    let name = path.dropFirst(root.count)
    let folders = name.split(separator: "/").dropLast()
    if folders.contains(where: { $0.hasPrefix(".") || notSources.contains($0) }) { return }
    print(name)
    fflush(stdout)
}

let stream = FSEventStreamCreate(
    nil,
    { _, _, _, paths, _, _ in
        for path in unsafeBitCast(paths, to: NSArray.self) as! [String] { changed(path) }
    },
    nil,
    [root] as CFArray,
    FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
    0.1,
    FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
)!
FSEventStreamSetDispatchQueue(stream, .main)
FSEventStreamStart(stream)
DispatchQueue.global().async {
    while readLine() != nil {}
    exit(0)
}
dispatchMain()
