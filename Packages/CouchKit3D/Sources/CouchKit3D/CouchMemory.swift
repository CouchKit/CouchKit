import Foundation
import JavaScriptCore
#if canImport(Darwin)
import Darwin
#endif

/// Process memory probes for 3D games: `CouchKit.memoryInfo()` returns
/// `{ footprint, resident, available }` in bytes (`phys_footprint` is what jetsam counts; `available`
/// is `os_proc_available_memory()` on tvOS / iOS and -1 elsewhere) and `CouchKit.collectGarbage()`
/// asks JavaScriptCore for a collection.
public enum CouchMemory {
    public struct Snapshot: Equatable {
        public let footprint: UInt64
        public let resident: UInt64
        public let available: Int64
    }

    public static func snapshot() -> Snapshot? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return Snapshot(footprint: info.phys_footprint, resident: info.resident_size, available: availableBytes())
    }

    private static func availableBytes() -> Int64 {
        #if os(tvOS) || os(iOS) || os(visionOS)
        return Int64(os_proc_available_memory())
        #else
        return -1
        #endif
    }

    public static func install(into jsCtx: JSContext) {
        let infoFn: @convention(block) () -> [String: Double] = {
            guard let s = snapshot() else { return [:] }
            return ["footprint": Double(s.footprint), "resident": Double(s.resident), "available": Double(s.available)]
        }
        let gcFn: @convention(block) () -> Void = {
            guard let ctx = JSContext.current() else { return }
            JSGarbageCollect(ctx.jsGlobalContextRef)
        }
        jsCtx.setObject(infoFn, forKeyedSubscript: "__CK_MEMORY_INFO" as NSString)
        jsCtx.setObject(gcFn, forKeyedSubscript: "__CK_COLLECT_GARBAGE" as NSString)
        jsCtx.evaluateScript(glue)
    }

    private static let glue = """
    (function (g) {
      var ck = g.CouchKit || (g.CouchKit = {});
      ck.memoryInfo = function () { return typeof g.__CK_MEMORY_INFO === 'function' ? g.__CK_MEMORY_INFO() : null; };
      ck.collectGarbage = function () { if (typeof g.__CK_COLLECT_GARBAGE === 'function') g.__CK_COLLECT_GARBAGE(); };
    })(this);
    """
}
