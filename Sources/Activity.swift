import Darwin
import IOKit
import SwiftUI

/// What the Mac is doing, sampled every couple of seconds while the Activity page is open (and
/// not at all otherwise), from the same counters Activity Monitor reads.
@MainActor
final class SystemStats: ObservableObject {
    struct Process: Equatable, Identifiable {
        var id: Int32 { pid }
        let pid: Int32
        let name: String
        let cpu: Double  // 1 is one core, fully busy
    }

    struct Snapshot: Equatable {
        var cpu = 0.0           // all cores, 0...1
        var memoryUsed = 0.0    // bytes
        var memoryTotal = Double(ProcessInfo.processInfo.physicalMemory)
        var down = 0.0, up = 0.0  // bytes a second
        var battery: Int?
        var charging = false
        var busiest: [Process] = []
        var ownCPU = 0.0        // the app itself
        var ownMemory = 0.0
        /// The chip's and the battery's temperatures, in °C (see `Thermals`).
        var chipTemp: Double?
        var batteryTemp: Double?
    }

    /// (Set only by sampling, and by the tests' pictures.)
    @Published var snapshot = Snapshot()
    /// Recent CPU readings, oldest first, for the graph.
    @Published var history: [Double] = []

    private static let interval = 2.0
    private let sampler = Sampler()
    private let queue = DispatchQueue(label: "oyl.Activity", qos: .utility)
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        sample()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func sample() {
        queue.async { [weak self, sampler] in
            let snapshot = sampler.sample()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.snapshot = snapshot
                    self.history = Array((self.history + [snapshot.cpu]).suffix(30))
                }
            }
        }
    }
}

/// Reads the counters and works out rates from the last reading. Only used on its queue.
private final class Sampler: @unchecked Sendable {
    private var cpuTicks: (busy: UInt64, total: UInt64)?
    private var network: [String: (down: UInt32, up: UInt32)] = [:]
    private var processTimes: [Int32: UInt64] = [:]
    private var last: TimeInterval?
    private let sensors = Thermals.Sensors()
    private let timebase: (numer: Double, denom: Double) = {
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        return (Double(info.numer), Double(info.denom))
    }()

    func sample() -> SystemStats.Snapshot {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = last.map { now - $0 } ?? 0
        last = now
        var snapshot = SystemStats.Snapshot()
        snapshot.cpu = cpu()
        (snapshot.memoryUsed, snapshot.memoryTotal) = memory()
        (snapshot.down, snapshot.up) = traffic(over: elapsed)
        if let battery = Battery.read() {
            snapshot.battery = battery.percent
            snapshot.charging = !battery.onBattery
        }
        let processes = self.processes(over: elapsed)
        snapshot.busiest = Array(processes.sorted { $0.cpu > $1.cpu }.prefix(3))
        snapshot.ownCPU = processes.first { $0.pid == getpid() }?.cpu ?? 0
        snapshot.ownMemory = ownMemory()
        let thermals = Thermals.pick(sensors.read())
        (snapshot.chipTemp, snapshot.batteryTemp) = (thermals.chip, thermals.battery)
        return snapshot
    }

    private func cpu() -> Double {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return 0 }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        for core in 0..<Int(count) {
            let ticks = { (state: Int32) in UInt64(UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)])) }
            let working = ticks(CPU_STATE_USER) + ticks(CPU_STATE_SYSTEM) + ticks(CPU_STATE_NICE)
            busy += working
            total += working + ticks(CPU_STATE_IDLE)
        }
        defer { cpuTicks = (busy, total) }
        guard let previous = cpuTicks, total > previous.total else { return 0 }
        return Double(busy - previous.busy) / Double(total - previous.total)
    }

    /// Used the way Activity Monitor counts it: app memory, wired and compressed.
    private func memory() -> (Double, Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard result == KERN_SUCCESS else { return (0, total) }
        let pages = Int(stats.internal_page_count) - Int(stats.purgeable_count) + Int(stats.wire_count) + Int(stats.compressor_page_count)
        return (Double(max(pages, 0)) * Double(vm_kernel_page_size), total)
    }

    /// Wi-Fi and Ethernet (the en interfaces), so VPN traffic isn't counted twice.
    private func traffic(over elapsed: TimeInterval) -> (Double, Double) {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return (0, 0) }
        defer { freeifaddrs(addresses) }
        var current: [String: (down: UInt32, up: UInt32)] = [:]
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }).map(\.pointee) {
            guard entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            current[name] = (data.pointee.ifi_ibytes, data.pointee.ifi_obytes)
        }
        defer { network = current }
        guard elapsed > 0 else { return (0, 0) }
        var down = 0.0, up = 0.0
        for (name, now) in current {
            guard let before = network[name] else { continue }
            // The counters are 32-bit and wrap around.
            down += Double(now.down &- before.down)
            up += Double(now.up &- before.up)
        }
        return (down / elapsed, up / elapsed)
    }

    private func processes(over elapsed: TimeInterval) -> [SystemStats.Process] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [Int32](repeating: 0, count: capacity)
        let found = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.size)))
        var times: [Int32: UInt64] = [:]
        var processes: [SystemStats.Process] = []
        for pid in pids.prefix(max(found, 0)) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let time = info.pti_total_user + info.pti_total_system
            times[pid] = time
            guard elapsed > 0, let before = processTimes[pid], time > before else { continue }
            let seconds = Double(time - before) * timebase.numer / timebase.denom / 1e9
            processes.append(SystemStats.Process(pid: pid, name: name(of: pid), cpu: seconds / elapsed))
        }
        processTimes = times
        return processes
    }

    private func name(of pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        let name = String(cString: buffer)
        return name.isEmpty ? "pid \(pid)" : name
    }

    private func ownMemory() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) : 0
    }
}

/// The computer page: the processor, memory, network, battery and temperatures, and the busiest
/// apps, all in its pink.
struct ActivityPage: View {
    @ObservedObject var stats: SystemStats

    /// The page's pink, for every meter, graph and figure on it.
    static let tint = Color(red: 1, green: 0.42, blue: 0.74)
    @Environment(\.notchTheme) private var theme
    /// The page's pink as this look shows it (paler, in Midnight Oyl).
    private var tint: Color { theme.tint(ActivityPage.tint) }

    var body: some View {
        system
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .onAppear { stats.start() }
            .onDisappear { stats.stop() }
    }

    var system: some View {
        let now = stats.snapshot
        return HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                metric("CPU") {
                    Sparkline(values: stats.history)
                        .frame(width: 92, height: 16)
                    value(Self.percent(now.cpu))
                }
                metric("memory") {
                    Meter(fraction: now.memoryTotal > 0 ? now.memoryUsed / now.memoryTotal : 0)
                        .frame(width: 92, height: 5)
                    value(String(format: "%.1f / %.0f GB", now.memoryUsed / 1_073_741_824, now.memoryTotal / 1_073_741_824))
                }
                metric("network") {
                    value("↓ \(Self.rate(now.down))   ↑ \(Self.rate(now.up))")
                }
                if let battery = now.battery {
                    metric("battery") {
                        Meter(fraction: Double(battery) / 100).frame(width: 92, height: 5)
                        value("\(battery)%" + (now.charging ? " · charging" : ""))
                    }
                }
                if let chip = now.chipTemp {
                    metric("temp") {
                        Meter(fraction: Thermals.fraction(chip)).frame(width: 92, height: 5)
                        value(Thermals.said(chip) + (now.batteryTemp.map { " · battery " + Thermals.said($0) } ?? ""))
                    }
                    .help("the chip's temperature (its dies' on average), and the battery's")
                }
            }
            // Its figures whole: the busiest apps' names give way instead.
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                Text("busiest")
                    .notchFont(size: 10, weight: .semibold)
                    .foregroundStyle(tint.opacity(0.7))
                ForEach(now.busiest) { process in
                    HStack(spacing: 6) {
                        Text(process.name)
                            .notchFont(size: 11, weight: .medium)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Self.percent(process.cpu))
                            .notchFont(size: 11, weight: .medium, digits: true)
                            .foregroundStyle(tint.opacity(0.8))
                    }
                }
                Spacer(minLength: 0)
                Text("Oyl: \(Self.percent(now.ownCPU)) · \(Int(now.ownMemory / 1_048_576)) MB")
                    .notchFont(size: 10, weight: .medium, digits: true)
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .help("Oyl's own share of the processor, and its memory")
            }
            .frame(maxWidth: .infinity, maxHeight: Layout.activitySystemHeight, alignment: .topLeading)  // Claude's rows under it
        }
    }

    private func metric<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .notchFont(size: 11, weight: .medium)
                .foregroundStyle(tint.opacity(0.75))
                .frame(width: 54, alignment: .leading)
            content()
        }
        .frame(height: 16)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .notchFont(size: 11, weight: .medium, digits: true)
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    static func rate(_ bytes: Double) -> String {
        if bytes >= 1_048_576 { return String(format: "%.1f MB/s", bytes / 1_048_576) }
        return "\(Int(bytes / 1024)) KB/s"
    }

    /// Three figures at most: 860, 4.2k, 310k, 1.24M, 12.4M.
    static func tokens(_ count: Int) -> String {
        let value = Double(count)
        switch count {
        case ..<1000: return "\(count)"
        case ..<9_950: return String(format: "%.1fk", value / 1e3)
        case ..<999_500: return String(format: "%.0fk", value / 1e3)
        case ..<9_995_000: return String(format: "%.2fM", value / 1e6)
        case ..<99_950_000: return String(format: "%.1fM", value / 1e6)
        default: return String(format: "%.0fM", value / 1e6)
        }
    }
}

/// The PC, under the Mac on the Computer page (with other computers on, see `RemoteUsage`): whether
/// it's up, as Tailscale has it (see `TailnetPC`), and how long since it last sent; a way to open
/// it in RustDesk; then, as it last sent them, its processor (graphed, as the Mac's is), memory,
/// graphics (an NVIDIA card's use, temperature and memory) and battery, where it has them. All of
/// it dimmed once it's two minutes old. In the page's pink, as the Mac's are.
struct PCSection: View {
    @ObservedObject private var remote = RemoteUsage.shared
    @ObservedObject private var pc = TailnetPC.shared
    /// Shown in place of what's heard, and when it is (for pictures of it).
    var given: (latest: RemoteUsage.Latest?, peer: TailnetPC.Peer?, now: Date)? = nil
    @Environment(\.notchTheme) private var theme
    private var tint: Color { theme.tint(ActivityPage.tint) }

    /// Whether it's on the page: with other computers on, once the PC's been heard of.
    @MainActor static var isShown: Bool {
        Feature.remoteUsage.isOn && (TailnetPC.shared.peer != nil || !RemoteUsage.shared.latest.isEmpty)
    }

    /// How tall it is, with `rows` rows of stats (and the gap over it).
    nonisolated static func height(rows: Int) -> CGFloat { 8 + 16 + CGFloat(rows) * 24 }

    /// Older than this, what's shown is dimmed.
    nonisolated static let stale: TimeInterval = 120

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let now = given?.now ?? context.date
            let latest = given.map { $0.latest } ?? (remote.latest["PC"] ?? remote.latest.values.first)
            let old = latest.map { now.timeIntervalSince($0.at) > Self.stale } ?? true
            VStack(alignment: .leading, spacing: 8) {
                header(latest, now: now)
                if let latest {
                    Group { rows(latest.stats, history: latest.cpu) }
                        .opacity(old ? 0.45 : 1)
                }
            }
        }
    }

    private func header(_ latest: RemoteUsage.Latest?, now: Date) -> some View {
        let peer = given.map { $0.peer } ?? pc.peer
        let online = peer?.online == true
        let heard = latest.map { Self.ago(now.timeIntervalSince($0.at)) }
        return HStack(spacing: 8) {
            Text("PC")
                .notchFont(size: 11, weight: .medium)
                .foregroundStyle(tint.opacity(0.75))
                .frame(width: 54, alignment: .leading)
            Circle()
                .fill(online ? theme.tint(Color(red: 0.4, green: 0.85, blue: 0.5), urgent: true) : Color.white.opacity(0.3))
                .frame(width: 5, height: 5)
            Text(TailnetPC.said(peer, now: now) + (heard.map { " · sent " + $0 } ?? ""))
                .notchFont(size: 10.5, weight: .medium)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            Spacer(minLength: 4)
            // Its screen off, as it next sends (it's the PC's script that does it).
            if latest != nil, online {
                let asked = remote.screensOff.contains("PC")
                Button { remote.turnScreenOff(of: "PC") } label: {
                    if theme == .midnight {
                        Text(asked ? "dimming…" : "screen off")
                            .font(Midnight.italic(12))
                            .foregroundStyle(Midnight.silver.opacity(0.7))
                    } else {
                        Label(asked ? "turning off…" : "screen off", systemImage: "moon.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(asked ? 0.45 : 0.75))
                    }
                }
                .buttonStyle(.plain)
                .disabled(asked)
                .help("turn the PC's screen off (it's done as the PC next sends its stats, within a few seconds while this page is up)")
            }
            if peer != nil, pc.hasRemote {
                Button { pc.openRemote() } label: {
                    if theme == .midnight {
                        Text("open")
                            .font(Midnight.italic(12))
                            .foregroundStyle(Midnight.silver.opacity(0.7))
                    } else {
                        Label("open", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .buttonStyle(.plain)
                .help("open the PC in RustDesk")
            }
        }
        .frame(height: 16)
    }

    @ViewBuilder private func rows(_ stats: RemoteUsage.Stats, history: [Double]) -> some View {
        metric("CPU") {
            Sparkline(values: history).frame(width: 92, height: 16)
            value(stats.cpu.map { "\($0)%" } ?? "–")
        }
        metric("memory") {
            let fraction = stats.memUsed.flatMap { used in stats.memTotal.map { Double(used) / Double(max($0, 1)) } } ?? 0
            Meter(fraction: fraction).frame(width: 92, height: 5)
            value(stats.memUsed.flatMap { used in stats.memTotal.map { String(format: "%.1f / %.0f GB", Double(used) / 1_073_741_824, Double($0) / 1_073_741_824) } } ?? "–")
        }
        if let gpu = stats.gpu {
            metric("GPU") {
                Meter(fraction: Double(gpu.util ?? 0) / 100).frame(width: 92, height: 5)
                value(Self.gpuSaid(gpu))
            }
            .help(gpu.name ?? "the graphics card")
        }
        if let battery = stats.battery {
            metric("battery") {
                Meter(fraction: Double(battery) / 100).frame(width: 92, height: 5)
                value("\(battery)%" + (stats.charging == true ? " · charging" : ""))
            }
        }
    }

    /// "12% · 113°F · 1.2 / 12 GB".
    nonisolated static func gpuSaid(_ gpu: RemoteUsage.Stats.GPU) -> String {
        var parts: [String] = []
        if let util = gpu.util { parts.append("\(util)%") }
        if let temp = gpu.temp { parts.append(Thermals.said(temp)) }
        if let used = gpu.memUsedMB, let total = gpu.memTotalMB { parts.append(String(format: "%.1f / %.0f GB", Double(used) / 1024, Double(total) / 1024)) }
        return parts.isEmpty ? "–" : parts.joined(separator: " · ")
    }

    /// "just now", "40 s ago", "3 min ago", "2 h ago".
    nonisolated static func ago(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<10: return "just now"
        case ..<60: return "\(Int(seconds)) s ago"
        case ..<7200: return "\(Int(seconds / 60)) min ago"
        default: return "\(Int(seconds / 3600)) h ago"
        }
    }

    private func metric<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .notchFont(size: 11, weight: .medium)
                .foregroundStyle(tint.opacity(0.75))
                .frame(width: 54, alignment: .leading)
            content()
        }
        .frame(height: 16)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .notchFont(size: 11, weight: .medium, digits: true)
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
    }
}

/// The Mac's own temperatures, from Apple silicon's sensors as macOS's HID event system has them
/// (read as tools like Stats read them: no privileges, no prompt), every couple of seconds while
/// the page is open: the chip, its dies on average; and the battery.
enum Thermals {
    struct Reading: Equatable {
        var chip: Double?
        var battery: Double?
    }

    /// Of what the sensors say (name, °C): the chip's dies' on average ("PMU tdie3", "PMU2
    /// tdie1"), and the battery's ("gas gauge battery"), each left out if it's past reason (one
    /// says −22° all the time).
    nonisolated static func pick(_ readings: [(name: String, celsius: Double)]) -> Reading {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        let chip = readings.filter { $0.name.contains("tdie") && (10...130).contains($0.celsius) }.map(\.celsius)
        let battery = readings.filter { $0.name.hasPrefix("gas gauge battery") && (0...80).contains($0.celsius) }.map(\.celsius)
        return Reading(chip: mean(chip), battery: mean(battery))
    }

    /// How far along it is from cool (30°) to as hot as a Mac lets itself get (100°), for its meter.
    nonisolated static func fraction(_ celsius: Double) -> Double { min(max((celsius - 30) / 70, 0), 1) }

    /// "122°F", or "50°C", as the Mac's set to say temperatures.
    nonisolated static func said(_ celsius: Double) -> String {
        let formatter = MeasurementFormatter()
        formatter.numberFormatter.maximumFractionDigits = 0
        formatter.unitStyle = .medium
        return formatter.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
    }

    /// The sensors, found once; read each time asked (on the stats' queue only).
    final class Sensors: @unchecked Sendable {
        private var services: [CFTypeRef] = []
        /// Kept, for its services to go on answering.
        private var client: CFTypeRef?

        init() {
            guard let client = hidClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return }
            self.client = client
            // Apple's own vendor page, and its temperature sensors.
            _ = hidClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
            services = (hidClientCopyServices(client)?.takeRetainedValue() as? [CFTypeRef]) ?? []
        }

        func read() -> [(name: String, celsius: Double)] {
            services.compactMap { service in
                guard let name = hidServiceCopyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                      let event = hidServiceCopyEvent(service, Thermals.temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
                return (name, hidEventGetFloatValue(event, Int32(Thermals.temperatureEvent << 16)))
            }
        }
    }

    /// kIOHIDEventTypeTemperature, and its value's field is it shifted up 16.
    static let temperatureEvent: Int64 = 15
}

// IOKit's HID event system: exported, though not in its public headers.
@_silgen_name("IOHIDEventSystemClientCreate")
private func hidClientCreate(_ allocator: CFAllocator?) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func hidClientSetMatching(_ client: CFTypeRef, _ matching: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func hidClientCopyServices(_ client: CFTypeRef) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty")
private func hidServiceCopyProperty(_ service: CFTypeRef, _ key: CFString) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func hidServiceCopyEvent(_ service: CFTypeRef, _ type: Int64, _ options: Int32, _ timestamp: Int64) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventGetFloatValue")
private func hidEventGetFloatValue(_ event: CFTypeRef, _ field: Int32) -> Double

private struct Meter: View {
    @Environment(\.notchTheme) private var theme
    /// The page's pink as this look shows it.
    private var tint: Color { theme.tint(ActivityPage.tint) }
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(tint.opacity(fraction > 0.85 ? 1 : 0.85))
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
    }
}

private struct Sparkline: View {
    @Environment(\.notchTheme) private var theme
    /// The page's pink as this look shows it.
    private var tint: Color { theme.tint(ActivityPage.tint) }
    let values: [Double]

    var body: some View {
        Canvas { canvas, size in
            guard values.count > 1 else { return }
            var line = Path()
            var last = CGPoint.zero
            for (index, value) in values.enumerated() {
                last = CGPoint(x: size.width * CGFloat(index) / CGFloat(29),
                               y: size.height * (1 - CGFloat(min(max(value, 0), 1))))
                if index == 0 { line.move(to: last) } else { line.addLine(to: last) }
            }
            // A soft green fill under the line.
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            canvas.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.35), tint.opacity(0)]),
                                                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            canvas.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .background(RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.08)))
    }
}

/// Claude's page, first of the stats: Claude Code's tokens (both accounts', see `ClaudeAccount`),
/// and each account's 5-hour window.
struct UsagePage: View {
    @ObservedObject var usage = TokenUsage.shared

    var body: some View {
        ClaudeUsageRows(totals: usage.totals)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .onAppear { usage.start() }
            .onDisappear { usage.stop() }
    }
}

/// GitHub's page: your commits and its grid (see `GitHubSection`). Claude's tokens are read
/// alongside, as it's from the folders Claude Code's worked in that the commits' repositories come.
struct GitHubPage: View {
    var body: some View {
        GitHubSection(leading: 0)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .onAppear {
                TokenUsage.shared.start()
                CommitTimeline.shared.start()
            }
            .onDisappear {
                TokenUsage.shared.stop()
                CommitTimeline.shared.stop()
            }
    }
}

/// The PC's page: whether it's up, open it in RustDesk, and its stats (see `PCSection`); it's told
/// to send them more often while this is up.
struct PCPage: View {
    var body: some View {
        PCSection()
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .onAppear {
                RemoteUsage.shared.isWatched = true
                TailnetPC.shared.watch(true)
            }
            .onDisappear {
                RemoteUsage.shared.isWatched = false
                TailnetPC.shared.watch(false)
            }
    }
}

/// Claude's part of the usage page: the graph of both accounts' tokens (see `ClaudeGraph`), and
/// each account's 5-hour window under it.
struct ClaudeUsageRows: View {
    let totals: TokenUsage.Totals?
    @ObservedObject private var limit = ClaudeLimit.shared
    @ObservedObject private var usage = TokenUsage.shared
    @ObservedObject private var features = Features.shared
    @AppStorage(ClaudeGraph.onlyKey) private var only = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ClaudeGraph(totals: totals, accounts: limit.accounts)
            if features.isOn(.claudeLimit) {
                // One for each of your accounts, each in its own color, named if there's more than one.
                let several = limit.accounts.count > 1
                ForEach(Array(limit.accounts.enumerated()), id: \.element.id) { index, account in
                    ClaudeWindowRow(reading: limit.readings[account.id], account: several ? account : nil, mark: index)
                }
                MorningRow()
                    // Its times' list drops down over what's under it.
                    .zIndex(1)
            }
            // The year, a day to a square.
            TokenGrid(history: limit.accounts.firstIndex { $0.name == only }.map { Self.history(usage.history, of: limit.accounts, at: $0) } ?? usage.history,
                      accounts: limit.accounts)
        }
        .onAppear {
            limit.watch(true)
            limit.nudge()
        }
        .onDisappear { limit.watch(false) }
    }

    /// Each day's of the account at `index` alone (by its name; one no account has goes with the
    /// first's, as on the graph).
    static func history(_ history: [String: [String: Int]], of accounts: [ClaudeAccount], at index: Int) -> [String: [String: Int]] {
        let names = Set(accounts.map(\.name)), name = accounts[index].name
        return history.mapValues { $0.filter { $0.key == name || (index == 0 && !names.contains($0.key)) } }.filter { !$0.value.isEmpty }
    }

    /// "$0.42", "$12.40", "$318", "$1.2k"; under a cent, "<$0.01".
    static func dollars(_ amount: Double) -> String {
        switch amount {
        case ..<0.005: return amount > 0 ? "<$0.01" : "$0"
        case ..<99.995: return String(format: "$%.2f", amount)
        case ..<999.5: return String(format: "$%.0f", amount)
        default: return String(format: "$%.1fk", amount / 1000)
        }
    }
}

/// Under the 5-hour windows: when each account's is started early each morning (see
/// `MorningStart`), ☀ to turn it on or off, ‹ › to move it a quarter hour, each in its account's
/// color; with two, ⇄ keeps them two and a half hours apart, as in the settings. Pointed at, an
/// account's drops down the times its later windows start, each as the last ends, till 2 AM.
struct MorningRow: View {
    @ObservedObject private var school = MorningStart.shared
    @ObservedObject private var other = MorningStart.personal ?? MorningStart.shared
    @ObservedObject private var features = Features.shared
    @Environment(\.notchTheme) private var theme
    /// The account whose times are dropped down (pointed at), if any.
    @StateObject private var pointedAt = LocalState<String?>(nil)

    var body: some View {
        let starts = MorningStart.all
        HStack(spacing: 8) {
            Text("starts")
                .notchFont(size: 11, weight: .medium)
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 54, alignment: .leading)
            ForEach(Array(starts.enumerated()), id: \.element.account.id) { index, start in
                control(start, mark: index)
            }
            if starts.count > 1 {
                Button {
                    school.objectWillChange.send()
                    if MorningStart.inStep { MorningStart.inStep = false } else { MorningStart.keepApart() }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .notchSymbol(size: 9, weight: .semibold)
                        .foregroundStyle(.white.opacity(MorningStart.inStep ? 0.85 : 0.3))
                        .frame(width: 18, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(MorningStart.inStep ? "kept 2½ hours apart: moving one moves the other (click to move them on their own)"
                      : "moved on their own (click to keep them 2½ hours apart)")
                Button(action: MorningStart.switchOrder) {
                    Image(systemName: "arrow.up.arrow.down")
                        .notchSymbol(size: 9, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 18, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help((MorningStart.personalFirst ? "personal's first, school's after" : "school's first, personal's after")
                      + ": click to swap them, \(MorningStart.personalFirst ? "school" : "personal") first")
            }
            Spacer(minLength: 0)
        }
        .frame(height: 16)
    }

    private func control(_ start: MorningStart, mark: Int) -> some View {
        let on = features.isOn(start.morningFeature)
        let color = ClaudeWindowRow.color(mark, theme: theme)
        return HStack(spacing: 3) {
            Button { Features.shared.toggle(start.morningFeature) } label: {
                Image(systemName: on ? "sun.max.fill" : "sun.max")
                    .notchSymbol(size: 10, weight: .semibold)
                    .foregroundStyle(on ? color : .white.opacity(0.35))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help((on ? "started early each morning at \(start.time)" : "not started early") + " (\(start.account.name)); click to turn it \(on ? "off" : "on")")
            step("chevron.left") { start.move(by: -1) }
            Text(start.time)
                .notchFont(size: 11, weight: .medium, digits: true)
                .foregroundStyle(.white.opacity(on ? 0.85 : 0.4))
                .lineLimit(1)
                .fixedSize()
            step("chevron.right") { start.move(by: 1) }
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { pointedAt.value = start.account.id } else if pointedAt.value == start.account.id { pointedAt.value = nil }
        }
        .overlay(alignment: .topLeading) {
            // (None after a start too late in the night: nothing drops down.)
            if pointedAt.value == start.account.id, !MorningStart.laterTimes(from: start.minutes).isEmpty {
                later(start, color: color)
                    .offset(x: 14, y: 19)
                    .transition(.opacity.combined(with: .offset(y: -3)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.15), value: pointedAt.value)
    }

    /// The times an account's later windows start, one as each ends, from its morning start.
    private func later(_ start: MorningStart, color: Color) -> some View {
        LaterStarts(times: MorningStart.laterTimes(from: start.minutes), color: color, chained: features.isOn(start.chainFeature))
    }

    private func step(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .notchSymbol(size: 8, weight: .bold)
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 12, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// An account's later 5-hour windows' start times, one as each ends, dropped down under its
/// morning start (see `MorningRow`), just the times: with ↻ off, dimmed, as they'd be.
struct LaterStarts: View {
    let times: [String]
    let color: Color
    let chained: Bool
    @Environment(\.notchTheme) private var theme

    var body: some View {
        let midnight = theme == .midnight
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(times, id: \.self) { time in
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .notchSymbol(size: 8, weight: .bold)
                        .foregroundStyle(chained ? color : .white.opacity(0.3))
                    Text(time)
                        .notchFont(size: 11, weight: .medium, digits: true)
                        .foregroundStyle(.white.opacity(chained ? 0.85 : 0.45))
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: midnight ? 6 : 8, style: .continuous)
            .fill(midnight ? Midnight.ink.opacity(0.96) : Color(white: 0.11).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: midnight ? 6 : 8, style: .continuous)
            .strokeBorder(midnight ? Midnight.silver.opacity(0.4) : Color.white.opacity(0.14), lineWidth: midnight ? 0.6 : 0.75))
        .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
    }
}

/// Claude Code's tokens over the past year, a day to a square as GitHub's grid has your
/// contributions (a week to a column, Sunday at the top, the months over them): brighter the more,
/// in the accounts' colors mixed as each day's were shared (school's cardinal, personal's blue,
/// the PC's in its account's). From the days kept (see `TokenUsage.history`): a month at first,
/// filling out from then on. Point at a day for its tokens and date. In Oyl's look rounded
/// squares, today ringed; in Midnight Oyl's, dots that swell with the day, today circled.
struct TokenGrid: View {
    let history: [String: [String: Int]]
    let accounts: [ClaudeAccount]
    var now = Date()
    @StateObject private var pointed = LocalState<GitHubContributions.Day?>(nil)
    @Environment(\.notchTheme) private var theme

    /// The past year's weeks, a day each, as GitHub's grid's are: its tokens, and how busy it was
    /// (0 none, then 1 to 4 by quarters of the days that had any).
    nonisolated static func weeks(of history: [String: [String: Int]], now: Date, calendar: Calendar = .current) -> [[GitHubContributions.Day]] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today) - 1
        guard let first = calendar.date(byAdding: .day, value: -weekday - 52 * 7, to: today) else { return [] }
        let totals = (0..<(53 * 7)).compactMap { offset -> (String, Int, Int)? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: first), day <= today else { return nil }
            let date = formatter.string(from: day)
            return (date, offset, history[date]?.values.reduce(0, +) ?? 0)
        }
        let busy = totals.map(\.2).filter { $0 > 0 }.sorted()
        func level(_ count: Int) -> Int {
            guard count > 0, !busy.isEmpty else { return 0 }
            let place = Double(busy.firstIndex { $0 >= count } ?? busy.count - 1) / Double(max(busy.count - 1, 1))
            return min(1 + Int(place * 4), 4)
        }
        var weeks: [[GitHubContributions.Day]] = Array(repeating: [], count: 53)
        for (date, offset, count) in totals {
            weeks[offset / 7].append(GitHubContributions.Day(date: date, weekday: offset % 7, count: count, level: level(count)))
        }
        return weeks.filter { !$0.isEmpty }
    }

    /// A day's color: the accounts' mixed as its tokens were.
    private func color(of date: String) -> Color {
        guard let shares = history[date], case let total = shares.values.reduce(0, +), total > 0 else { return .white }
        var red = 0.0, green = 0.0, blue = 0.0
        for (name, tokens) in shares {
            let mark = accounts.firstIndex { $0.name == name } ?? 0
            let rgb = NSColor(ClaudeWindowRow.color(mark, theme: theme)).usingColorSpace(.sRGB) ?? .white
            let weight = Double(tokens) / Double(total)
            red += Double(rgb.redComponent) * weight
            green += Double(rgb.greenComponent) * weight
            blue += Double(rgb.blueComponent) * weight
        }
        return Color(red: red, green: green, blue: blue)
    }

    var body: some View {
        let weeks = Self.weeks(of: history, now: now)
        let today = weeks.last?.last?.date
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Spacer(minLength: 0)
                let day = pointed.value
                Text(ActivityPage.tokens(day?.count ?? weeks.joined().reduce(0) { $0 + $1.count }))
                    .notchFont(size: 11, weight: .medium, digits: true)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                Text(day.map { $0.date == today ? "today" : "on " + GitHubContributions.said($0.date) } ?? "past year")
                    .notchFont(size: 9.5, weight: .medium)
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }
            .padding(.bottom, 2)
            .frame(width: 54, alignment: .leading)
            GeometryReader { geometry in
                let layout = ContributionLayout(size: geometry.size, weeks: weeks.count)
                let colors = Dictionary(weeks.joined().filter { $0.count > 0 }.map { ($0.date, color(of: $0.date)) }, uniquingKeysWith: { first, _ in first })
                ZStack(alignment: .topLeading) {
                    ForEach(GitHubContributions.months(weeks), id: \.week) { mark in
                        Text(mark.name)
                            .notchFont(size: 8, weight: .medium, role: .label)
                            .foregroundStyle(.white.opacity(theme == .midnight ? 0.45 : 0.38))
                            .fixedSize()
                            .offset(x: layout.rect(week: mark.week, weekday: 0).minX, y: -1)
                    }
                    Canvas { context, _ in
                        let midnight = theme == .midnight
                        for (index, week) in weeks.enumerated() {
                            for day in week {
                                let square = layout.rect(week: index, weekday: day.weekday)
                                let tint = colors[day.date] ?? .white
                                let strength = [0.08, 0.35, 0.55, 0.78, 1][min(day.level, 4)]
                                if midnight {
                                    let reach = square.width / 2 * (day.level == 0 ? 0.3 : 0.45 + 0.15 * Double(day.level))
                                    let dot = Path(ellipseIn: CGRect(x: square.midX - reach, y: square.midY - reach, width: 2 * reach, height: 2 * reach))
                                    context.fill(dot, with: .color(day.level == 0 ? Color.white.opacity(0.12) : tint.opacity(strength)))
                                } else {
                                    let shape = Path(roundedRect: square, cornerRadius: square.width * 0.24)
                                    context.fill(shape, with: .color(day.level == 0 ? Color.white.opacity(0.08) : tint.opacity(strength)))
                                }
                                if day.date == pointed.value?.date || day.date == today {
                                    let ring = square.insetBy(dx: -0.6, dy: -0.6)
                                    let edge = midnight ? Path(ellipseIn: ring) : Path(roundedRect: ring, cornerRadius: ring.width * 0.24)
                                    context.stroke(edge, with: .color(.white.opacity(day.date == today && day.date != pointed.value?.date ? 0.6 : 1)), lineWidth: 0.8)
                                }
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): pointed.value = layout.day(at: point, in: weeks)
                    case .ended: pointed.value = nil
                    }
                }
            }
        }
        .frame(height: Layout.githubHeight)
        .help("Claude Code's tokens each day, both accounts' in their colors (the PC's in its account's): kept from when Oyl first read them, so it fills out over the year")
    }
}

/// How much of Claude's graph shows at once: 24 hours, hour by hour, or a week's or 30 days' days.
/// It pages back a span at a time, as far as Claude Code keeps chats (a month, to begin with):
/// page 0 is the latest, ending now.
enum ClaudeSpan: String, CaseIterable {
    // ("today" as it's remembered, from when it was the day so far.)
    case today, week, month

    /// What its switch says.
    var said: String {
        switch self {
        case .today: return "24 hours"
        case .week, .month: return rawValue
        }
    }

    /// How many bars.
    var count: Int {
        switch self {
        case .today: return 24
        case .week: return 7
        case .month: return TokenUsage.days
        }
    }

    /// How many pages back there are: as many as the hours or days kept fill (the last partly).
    var pages: Int {
        let kept = self == .today ? TokenUsage.hours : TokenUsage.days
        return (kept + count - 1) / count
    }

    /// Page `page`'s share of `all` (oldest first, now last): `count` of them, ending `page`
    /// spans back; any from before what's kept, none.
    func slice<Value: AdditiveArithmetic>(_ all: [Value], page: Int) -> [Value] {
        let end = all.count - page * count
        return (end - count..<end).map { all.indices.contains($0) ? all[$0] : .zero }
    }

    /// One account's bars on `page`: its tokens, or what they'd cost.
    func values(_ series: TokenUsage.Series, spent: Bool, page: Int = 0) -> [Double] {
        switch self {
        case .today: return slice(spent ? series.hoursSpend : series.hours.map(Double.init), page: page)
        case .week, .month: return slice(spent ? series.dailySpend : series.daily.map(Double.init), page: page)
        }
    }

    /// One account's in slot `slot` of `page`: tokens, output and what they'd cost.
    func at(_ slot: Int, _ series: TokenUsage.Series, page: Int = 0) -> (tokens: Int, output: Int, spent: Double) {
        func one<Value: AdditiveArithmetic>(_ all: [Value]) -> Value {
            let some = slice(all, page: page)
            return some.indices.contains(slot) ? some[slot] : .zero
        }
        return self == .today ? (one(series.hours), one(series.hoursOutput), one(series.hoursSpend))
            : (one(series.daily), one(series.dailyOutput), one(series.dailySpend))
    }

    /// When slot `slot` of `page` is: "Dec 7, 3 PM"; "wed, dec 3".
    func when(_ slot: Int, now: Date, page: Int, calendar: Calendar = .current) -> String {
        let first = start(now: now, page: page, calendar: calendar)
        let formatter = DateFormatter()
        if self == .today {
            formatter.setLocalizedDateFormatFromTemplate("MMMdj")
            return formatter.string(from: first.addingTimeInterval(3600 * Double(slot))).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: calendar.date(byAdding: .day, value: slot, to: first) ?? first).lowercased()
    }

    /// One account's tokens used without you, slot by slot, on `page`.
    func withoutYou(_ series: TokenUsage.Series, page: Int = 0) -> [Int] {
        slice(self == .today ? series.hoursWithoutYou : series.dailyWithoutYou, page: page)
    }

    /// One account's on `page`, in all: tokens, output and what they'd cost.
    func sums(_ series: TokenUsage.Series, page: Int = 0) -> (tokens: Int, output: Int, spent: Double) {
        switch self {
        case .today:
            return (slice(series.hours, page: page).reduce(0, +), slice(series.hoursOutput, page: page).reduce(0, +),
                    slice(series.hoursSpend, page: page).reduce(0, +))
        case .week, .month:
            return (slice(series.daily, page: page).reduce(0, +), slice(series.dailyOutput, page: page).reduce(0, +),
                    slice(series.dailySpend, page: page).reduce(0, +))
        }
    }

    /// The tallest slot of all the accounts' together, on any page: one height for every page, so
    /// one goes against another.
    func peak(_ series: [TokenUsage.Series], spent: Bool) -> Double {
        let all = series.map { one -> [Double] in
            switch self {
            case .today: return spent ? one.hoursSpend : one.hours.map(Double.init)
            case .week, .month: return spent ? one.dailySpend : one.daily.map(Double.init)
            }
        }
        let slots = all.map(\.count).max() ?? 0
        return (0..<slots).map { slot in all.reduce(0) { $0 + ($1.indices.contains(slot) ? $1[slot] : 0) } }.max() ?? 0
    }

    /// When page `page`'s first slot begins (an hour's, or a day's start).
    func start(now: Date, page: Int, calendar: Calendar = .current) -> Date {
        switch self {
        case .today:
            let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
            return hour.addingTimeInterval(-3600 * Double(count - 1 + page * count))
        case .week, .month:
            let today = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -(count - 1 + page * count), to: today) ?? today
        }
    }

    /// The times under page `page`'s bars, each over an even share of them, from its own start:
    /// "5 PM", "11 PM"…; "mon"… ("today" last, on the latest); "Oct 28"… (five days to each).
    func times(now: Date, page: Int = 0, calendar: Calendar = .current) -> [String] {
        let formatter = DateFormatter()
        let first = start(now: now, page: page, calendar: calendar)
        switch self {
        case .today:
            formatter.setLocalizedDateFormatFromTemplate("j")
            return stride(from: 0, to: count, by: 6).map { formatter.string(from: first.addingTimeInterval(3600 * Double($0))) }
        case .week:
            formatter.setLocalizedDateFormatFromTemplate("EEE")
            return (0..<count).map { day in
                page == 0 && day == count - 1 ? "today" : formatter.string(from: calendar.date(byAdding: .day, value: day, to: first) ?? first).lowercased()
            }
        case .month:
            formatter.setLocalizedDateFormatFromTemplate("MMMd")
            return stride(from: 0, to: count, by: 5).map { formatter.string(from: calendar.date(byAdding: .day, value: $0, to: first) ?? first) }
        }
    }

    /// What page `page` spans, past the latest: "Nov 24, 5 PM – Nov 25, 4 PM"; "Oct 29 – Nov 4".
    func range(now: Date, page: Int, calendar: Calendar = .current) -> String? {
        guard page > 0 else { return nil }
        let first = start(now: now, page: page, calendar: calendar)
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = self == .today ? .short : .none
        formatter.dateTemplate = self == .today ? "MMMdj" : "MMMd"
        let last = self == .today ? first.addingTimeInterval(3600 * Double(count - 1))
            : calendar.date(byAdding: .day, value: count - 1, to: first) ?? first
        return formatter.string(from: first, to: last).replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

/// Which of Claude's graph's pages is up, and turning to another: a page a swipe, however far the
/// fingers go (and none for the glide after), fingers right going back in time, as the bars
/// would be pulled along.
struct GraphPaging: Equatable {
    var page = 0
    private var travelled: CGFloat = 0
    private var turned = false

    /// How far across the fingers go before it turns.
    static let reach: CGFloat = 30

    mutating func scrolled(_ input: ScrollInput, pages: Int) {
        if input.began || !input.phased {
            travelled = 0
            turned = false
        }
        let across = input.fingerDelta.width
        if !input.isMomentum, abs(across) > abs(input.fingerDelta.height) {
            travelled += across
            if !turned, abs(travelled) >= (input.phased ? Self.reach : 1) {
                turn(by: travelled > 0 ? 1 : -1, pages: pages)
                turned = true
            }
        }
        if input.ended {
            travelled = 0
            turned = false
        }
    }

    /// Back (`by` 1) or on (−1), as far as there are pages.
    mutating func turn(by step: Int, pages: Int) {
        page = min(max(page + step, 0), max(pages - 1, 0))
    }
}

/// Claude Code's tokens, or what they'd have cost at Anthropic's API prices (see `ClaudePrice`),
/// big: a bar a slot (an hour, or a day), each account's stacked on the others in its own color
/// (school in Stanford's cardinal, personal in blue, see `ClaudeWindowRow.color`), the slot it is
/// now brighter, all of it to one height across its pages (see `ClaudeSpan.peak`). Over it,
/// switches for tokens or what's spent and for how much shows (24 hours, a week, a month). Point
/// at a bar for its own: when it was over it, and each account's line under it is that bar's. Swipe
/// across it with two fingers (or click ‹ ›, there while the pointer's on it) to go back a span
/// at a time, the span then said at its top right. Under it, the times, then a line for each
/// account: its tokens, output and what they'd cost, on the page that's up. The share of a bar
/// Claude used without you (a run with no one at it, or one going on long after your last prompt:
/// an agent working overnight) is outlined in purple, at its top; another computer's share (the
/// PC's, on whichever account it's on) is boxed in dark green. Click an account's
/// line to see only its (the year's grid too), and again for every account's.
struct ClaudeGraph: View {
    let totals: TokenUsage.Totals?
    let accounts: [ClaudeAccount]
    var now = Date()
    /// The page to begin on, and whether it's swiped (for pictures, which can't hold what reads
    /// the swipes).
    var startingPage = 0
    var swipes = true
    /// A bar pointed at to begin with (for pictures).
    var pointedAt: Int? = nil
    @AppStorage("usage.claudeSpan") private var spanName = ClaudeSpan.today.rawValue
    @AppStorage("usage.claudeSpent") private var spent = false
    @AppStorage(Self.onlyKey) private var only = ""
    /// The account picked to see alone, by its name ("" for all: Claude Code's own's id is "").
    static let onlyKey = "usage.claudeOnly"
    @StateObject private var paging = LocalState(GraphPaging())
    @StateObject private var pointing = LocalState(false)
    /// The bar pointed at, by its place.
    @StateObject private var hovered = LocalState<Int?>(nil)
    @Environment(\.notchTheme) private var theme

    static let barsHeight: CGFloat = 84
    /// How tall it stands with `accounts` accounts' lines.
    static func height(accounts: Int) -> CGFloat { 16 + 6 + barsHeight + 3 + 12 + 6 + CGFloat(max(accounts, 1)) * 18 }

    var body: some View {
        let span = ClaudeSpan(rawValue: spanName) ?? .today
        let page = max(paging.value.page, startingPage)
        let midnight = theme == .midnight
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Claude")
                    .notchFont(size: 11, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 4)
                UsageSwitch(options: ["tokens", "spent"], picked: spent ? 1 : 0) { spent = $0 == 1 }
                    .help("tokens (input, output and cache writes), or what they'd cost at Anthropic's API prices (a subscription doesn't charge by the token)")
                UsageSwitch(options: ClaudeSpan.allCases.map(\.said), picked: ClaudeSpan.allCases.firstIndex(of: span) ?? 0) {
                    spanName = ClaudeSpan.allCases[$0].rawValue
                    // A new span begins at the latest.
                    paging.value = GraphPaging()
                }
            }
            .frame(height: 16)
            Spacer().frame(height: 6)
            GeometryReader { geometry in
                bars(span, page: page, midnight: midnight)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            let (sums, peak) = stack(span, page: page)
                            hovered.value = Self.touched(point, in: geometry.size, sums: sums, peak: peak)
                        case .ended: hovered.value = nil
                        }
                    }
            }
                .frame(height: Self.barsHeight)
                .overlay { turners(span, page: page) }
                .background { if swipes { ScrollReader { input in paging.value.scrolled(input, pages: span.pages) } } }
                .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { pointing.value = inside } }
                .animation(midnight ? .easeInOut(duration: 0.35) : .easeOut(duration: 0.18), value: page)
            Spacer().frame(height: 3)
            HStack(spacing: 0) {
                ForEach(Array(span.times(now: now, page: page).enumerated()), id: \.offset) { _, time in
                    Text(time)
                        .notchFont(size: 9, weight: .medium, digits: true)
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 12)
            Spacer().frame(height: 6)
            ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                let alone = only == account.name
                Button { only = alone ? "" : account.name } label: {
                    legend(account, mark: index, span: span, page: page)
                        .frame(height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(accounts.count < 2)
                .opacity(shown.contains { $0.account.name == account.name } ? 1 : 0.35)
                .help(alone ? "showing only \(account.name)'s: click for every account's" : "click to see only \(account.name)'s")
            }
        }
    }

    /// The accounts on the graph, each with its place (its color): only the one picked, or all.
    private var shown: [(mark: Int, account: ClaudeAccount)] {
        let all = accounts.enumerated().map { (mark: $0.offset, account: $0.element) }
        let picked = all.filter { $0.account.name == only }
        return picked.isEmpty ? all : picked
    }

    private func series(_ account: ClaudeAccount) -> TokenUsage.Series {
        totals?.accounts[account.id] ?? TokenUsage.Series()
    }

    /// Other computers' on `account` (by its name; any whose account isn't here, on the first's).
    private func remote(_ account: ClaudeAccount, mark: Int) -> [TokenUsage.RemoteShare] {
        let names = Set(accounts.map(\.name))
        return (totals?.remote ?? []).filter { $0.account == account.name || (mark == 0 && !names.contains($0.account)) }
    }

    /// What's stacked in each slot, bottom up: each account's own, then its other computers' (`striped`: boxed in green).
    private func segments(_ span: ClaudeSpan, page: Int) -> [(values: [Double], mark: Int, striped: Bool)] {
        shown.flatMap { mark, account in
            [(span.values(series(account), spent: spent, page: page), mark, false)]
                + remote(account, mark: mark).map { (span.values($0.series, spent: spent, page: page), mark, true) }
        }
    }

    @ViewBuilder private func bars(_ span: ClaudeSpan, page: Int, midnight: Bool) -> some View {
        let segments = self.segments(span, page: page)
        let columns = segments.map(\.values)
        let colors = segments.map { ClaudeWindowRow.color($0.mark, theme: theme) }
        let stripes = segments.map(\.striped)
        let count = span.count
        let (sums, peak) = stack(span, page: page)
        // The slot it is now: the latest page's last; and the one pointed at.
        let current = page == 0 ? count - 1 : -1
        let pointed = self.pointed(span)
        // Of each slot's tokens, the share used without you (another computer's go as yours).
        let tokens = shown.flatMap { mark, account in
            [span.values(series(account), spent: false, page: page)] + remote(account, mark: mark).map { span.values($0.series, spent: false, page: page) }
        }
        let away = shown.map { span.withoutYou(series($0.account), page: page) }
        let awayBySlot = (0..<count).map { slot in away.reduce(0) { $0 + ($1.indices.contains(slot) ? $1[slot] : 0) } }
        let awayTotal = awayBySlot.reduce(0, +)
        let awayShare = (0..<count).map { slot -> Double in
            let all = tokens.reduce(0) { $0 + ($1.indices.contains(slot) ? $1[slot] : 0) }
            return all > 0 ? min(Double(awayBySlot[slot]) / all, 1) : 0
        }
        let purple = Self.withoutYouColor(theme), green = Self.otherComputerColor(theme)
        ZStack(alignment: .topLeading) {
            Canvas { canvas, size in
                let slot = size.width / CGFloat(count)
                let gap = min(slot * 0.25, 3)
                for index in 0..<count {
                    let x = CGFloat(index) * slot + gap / 2, width = slot - gap
                    guard peak > 0, sums[index] > 0 else {
                        canvas.fill(Path(CGRect(x: x, y: size.height - 1, width: width, height: 1)), with: .color(.white.opacity(0.15)))
                        continue
                    }
                    var bottom = size.height
                    for (account, column) in columns.enumerated() where column.indices.contains(index) && column[index] > 0 {
                        let height = max(size.height * CGFloat(column[index] / peak), 1.5)
                        let bar = CGRect(x: x, y: bottom - height, width: width, height: height)
                        // Pointing at one, it alone's bright.
                        let bright = pointed.map { index == $0 } ?? (index == current)
                        let shade = colors[account].opacity(bright ? 1 : pointed != nil ? 0.45 : midnight ? 0.7 : 0.8)
                        let shape = Path(roundedRect: bar, cornerRadius: min(1.5, width / 2))
                        canvas.fill(shape, with: .color(shade))
                        if stripes[account] {
                            // Another computer's, in its account's color: boxed in dark green.
                            let box = bar.insetBy(dx: 0.6, dy: 0.6)
                            canvas.stroke(Path(roundedRect: box, cornerRadius: min(1.5, width / 2)), with: .color(green), lineWidth: 1.2)
                        }
                        bottom -= height
                    }
                    // Its share used without you, outlined over the top of it.
                    let outline = (size.height - bottom) * CGFloat(awayShare[index])
                    if outline >= 2 {
                        // (Inside a green box at the top, not over it.)
                        let box = CGRect(x: x, y: bottom, width: width, height: outline).insetBy(dx: 1.8, dy: 1.8)
                        canvas.stroke(Path(roundedRect: box, cornerRadius: min(1.5, width / 2)), with: .color(purple), lineWidth: 1.2)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(midnight ? 0.03 : 0.05)))
            if totals == nil {
                Text("reading Claude Code's chats…")
                    .notchFont(size: 11, weight: .medium)
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if peak > 0 {
                // All of what's showing, every account's together (as the lines under it add up to);
                // not the tallest bar, which it was, and which read as a total that was wrong.
                let total = sums.reduce(0, +)
                let alone = shown.count == 1 && accounts.count > 1 ? shown[0].account.name : nil
                let slot = pointed.map { (when: span.when($0, now: now, page: page), all: sums[$0], away: awayBySlot[$0]) }
                if let slot {
                    // The bar pointed at: when, all of it, and what of it was without you.
                    HStack(spacing: 0) {
                        Text(slot.when + " · " + (spent ? ClaudeUsageRows.dollars(slot.all) : ActivityPage.tokens(Int(slot.all.rounded()))))
                            .foregroundStyle(.white.opacity(0.85))
                        if slot.away > 0 {
                            Text(" · \(ActivityPage.tokens(slot.away)) without you").foregroundStyle(purple)
                        }
                    }
                    .notchFont(size: 9, weight: .medium, digits: true)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(midnight ? 0.55 : 0.7)))
                    .padding(.leading, 2)
                    .padding(.top, 1)
                } else {
                HStack(spacing: 0) {
                    Text((spent ? ClaudeUsageRows.dollars(total) : ActivityPage.tokens(Int(total.rounded()))) + " " + (alone ?? "total"))
                        .foregroundStyle(.white.opacity(0.5))
                        .help("every account's together, over the bars showing (each one's is on its line under the graph)")
                    if awayTotal > 0 {
                        Text(" · \(ActivityPage.tokens(awayTotal)) without you")
                            .foregroundStyle(purple.opacity(0.9))
                            .help("tokens Claude used without you, outlined in purple on the bars: in a run no one was at (claude -p, scheduled, Oyl's morning prompts), or over 30 minutes after your last prompt in its chat")
                    }
                }
                .notchFont(size: 9, weight: .medium, digits: true)
                .padding(.leading, 4)
                .padding(.top, 2)
                }
            }
            // Gone back: which span it is.
            if let range = span.range(now: now, page: page) {
                Text(range)
                    .notchFont(size: 9.5, weight: .medium, digits: true)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.trailing, 5)
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    /// Each slot's bar, all its accounts' together, and the tallest slot of any page (its scale).
    private func stack(_ span: ClaudeSpan, page: Int) -> (sums: [Double], peak: Double) {
        let columns = segments(span, page: page).map(\.values)
        let sums = (0..<span.count).map { slot in columns.reduce(0) { $0 + ($1.indices.contains(slot) ? $1[slot] : 0) } }
        let peak = span.peak(shown.map { series($0.account) } + shown.flatMap { remote($0.account, mark: $0.mark) }.map(\.series), spent: spent)
        return (sums, peak)
    }

    /// The bar under `point` (in bars `size`), only if it's on the bar itself: not the empty space
    /// over a short one, nor the gap between two. One only just there is a few points tall to point at.
    static func touched(_ point: CGPoint, in size: CGSize, sums: [Double], peak: Double) -> Int? {
        let slot = size.width / CGFloat(max(sums.count, 1))
        let index = Int(point.x / max(slot, 1))
        guard sums.indices.contains(index), peak > 0, sums[index] > 0 else { return nil }
        let gap = min(slot * 0.25, 3), across = point.x - CGFloat(index) * slot
        guard across >= gap / 2, across <= slot - gap / 2 else { return nil }
        let tall = max(size.height * CGFloat(sums[index] / peak), 4)
        return point.y >= size.height - tall ? index : nil
    }

    /// The bar pointed at, if it's one of `span`'s.
    private func pointed(_ span: ClaudeSpan) -> Int? {
        (hovered.value ?? pointedAt).flatMap { $0 < span.count ? $0 : nil }
    }

    /// The box round another computer's share: a dark green, paled in Midnight's look.
    static func otherComputerColor(_ theme: NotchTheme) -> Color {
        let green = Color(red: 0.13, green: 0.55, blue: 0.29)
        return theme == .midnight ? Midnight.pale(green, keep: 0.7) : green
    }

    /// The outline of what Claude used without you: purple, paled in Midnight's look.
    static func withoutYouColor(_ theme: NotchTheme) -> Color {
        let purple = Color(red: 0.69, green: 0.47, blue: 1)
        return theme == .midnight ? Midnight.pale(purple, keep: 0.6) : purple
    }

    /// ‹ back a span and › on one, at the graph's sides while the pointer's on it (each only
    /// where there's a page to go to).
    private func turners(_ span: ClaudeSpan, page: Int) -> some View {
        HStack {
            turner("chevron.left", "back \(span.said)", shown: page < span.pages - 1) { paging.value.turn(by: 1, pages: span.pages) }
            Spacer()
            turner("chevron.right", "on \(span.said)", shown: page > 0) { paging.value.turn(by: -1, pages: span.pages) }
        }
        .opacity(pointing.value ? 1 : 0)
    }

    private func turner(_ symbol: String, _ help: String, shown: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 20, height: 28)
                .background(Capsule().fill(theme == .midnight ? Midnight.ink.opacity(0.75) : Color.black.opacity(0.6)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
    }

    private func legend(_ account: ClaudeAccount, mark: Int, span: ClaudeSpan, page: Int) -> some View {
        // The bar pointed at's, or the page's.
        let pointed = self.pointed(span)
        func sums(_ series: TokenUsage.Series) -> (tokens: Int, output: Int, spent: Double) {
            pointed.map { span.at($0, series, page: page) } ?? span.sums(series, page: page)
        }
        let own = sums(series(account))
        let others = remote(account, mark: mark).map { ($0.device, sums($0.series)) }
        // This Mac's and the others' together, and each other's said after.
        let sums = others.reduce(own) { ($0.tokens + $1.1.tokens, $0.output + $1.1.output, $0.spent + $1.1.spent) }
        let color = ClaudeWindowRow.color(mark, theme: theme)
        return HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 8, height: 8)
            Text(account.name)
                .notchFont(size: 11, weight: .semibold)
                .foregroundStyle(color)
                .frame(width: 58, alignment: .leading)
            Text("\(ActivityPage.tokens(sums.tokens)) tokens · \(ActivityPage.tokens(sums.output)) out · \(ClaudeUsageRows.dollars(sums.spent))")
                .notchFont(size: 11, weight: .medium, digits: true)
                .foregroundStyle(.white.opacity(sums.tokens > 0 ? 0.85 : 0.4))
                .lineLimit(1)
            ForEach(others, id: \.0) { device, share in
                Text("\(device) \(ActivityPage.tokens(share.tokens))")
                    .notchFont(size: 10, weight: .medium, digits: true)
                    .foregroundStyle(Self.otherComputerColor(theme).opacity(theme == .midnight ? 0.9 : 1))
                    .lineLimit(1)
                    .help("of them, on \(device): \(ActivityPage.tokens(share.tokens)) tokens, \(ClaudeUsageRows.dollars(share.spent)) (boxed in dark green on the bars)")
            }
        }
    }
}

/// A few words, one of them picked: the others dim, a click picks another. In Midnight's look in
/// its italics.
struct UsageSwitch: View {
    let options: [String]
    let picked: Int
    let pick: (Int) -> Void
    @Environment(\.notchTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button { pick(index) } label: {
                    Text(option)
                        .font(theme == .midnight ? Midnight.italic(11.5) : .system(size: 10.5, weight: index == picked ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(index == picked ? 0.95 : 0.4))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// How much of Claude's 5-hour limit window is used (see `ClaudeLimit`), in its account's color: a
/// bar filling in Oyl's look, a moon waxing in Midnight's; the figure, and when it resets. With
/// more than one account, a row for each: "5 hours" over them, each named (see `color`).
struct ClaudeWindowRow: View {
    let reading: ClaudeLimit.Reading?
    /// Whose it is, if it's one of several; and which of them (for its color, and "5 hours" on
    /// the first).
    var account: ClaudeAccount? = nil
    var mark = 0
    var now = Date()
    @Environment(\.notchTheme) private var theme

    /// An account's color, by its place among them: Claude Code's own (school) in Stanford's
    /// cardinal (a shade lighter, to read on black), then blue (personal), mint, lavender.
    static func hue(_ mark: Int) -> Color {
        let hues = [Color(red: 0.78, green: 0.13, blue: 0.18), Color(red: 0.36, green: 0.62, blue: 1), Color(red: 0.5, green: 0.9, blue: 0.68),
                    Color(red: 0.74, green: 0.62, blue: 1)]
        return hues[((mark % hues.count) + hues.count) % hues.count]
    }

    /// As this look shows it: in Midnight's paled, but less than its accents are, so the cardinal
    /// stays red rather than going pink.
    static func color(_ mark: Int, theme: NotchTheme) -> Color {
        theme == .midnight ? Midnight.pale(hue(mark), keep: 0.6) : hue(mark)
    }

    var body: some View {
        // The window in its account's color.
        let label = Color.white.opacity(0.55)
        let color = Self.color(mark, theme: theme)
        let reading = self.reading.flatMap { $0.isCurrent(at: now) ? $0 : nil }
        let fraction = reading.map { min(max(Double($0.percent) / 100, 0), 1) } ?? 0
        return HStack(spacing: 8) {
            Text(mark == 0 ? "5 hours" : "")
                .notchFont(size: 11, weight: .medium)
                .foregroundStyle(label.opacity(0.85))
                .frame(width: 54, alignment: .leading)
            Group {
                if theme == .midnight {
                    WaxingMoon(fraction: fraction)
                        .fill(color.opacity(0.9))
                        .background(Circle().strokeBorder(color.opacity(0.3), lineWidth: 0.75))
                        .shadow(color: color.opacity(0.2 + 0.4 * fraction), radius: 2 + 3 * fraction)
                        .frame(width: 13, height: 13)
                        .frame(width: 92, alignment: .leading)
                } else {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(color.opacity(0.18))
                            Capsule().fill(color).frame(width: geometry.size.width * fraction)
                        }
                    }
                    .frame(width: 92, height: 5)
                }
            }
            HStack(spacing: 6) {
                if let account {
                    Text(account.name)
                        .notchFont(size: 11, weight: .semibold)
                        .foregroundStyle(color)
                }
                Text(reading.map(ClaudeLimit.short) ?? "not read yet")
                    .notchFont(size: 11, weight: .medium, digits: true)
                    .foregroundStyle(color.opacity(reading == nil ? 0.5 : 0.95))
                    .contentTransition(.numericText(value: Double(reading?.percent ?? 0)))
            }
            .lineLimit(1)
            // The week's limit, on the right, if the plan has one.
            if let week = self.reading?.weekIfCurrent(at: now) {
                Spacer(minLength: 8)
                weekMeter(week, color: color)
                    .help(ClaudeLimit.describe(week, account: account))
            }
        }
        .frame(height: 16)
        .animation(theme == .midnight ? .timingCurve(0.45, 0, 0.25, 1, duration: 1.2) : .easeOut(duration: 0.3), value: reading?.percent)
        .help(reading.map { ClaudeLimit.describe($0, account: account) }
              ?? "\(account.map { "your \($0.name) account's" } ?? "Claude's") 5-hour limit window, as Claude Code's /usage says")
        .animation(theme == .midnight ? .timingCurve(0.45, 0, 0.25, 1, duration: 1.2) : .easeOut(duration: 0.3), value: self.reading?.week?.percent)
        // Right-click: where else it shows, and starting it early.
        .contentShape(Rectangle())
        .settingsMenu(.notch) {
            FeatureToggle(.claudeLimitBar, "on the bar, beside the notch (what's left)")
            // This account's own.
            if let start = MorningStart.of(account) {
                FeatureToggle(start.morningFeature, "started early each morning, at \(start.time)")
                FeatureToggle(start.chainFeature, "started again as each one ends, till 2 AM")
            }
            FeatureToggle(.claudeLimit, "here, on the usage page")
        }
    }

    /// The week's limit: "week", a short meter (in Midnight, a small moon waxing as it's used), how
    /// much, and when it resets ("· Tue 1 PM"), in the account's color, quieter than the window's.
    private func weekMeter(_ week: ClaudeLimit.Reading.Week, color: Color) -> some View {
        let fraction = min(max(Double(week.percent) / 100, 0), 1)
        return HStack(spacing: 5) {
            Text("week")
                .notchFont(size: 10, weight: .medium)
                .foregroundStyle(.white.opacity(0.45))
            if theme == .midnight {
                WaxingMoon(fraction: fraction)
                    .fill(color.opacity(0.75))
                    .background(Circle().strokeBorder(color.opacity(0.3), lineWidth: 0.75))
                    .frame(width: 10, height: 10)
            } else {
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.18))
                    Capsule().fill(color.opacity(0.8)).frame(width: 40 * fraction)
                }
                .frame(width: 40, height: 4)
            }
            Text("\(week.percent)%")
                .notchFont(size: 11, weight: .medium, digits: true)
                .foregroundStyle(color.opacity(0.85))
                .contentTransition(.numericText(value: Double(week.percent)))
            // When it resets.
            if let resets = week.resets {
                Text("· " + ClaudeLimit.weekResets(resets))
                    .notchFont(size: 10, weight: .medium, digits: true)
                    .foregroundStyle(color.opacity(0.6))
            }
        }
        .fixedSize()
    }
}

/// Your commits today, hour by hour (see `CommitTimeline`), as Claude's tokens are above it: the
/// bars, how many today and in the last five hours, and the repository with the most.
struct CommitRow: View {
    @ObservedObject private var commits = CommitTimeline.shared
    var span = GitHubSpan.year
    /// Shown in place of what's read (for a picture of it).
    var given: CommitTimeline.Totals? = nil
    @Environment(\.notchTheme) private var theme
    private var tint: Color { GitHubGreen.bright(theme) }

    var body: some View {
        let totals = given ?? commits.totals
        HStack(spacing: 8) {
            Text("commits")
                .notchFont(size: 11, weight: .medium)
                .foregroundStyle(tint.opacity(0.8))
                .frame(width: 54, alignment: .leading)
            SlotBars(values: totals?.bars(span) ?? [], current: (totals?.bars(span).count ?? 0) - 1, tint: tint)
                .frame(width: 128, height: 16)
            Text(Self.says(totals, span: span))
                .notchFont(size: 11, weight: .medium, digits: true)
                .foregroundStyle(.white.opacity(totals?.repositories == 0 ? 0.45 : 0.85))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let busiest = totals?.busiestIn[span] {
                HStack(spacing: 3) {
                    Image(systemName: "folder")
                        .notchSymbol(size: 8, weight: .semibold)
                    Text(busiest)
                        .notchFont(size: 10, weight: .medium)
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.4))
            }
        }
        .frame(height: 16)
        .contentShape(Rectangle())
        .help("your commits, from the git repositories Claude Code's worked in (\(totals?.repositories ?? 0) of them)")
        .settingsMenu(.notch) { FeatureToggle(.commitTimeline, "commits here") }
    }

    /// "12 today · 3 last 5 h"; before any's read, or with none to read.
    static func says(_ totals: CommitTimeline.Totals?) -> String {
        guard let totals else { return "reading git…" }
        guard totals.repositories > 0 else { return "no repositories yet" }
        guard totals.today > 0 || totals.lastFiveHours > 0 else { return "none today" }
        return "\(totals.today) today · \(totals.lastFiveHours) last 5 h"
    }

    /// "34 past week · 5 today"; "120 past month"; before any's read, or with none to read.
    static func says(_ totals: CommitTimeline.Totals?, span: GitHubSpan) -> String {
        guard let totals else { return "reading git…" }
        guard totals.repositories > 0 else { return "no repositories yet" }
        let count = totals.count(in: span)
        guard count > 0 else { return "none, the \(span.said)" }
        return "\(count) \(span.said)" + (span == .week && totals.today > 0 ? " · \(totals.today) today" : "")
    }
}

/// GitHub's part of the usage page, in its green: its name (clicked, your profile on GitHub) and
/// how far back (the past week, month or year, remembered), your commits, then its grid.
struct GitHubSection: View {
    @ObservedObject private var features = Features.shared
    @ObservedObject private var github = GitHubContributions.shared
    /// Room over it (none on its own page).
    var leading: CGFloat = 8
    @AppStorage("usage.githubSpan") private var spanName = GitHubSpan.year.rawValue
    @Environment(\.notchTheme) private var theme

    /// How tall it is, with what's on (none of it: nothing).
    static var height: CGFloat {
        let grid = Feature.githubGrid.isOn, commits = Feature.commitTimeline.isOn
        guard grid || commits else { return 0 }
        return 8 + 16 + (commits ? 24 : 0) + (grid ? 8 + Layout.githubHeight : 0)
    }

    var body: some View {
        let span = GitHubSpan(rawValue: spanName) ?? .year
        if features.isOn(.githubGrid) || features.isOn(.commitTimeline) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        // Yours, once it's been read who you are; till then GitHub's own front page.
                        let login = github.grid?.login.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                        if let url = URL(string: "https://github.com/" + login) { NSWorkspace.shared.open(url) }
                    } label: {
                        Text("GitHub")
                            .notchFont(size: 11, weight: .semibold)
                            .foregroundStyle(GitHubGreen.bright(theme))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("your profile on GitHub")
                    Spacer(minLength: 4)
                    UsageSwitch(options: GitHubSpan.allCases.map(\.rawValue), picked: GitHubSpan.allCases.firstIndex(of: span) ?? 2) {
                        spanName = GitHubSpan.allCases[$0].rawValue
                    }
                }
                .frame(height: 16)
                if features.isOn(.commitTimeline) { CommitRow(span: span) }
                if features.isOn(.githubGrid) { GitHubRow(span: span) }
            }
            .padding(.top, leading)
        }
    }
}

/// A bar a slot (an hour, a day, a week), the one it is now brighter; one with none, a faint tick.
private struct SlotBars: View {
    let values: [Int]
    let current: Int
    let tint: Color

    var body: some View {
        Canvas { canvas, size in
            let peak = CGFloat(max(values.max() ?? 0, 1))
            let count = max(values.count, 1)
            let slot = size.width / CGFloat(count)
            for index in 0..<count {
                let value = index < values.count ? CGFloat(values[index]) : 0
                let height = value > 0 ? max(size.height * value / peak, 2) : 1
                let gap = min(1, slot * 0.25)
                let bar = CGRect(x: CGFloat(index) * slot + gap / 2, y: size.height - height, width: slot - gap, height: height)
                let opacity = value > 0 ? (index == current ? 1 : 0.6) : (index == current ? 0.5 : 0.15)
                canvas.fill(Path(bar), with: .color(tint.opacity(opacity)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.08)))
    }
}
