// MEDIA-004b item 8: a command-line probe for the NDI bridge, run by hand on a Mac that has the NDI runtime installed and a sender running.
// It uses the same `NDILiveSources` the app uses: it prints what the runtime reports, the sources the finder sees, and then, for the chosen source,
// the state changes and the frames received per second. It makes no sound, opens no window and touches no library of the app.
//
//   wf-ndi-probe [--seconds N] [--source TEXT] [--find-only]
//
// `--source TEXT` picks the first found source whose name contains TEXT (default: the first one found). Exit status 0 when frames were received (or
// with --find-only, when a source was found), 1 otherwise, 2 when the runtime is not usable.
import Foundation
import CoreVideo
import Domain
import MediaEngine

var seconds = 10.0
var wantedArgument: String?
var findOnly = false
var args = Array(CommandLine.arguments.dropFirst())
while let arg = args.first {
    args.removeFirst()
    switch arg {
    case "--seconds": seconds = Double(args.first ?? "") ?? seconds; if !args.isEmpty { args.removeFirst() }
    case "--source": wantedArgument = args.first; if !args.isEmpty { args.removeFirst() }
    case "--find-only": findOnly = true
    default: FileHandle.standardError.write(Data("unknown argument \(arg)\n".utf8)); exit(64)
    }
}

let wanted = wantedArgument
func now() -> Double { ProcessInfo.processInfo.systemUptime }
let start = now()
func stamp() -> String { String(format: "%6.2f s", now() - start) }

let boundary = NDILiveSources()
switch boundary.availability {
case .available: print("\(stamp())  runtime: available")
case .runtimeMissing(let text): print("\(stamp())  runtime: NOT usable. \(text)"); exit(2)
case .notBuilt: print("\(stamp())  runtime: not built"); exit(2)
}

// Finder: started only for this probe, stopped before the receiver opens.
let finder = boundary.makeFinder()
final class Latest: @unchecked Sendable {
    private let lock = NSLock(); private var list: [LiveSourceInfo] = []
    func set(_ l: [LiveSourceInfo]) { lock.lock(); list = l; lock.unlock() }
    var value: [LiveSourceInfo] { lock.lock(); defer { lock.unlock() }; return list }
}
let latest = Latest()
let reader = Task.detached {
    for await list in finder.start() {
        latest.set(list)
        print("\(stamp())  finder: \(list.count) source(s): \(list.map(\.name))")
    }
}
func pick() -> LiveSourceInfo? { latest.value.first { wanted == nil || $0.name.localizedCaseInsensitiveContains(wanted!) } }
let findDeadline = now() + seconds
while pick() == nil && now() < findDeadline { Thread.sleep(forTimeInterval: 0.1) }
finder.stop()
reader.cancel()
guard let source = pick() else { print("\(stamp())  no source found"); exit(1) }
print("\(stamp())  chosen source: \(source.name)")
if findOnly { exit(0) }

// Receiver.
let receiver: any LiveSourceReceiver
do { receiver = try boundary.openReceiver(sourceName: source.name) } catch { print("\(stamp())  could not open: \(error)"); exit(2) }
receiver.setOnStateChange { state in print("\(stamp())  state: \(state)") }
var lastCount = 0
var lastTick = now()
var totalFrames = 0
var sawSizes = Set<String>()
let end = now() + seconds
while now() < end {
    Thread.sleep(forTimeInterval: 1.0)
    let t = now()
    let snap = receiver.snapshot()
    let delta = snap.framesReceived - lastCount
    lastCount = snap.framesReceived
    totalFrames = snap.framesReceived
    let fps = Double(delta) / (t - lastTick)
    lastTick = t
    var pixel = "-"
    if let buffer = receiver.latestPixelBuffer() {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        if let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) { pixel = "bgra(0,0)=\(base[0]),\(base[1]),\(base[2]),\(base[3])" }
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
    }
    if let w = snap.width, let h = snap.height { sawSizes.insert("\(w)x\(h)") }
    print("\(stamp())  \(snap.state)  size \(snap.width.map(String.init) ?? "-")x\(snap.height.map(String.init) ?? "-")  declared \(snap.frameRate.map { String(format: "%.2f", $0) } ?? "-") fps  measured \(String(format: "%.1f", fps)) fps  frames \(snap.framesReceived)  replaced-before-shown \(snap.framesReplacedBeforeShown)  \(pixel)")
}
receiver.close()
print("\(stamp())  closed. total frames \(totalFrames), sizes \(sawSizes.sorted())")
exit(totalFrames > 0 ? 0 : 1)
