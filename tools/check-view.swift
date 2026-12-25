// Opens the installed plugin like a host, asks for its view and saves a picture of it as .build/view.png.
import AppKit
import AudioToolbox
import AudioUnit

func check(_ status: OSStatus, _ what: String) {
    guard status == noErr else { fatalError("\(what): \(status)") }
}

func code(_ text: String) -> OSType { text.utf8.reduce(0) { $0 << 8 | OSType($1) } }

var description = AudioComponentDescription(componentType: code("aumu"), componentSubType: code("utau"),
                                            componentManufacturer: code("Astj"), componentFlags: 0, componentFlagsMask: 0)
guard let component = AudioComponentFindNext(nil, &description) else { fatalError("not installed") }
var instance: AudioComponentInstance?
check(AudioComponentInstanceNew(component, &instance), "open")
let unit = instance!

_ = NSApplication.shared
var size: UInt32 = 0
check(AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, nil), "view info")
let info = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8).bindMemory(to: AudioUnitCocoaViewInfo.self, capacity: 1)
check(AudioUnitGetProperty(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, info, &size), "view")
let url = info.pointee.mCocoaAUViewBundleLocation.takeRetainedValue() as URL
let name = info.pointee.mCocoaAUViewClass.takeRetainedValue() as String
print("view:", name, "in", url.path)
guard let bundle = Bundle(url: url), bundle.load(), let type = bundle.classNamed(name) as? NSObject.Type,
      let factory = type.init() as? AUCocoaUIBase, let view = factory.uiView(forAudioUnit: unit, with: NSSize(width: 480, height: 300))
else { fatalError("no view") }

let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
window.contentView = view
window.orderFrontRegardless()
RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
print("size:", view.frame.size)
let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
view.cacheDisplay(in: view.bounds, to: picture)
try picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/view.png"))
window.contentView = nil
check(AudioComponentInstanceDispose(unit), "close")
