import Foundation
#if os(iOS)
import os
#endif

public enum ProcessMemory {
    /// How many bytes this process may still take; nil without a limit. The systems of an iPad stop apps and, much
    /// earlier, extensions that take more.
    ///
    /// The simulator has no limit. To see what happens at one, in MB, or 0 for none:
    /// xcrun simctl spawn <UDID> defaults write <bundle id> memoryLimit -int 300
    @Sendable public static func available() -> Int? {
        #if targetEnvironment(simulator)
        let limit = UserDefaults.standard.integer(forKey: "memoryLimit")
        guard limit > 0 else { return nil }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { info in
            info.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? max(0, (limit << 20) - Int(info.phys_footprint)) : nil
        #elseif os(iOS)
        let bytes = os_proc_available_memory()
        return bytes > 0 ? bytes : nil
        #else
        return nil
        #endif
    }
}
