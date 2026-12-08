// ============================================================================
//  Up 4evr — set-audio-output.swift   (Module 3, OPTIONAL)
// ----------------------------------------------------------------------------
//  Lists the Mac's audio output devices, and can put the default output (and
//  the system/alert output) back on the device you name, optionally muted.
//  macOS moves the default output to any audio interface that is plugged in or
//  reconnects; this puts it back.
//
//  NEEDS the Xcode Command Line Tools for the `swift` command:
//      xcode-select --install
//  That is the only thing in the toolkit that does. Everything else uses
//  tools that ship with macOS. Uses CoreAudio only.
//
//  Usage:
//     swift set-audio-output.swift                  list output devices
//     swift set-audio-output.swift --list           same
//     swift set-audio-output.swift --device "Speakers"
//                     make the output whose name contains "Speakers" the
//                     default output (case-insensitive; must match one device)
//     ... --system-too   also make it the system (alert sounds) output
//     ... --mute         also mute it (everything sent to it goes silent)
//     ... --dry-run      say what would change, change nothing
//
//  Each device is listed as, for example:
//     Mac Studio Speakers  (built-in; default output, alert output; mute on)
//  Exit status: 0 = done, 1 = something could not be changed, 2 = bad usage
//  or no single device matched.
// ============================================================================
import CoreAudio
import Foundation

// --- arguments ---------------------------------------------------------------
var wanted: String? = nil
var systemToo = false
var mute = false
var previewOnly = false

var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
  let arg = args.removeFirst()
  switch arg {
  case "--list":
    break
  case "--device":
    if args.isEmpty {
      print("--device needs part of a device name, e.g. --device \"Speakers\"")
      exit(2)
    }
    wanted = args.removeFirst()
  case "--system-too":
    systemToo = true
  case "--mute":
    mute = true
  case "--dry-run":
    previewOnly = true
  default:
    print("Unknown option: \(arg)")
    print("Usage: swift set-audio-output.swift [--list] [--device \"<part of name>\"] [--system-too] [--mute] [--dry-run]")
    exit(2)
  }
}

// --- CoreAudio helpers ---------------------------------------------------------
let systemObject = AudioObjectID(kAudioObjectSystemObject)

func prop(
  _ selector: AudioObjectPropertySelector,
  _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> AudioObjectPropertyAddress {
  return AudioObjectPropertyAddress(
    mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

// Read one fixed-size property value, or nil if the object lacks it.
func getValue<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
  var addr = addr
  guard AudioObjectHasProperty(object, &addr) else { return nil }
  var value = initial
  var size = UInt32(MemoryLayout<T>.size)
  let status = withUnsafeMutablePointer(to: &value) {
    AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
  }
  return status == noErr ? value : nil
}

// Write one fixed-size property value; true if CoreAudio accepted it.
func setValue<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ newValue: T) -> Bool {
  var addr = addr
  var value = newValue
  let size = UInt32(MemoryLayout<T>.size)
  let status = withUnsafeMutablePointer(to: &value) {
    AudioObjectSetPropertyData(object, &addr, 0, nil, size, $0)
  }
  return status == noErr
}

func allDevices() -> [AudioDeviceID] {
  var addr = prop(kAudioHardwarePropertyDevices)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(systemObject, &addr, 0, nil, &size) == noErr else { return [] }
  var list = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
  guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &list) == noErr else { return [] }
  return list
}

func deviceName(_ id: AudioDeviceID) -> String {
  let cfName: Unmanaged<CFString>? = getValue(id, prop(kAudioObjectPropertyName), nil) ?? nil
  if let cfName = cfName { return cfName.takeRetainedValue() as String }
  return "device \(id)"
}

// A device is an output if it has at least one output stream.
func hasOutput(_ id: AudioDeviceID) -> Bool {
  var addr = prop(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
  var size: UInt32 = 0
  return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
}

func transportLabel(_ id: AudioDeviceID) -> String {
  let kind = getValue(id, prop(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
  switch kind {
  case kAudioDeviceTransportTypeBuiltIn: return "built-in"
  case kAudioDeviceTransportTypeUSB: return "USB"
  case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
  case kAudioDeviceTransportTypeHDMI: return "HDMI"
  case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
  case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
  case kAudioDeviceTransportTypeAggregate: return "aggregate"
  case kAudioDeviceTransportTypeVirtual: return "virtual"
  default: return "other"
  }
}

let muteProp = prop(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

// true / false, or nil when the device has no master mute control.
func isMuted(_ id: AudioDeviceID) -> Bool? {
  guard let raw = getValue(id, muteProp, UInt32(0)) else { return nil }
  return raw != 0
}

// --- list --------------------------------------------------------------------
let defaultOutputProp = prop(kAudioHardwarePropertyDefaultOutputDevice)
let systemOutputProp = prop(kAudioHardwarePropertyDefaultSystemOutputDevice)

let outputDevices = allDevices().filter { hasOutput($0) }
let defaultOutputNow = getValue(systemObject, defaultOutputProp, AudioDeviceID(0))
let alertOutputNow = getValue(systemObject, systemOutputProp, AudioDeviceID(0))

print("Audio output devices:")
for id in outputDevices {
  var parts: [String] = [transportLabel(id)]
  var tags: [String] = []
  if id == defaultOutputNow { tags.append("default output") }
  if id == alertOutputNow { tags.append("alert output") }
  if !tags.isEmpty { parts.append(tags.joined(separator: ", ")) }
  if let m = isMuted(id) { parts.append(m ? "mute on" : "mute off") } else { parts.append("no mute control") }
  print("  \(deviceName(id))  (\(parts.joined(separator: "; ")))")
}

guard let wantedText = wanted else { exit(0) }

// --- find the one device the name points to ----------------------------------
// An exact (case-insensitive) name wins; otherwise the text must be contained
// in exactly one output's name.
let needle = wantedText.lowercased()
var matches = outputDevices.filter { deviceName($0).lowercased() == needle }
if matches.isEmpty {
  matches = outputDevices.filter { deviceName($0).lowercased().contains(needle) }
}
if matches.count != 1 {
  if matches.isEmpty {
    print("No output device name contains \"\(wantedText)\".")
  } else {
    let names = matches.map { deviceName($0) }.joined(separator: ", ")
    print("\"\(wantedText)\" matches more than one output (\(names)); use more of the name.")
  }
  exit(2)
}
let target = matches[0]
let targetName = deviceName(target)

// --- change what needs changing ----------------------------------------------
let changeWord = previewOnly ? "would change" : "changed"
var failed = false

var roleChanges: [(String, AudioObjectPropertyAddress, AudioDeviceID?)] = [
  ("default output", defaultOutputProp, defaultOutputNow)
]
if systemToo {
  roleChanges.append(("system (alert) output", systemOutputProp, alertOutputNow))
}

for (which, addr, before) in roleChanges {
  if before == target {
    print("unchanged: \(which) is already \(targetName)")
    continue
  }
  let beforeName = before.map { deviceName($0) } ?? "none"
  if previewOnly || setValue(systemObject, addr, target) {
    print("\(changeWord): \(which) from \(beforeName) to \(targetName)")
  } else {
    print("FAILED: could not make \(targetName) the \(which) (still \(beforeName))")
    failed = true
  }
}

if mute {
  switch isMuted(target) {
  case .some(true):
    print("unchanged: \(targetName) is already muted")
  case .some(false):
    if previewOnly || setValue(target, muteProp, UInt32(1)) {
      print("\(changeWord): muted \(targetName)")
    } else {
      print("FAILED: could not mute \(targetName)")
      failed = true
    }
  case .none:
    print("FAILED: \(targetName) has no mute control; turn its volume down instead")
    failed = true
  }
}

exit(failed ? 1 : 0)
