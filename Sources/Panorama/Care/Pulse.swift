import AppKit
import CScan
import IOKit.ps

/// The Mac's vital signs. Reads only while somebody is looking.
struct Vitals: Equatable {
    var cpu = 0.0, memUsed: UInt64 = 0, memTotal = ProcessInfo.processInfo.physicalMemory, pressure = 1, swap: UInt64 = 0, down = 0.0, up = 0.0, uptime = ProcessInfo.processInfo.systemUptime, hot = ProcessInfo.processInfo.thermalState.rawValue
    struct Battery: Equatable { var level = 0, charging = false, health: Int?, cycles: Int?, minutes: Int? }; var battery: Battery?
    struct Device: Equatable, Identifiable { let name: String, level: Int; var id: String { name } }; var devices: [Device] = []
    struct Hog: Equatable, Identifiable { let pid: pid_t, name: String, mem: UInt64, cpu: Double, app: Bool; var id: pid_t { pid } }; var hogs: [Hog] = []
    var advice: [String] { var o: [String] = []; if pressure >= 4 { o.append(L("Falta memòria: tanca l'app que en gasta més")) }; if hot >= 2 { o.append(L("El Mac està molt calent")) }; if let b = battery, !b.charging, b.level <= 15 { o.append(L("Bateria baixa")) }; if let h = battery?.health, h < 80 { o.append(L("La bateria ha perdut capacitat (\(percent(h)))")) }; for d in devices where d.level <= 15 { o.append(L("\(d.name): bateria al \(percent(d.level))")) }; if uptime > 21 * 86_400 { o.append(L("Fa \(Int(uptime / 86_400)) dies que no reinicies")) }; return o }
}
final class Pulse {
    private var ticks: (busy: UInt64, all: UInt64)?, net: (Double, UInt64, UInt64)?, times: [pid_t: UInt64] = [:], at = 0.0, slow = (at: -99.0, battery: Vitals.Battery?.none, devices: [Vitals.Device]())
    private func number<T: FixedWidthInteger>(_ n: String, _ t: T.Type) -> T { var v = T.zero, s = MemoryLayout<T>.size; sysctlbyname(n, &v, &s, nil, 0); return v }
    func read() -> Vitals {
        var v = Vitals(); let now = ProcessInfo.processInfo.systemUptime, host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        var c = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4); _ = withUnsafeMutablePointer(to: &c) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) } }
        let t = c.cpu_ticks, busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), all = busy + UInt64(t.2); if let o = ticks, all > o.all, busy >= o.busy { v.cpu = Double(busy - o.busy) / Double(all - o.all) }; ticks = (busy, all)
        var m = vm_statistics64(); n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4); _ = withUnsafeMutablePointer(to: &m) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) } }
        let app = UInt64(m.internal_page_count) - min(UInt64(m.internal_page_count), UInt64(m.purgeable_count)); v.memUsed = min(v.memTotal, (app + UInt64(m.wire_count) + UInt64(m.compressor_page_count)) * UInt64(vm_kernel_page_size)); v.pressure = Int(number("kern.memorystatus_vm_pressure_level", Int32.self))
        var sw = xsw_usage(), k = MemoryLayout<xsw_usage>.size; sysctlbyname("vm.swapusage", &sw, &k, nil, 0); v.swap = sw.xsu_used
        let (i, o) = traffic(); if let p = net, now > p.0, i >= p.1, o >= p.2 { v.down = Double(i - p.1) / (now - p.0); v.up = Double(o - p.2) / (now - p.0) }; net = (now, i, o)
        v.hogs = hogs(now); if now - slow.at > 20 { slow = (now, battery(), devices()) }; v.battery = slow.battery; v.devices = slow.devices; return v
    }
    private func traffic() -> (UInt64, UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], len = 0; guard sysctl(&mib, 6, nil, &len, nil, 0) == 0 else { return (0, 0) }; var b = [UInt8](repeating: 0, count: len + 4096); len = b.count; guard sysctl(&mib, 6, &b, &len, nil, 0) == 0 else { return (0, 0) }; var i: UInt64 = 0, o: UInt64 = 0, p = 0
        b.withUnsafeBytes { r in while p + MemoryLayout<if_msghdr>.size <= len { let h = r.loadUnaligned(fromByteOffset: p, as: if_msghdr.self); if h.ifm_msglen == 0 { break }; if Int32(h.ifm_type) == RTM_IFINFO2, p + MemoryLayout<if_msghdr2>.size <= len { let d = r.loadUnaligned(fromByteOffset: p, as: if_msghdr2.self); if d.ifm_data.ifi_type == 6 { i += d.ifm_data.ifi_ibytes; o += d.ifm_data.ifi_obytes } }; p += Int(h.ifm_msglen) } }; return (i, o)
    }
    private func hogs(_ now: Double) -> [Vitals.Hog] {
        var ids = [pid_t](repeating: 0, count: 4096); let n = Int(proc_listallpids(&ids, Int32(ids.count * 4))); var o: [Vitals.Hog] = [], fresh: [pid_t: UInt64] = [:]; let dt = now - at; at = now; var tb = mach_timebase_info(); mach_timebase_info(&tb); let apps = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        for p in ids.prefix(max(0, n)) where p > 0 { var r = rusage_info_v4(); guard withUnsafeMutablePointer(to: &r, { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V4, $0) } }) == 0 else { continue }; let t = (r.ri_user_time + r.ri_system_time) * UInt64(tb.numer) / UInt64(tb.denom); fresh[p] = t
            let c = times[p].map { t >= $0 && dt > 0 ? Double(t - $0) / 1e9 / dt : 0 } ?? 0; if r.ri_phys_footprint < 80_000_000 && c < 0.05 { continue }; var b = [CChar](repeating: 0, count: 256); proc_name(p, &b, 256); let s = apps[p]?.localizedName ?? String(cString: b); if p != getpid() { o.append(.init(pid: p, name: s.isEmpty ? L("Procés \(p)") : s, mem: r.ri_phys_footprint, cpu: c, app: apps[p]?.activationPolicy == .regular && apps[p]?.bundleIdentifier != "com.apple.finder")) } }
        times = fresh; return Array(o.sorted { $0.mem > $1.mem }.prefix(40))
    }
    private func battery() -> Vitals.Battery? {
        let i = IOPSCopyPowerSourcesInfo().takeRetainedValue(); guard let l = IOPSCopyPowerSourcesList(i).takeRetainedValue() as? [CFTypeRef], let d = l.lazy.compactMap({ IOPSGetPowerSourceDescription(i, $0)?.takeUnretainedValue() as? [String: Any] }).first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }) else { return nil }
        var b = Vitals.Battery(level: d[kIOPSCurrentCapacityKey] as? Int ?? 0, charging: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue); if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0 { b.minutes = m }
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); if s != 0 { func g(_ k: String) -> Int? { IORegistryEntryCreateCFProperty(s, k as CFString, nil, 0)?.takeRetainedValue() as? Int }; b.cycles = g("CycleCount"); if let x = g("NominalChargeCapacity") ?? g("AppleRawMaxCapacity"), let y = g("DesignCapacity"), y > 0 { b.health = min(100, x * 100 / y) }; IOObjectRelease(s) }; return b
    }
    private func devices() -> [Vitals.Device] {
        var it: io_iterator_t = 0, o: [Vitals.Device] = []; guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == 0 else { return [] }; while case let s = IOIteratorNext(it), s != 0 { if let l = IORegistryEntryCreateCFProperty(s, "BatteryPercent" as CFString, nil, 0)?.takeRetainedValue() as? Int { let n = IORegistryEntryCreateCFProperty(s, "Product" as CFString, nil, 0)?.takeRetainedValue() as? String ?? L("Accessori"); if !o.contains(where: { $0.name == n }) { o.append(.init(name: n, level: l)) } }; IOObjectRelease(s) }; IOObjectRelease(it); return o
    }
}
