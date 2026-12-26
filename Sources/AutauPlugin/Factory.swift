import AutauEditor
import CAudioUnit
import Foundation

/// The function that Info.plist names: makes an instance of the plugin.
@_cdecl("AutauFactory")
public func autauFactory(_ description: UnsafeRawPointer?) -> UnsafeMutableRawPointer? {
    aau_create(description, coreFunctions)
}

/// An `Instrument` as the core of an Audio Unit. Lives as long as the process.
nonisolated(unsafe) private let coreFunctions: UnsafePointer<aau_core_functions> = {
    let functions = UnsafeMutablePointer<aau_core_functions>.allocate(capacity: 1)
    functions.initialize(to: aau_core_functions(
        create: { unit in
            // A window may keep the instrument when the host is done with the unit.
            let unit = UnitReference(unit!)
            return Unmanaged.passRetained(Instrument(separator: Separation.separator) { aau_state_changed(unit.pointer) }).toOpaque()
        },
        destroy: { Unmanaged<Instrument>.fromOpaque($0!).release() },
        kernel: { instrument($0).session.kernel.pointer },
        set_sample_rate: { instrument($0).session.setSampleRate(Int($1.rounded())) },
        wait_until_finished: { instrument($0).waitUntilFinished() },
        copy_state: { core, size in
            guard let data = try? instrument(core).savedState(), let copy = malloc(max(1, data.count)) else { return nil }
            data.copyBytes(to: copy.assumingMemoryBound(to: UInt8.self), count: data.count)
            size!.pointee = data.count
            return copy
        },
        restore_state: { core, state, size in
            guard let state else { return false }
            do {
                try instrument(core).restore(Data(bytes: state, count: size))
                return true
            } catch {
                return false
            }
        },
        get_view: { bundle, bundleSize, name, nameSize in
            #if os(macOS)
            return copy(Bundle(for: ViewFactory.self).bundlePath, to: bundle!, size: bundleSize)
                && copy(ViewFactory.className, to: name!, size: nameSize)
            #else
            return false
            #endif
        }
    ))
    return UnsafePointer(functions)
}()

private final class UnitReference: @unchecked Sendable {
    let pointer: OpaquePointer

    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
        aau_retain(pointer)
    }

    deinit { aau_release(pointer) }
}

private func instrument(_ core: UnsafeMutableRawPointer?) -> Instrument {
    Unmanaged<Instrument>.fromOpaque(core!).takeUnretainedValue()
}

/// Returns whether it fits.
private func copy(_ string: String, to buffer: UnsafeMutablePointer<CChar>, size: Int) -> Bool {
    string.withCString { source in
        let count = strlen(source) + 1
        guard count <= size else { return false }
        buffer.update(from: source, count: count)
        return true
    }
}
