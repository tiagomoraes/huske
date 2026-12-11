// Which call apps hold the microphone, from Core Audio's process objects
// (macOS 14.2+). One Core Audio client for the whole watch, asked again each
// tick: a new client per question is what wore coreaudiod down for Yogurt
// (its #143).

import CoreAudio
import Darwin
import Foundation
import HuskeCallNames

private func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}

private func uint32(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> UInt32 {
    var a = address(sel)
    var v: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    _ = AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v)
    return v
}

private func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var a = address(sel)
    var size = UInt32(MemoryLayout<CFString?>.size)
    var s: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &s) == noErr, let v = s else { return nil }
    return v.takeRetainedValue() as String
}

/// The bundle id of the outermost app a process sits in: a browser's audio
/// helper lives in Browser.app/Contents/Frameworks/….
func enclosingAppID(_ pid: pid_t) -> String? {
    var buf = [UInt8](repeating: 0, count: 4096)
    let n = proc_pidpath(pid, &buf, UInt32(buf.count))
    guard n > 0 else { return nil }
    let path = String(decoding: buf.prefix(Int(n)), as: UTF8.self)
    guard let r = path.range(of: ".app/") else { return nil }
    return Bundle(path: String(path[..<r.lowerBound]) + ".app")?.bundleIdentifier
}

/// One process Core Audio knows, as far as calls go.
struct AudioUse {
    let app: CallApp
    let pid: pid_t
    let input: Bool
    let output: Bool
}

/// Every call app's process that has audio running, input or output.
@available(macOS 14.2, *)
func callAppAudio() -> [AudioUse] {
    let sys = AudioObjectID(kAudioObjectSystemObject)
    var a = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return [] }
    let me = ProcessInfo.processInfo.processIdentifier
    return ids.compactMap { obj in
        let input = uint32(obj, kAudioProcessPropertyIsRunningInput) != 0
        let output = uint32(obj, kAudioProcessPropertyIsRunningOutput) != 0
        guard input || output else { return nil }
        let pid = pid_t(bitPattern: uint32(obj, kAudioProcessPropertyPID))
        guard pid > 0, pid != me else { return nil }
        let id = string(obj, kAudioProcessPropertyBundleID) ?? ""
        guard let app = CallApps.app(forAudioProcess: id, enclosingApp: enclosingAppID(pid)) else { return nil }
        return AudioUse(app: app, pid: pid, input: input, output: output)
    }
}
