import Darwin
import Foundation

/// Process memory as reported by the kernel (the same number Activity Monitor shows).
public enum MemoryFootprint {
    public static func current() -> Int64 {
        Int64(clamping: taskInfo()?.phys_footprint ?? 0)
    }

    public static func peak() -> Int64 {
        Int64(clamping: taskInfo()?.ledger_phys_footprint_peak ?? 0)
    }

    /// Physical RAM installed.
    public static var physicalMemory: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    private static func taskInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }
}
