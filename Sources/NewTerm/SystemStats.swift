import Combine
import Darwin
import Foundation

struct SystemStatsSample: Equatable, Sendable {
    let cpuUsage: Double?
    let memoryUsedBytes: UInt64?
    let memoryTotalBytes: UInt64
    let receiveBytesPerSecond: Double?
    let sendBytesPerSecond: Double?
}

@MainActor
final class SystemStats: ObservableObject {
    @Published private(set) var sample: SystemStatsSample?
    private var polling: Task<Void, Never>?
    private var generation = UUID()

    func start() {
        guard polling == nil else { return }
        let generation = UUID()
        self.generation = generation
        polling = Task.detached(priority: .utility) { [weak self] in
            var previous: SystemCounters?
            while !Task.isCancelled {
                let counters = SystemCounters.capture()
                guard await self?.publish(counters.sample(since: previous), generation: generation) == true
                else {
                    return
                }
                previous = counters
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    func stop() {
        generation = UUID()
        polling?.cancel()
        polling = nil
        sample = nil
    }

    deinit { polling?.cancel() }

    private func publish(_ sample: SystemStatsSample, generation: UUID) -> Bool {
        guard generation == self.generation else { return false }
        self.sample = sample
        return true
    }
}

private struct SystemCounters {
    struct CPU {
        let user: UInt32
        let system: UInt32
        let idle: UInt32
        let nice: UInt32

        func usage(since previous: CPU) -> Double? {
            let busy =
                UInt64(user &- previous.user) + UInt64(system &- previous.system)
                + UInt64(nice &- previous.nice)
            let total = busy + UInt64(idle &- previous.idle)
            return total == 0 ? nil : Double(busy) / Double(total)
        }
    }

    struct Traffic {
        var receive: UInt64 = 0
        var send: UInt64 = 0
    }

    let uptime: TimeInterval
    let cpu: CPU?
    let usedMemory: UInt64?
    let totalMemory: UInt64
    let network: [UInt16: Traffic]?

    static func capture() -> Self {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let total = ProcessInfo.processInfo.physicalMemory
        return Self(
            uptime: ProcessInfo.processInfo.systemUptime, cpu: cpuTicks(host),
            usedMemory: memoryBytes(host).map { min($0, total) }, totalMemory: total,
            network: networkBytes())
    }

    func sample(since previous: Self?) -> SystemStatsSample {
        var cpuUsage: Double?
        var receiveRate: Double?
        var sendRate: Double?
        if let before = previous?.cpu, let cpu { cpuUsage = cpu.usage(since: before) }
        if let previous, let before = previous.network, let network {
            let elapsed = uptime - previous.uptime
            if elapsed > 0 {
                var bytes = Traffic()
                for (index, now) in network {
                    guard let old = before[index] else { continue }
                    if now.receive >= old.receive { bytes.receive += now.receive - old.receive }
                    if now.send >= old.send { bytes.send += now.send - old.send }
                }
                receiveRate = Double(bytes.receive) / elapsed
                sendRate = Double(bytes.send) / elapsed
            }
        }
        return SystemStatsSample(
            cpuUsage: cpuUsage, memoryUsedBytes: usedMemory, memoryTotalBytes: totalMemory,
            receiveBytesPerSecond: receiveRate, sendBytesPerSecond: sendRate)
    }

    private static func cpuTicks(_ host: host_t) -> CPU? {
        var info = host_cpu_load_info()
        let words = MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: words) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPU(
            user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
    }

    private static func memoryBytes(_ host: host_t) -> UInt64? {
        var info = vm_statistics64()
        let words = MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: words) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let anonymous =
            UInt64(info.internal_page_count) - UInt64(min(info.internal_page_count, info.purgeable_count))
        let used = anonymous + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        return used * UInt64(pageSize)
    }

    private static func networkBytes() -> [UInt16: Traffic]? {
        var query: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_UNSPEC, NET_RT_IFLIST2, 0]
        let queryCount = UInt32(query.count)
        var length = 0
        guard sysctl(&query, queryCount, nil, &length, nil, 0) == 0 else { return nil }
        var buffer = Data(count: length)
        let status = buffer.withUnsafeMutableBytes {
            sysctl(&query, queryCount, $0.baseAddress, &length, nil, 0)
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes in
            var counters: [UInt16: Traffic] = [:]
            var offset = 0
            while offset + 4 <= length {
                let size = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard size >= 4, offset + size <= length else { return nil }
                if bytes[offset + 3] == UInt8(RTM_IFINFO2), size >= MemoryLayout<if_msghdr2>.size {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let data = message.ifm_data
                    // macOS reports Wi-Fi and Ethernet as Ethernet interfaces.
                    // Counting the physical interface avoids double-counting VPN traffic.
                    if message.ifm_flags & IFF_UP != 0,
                        data.ifi_type == UInt8(IFT_ETHER) || data.ifi_type == UInt8(IFT_CELLULAR)
                    {
                        counters[message.ifm_index] = Traffic(receive: data.ifi_ibytes, send: data.ifi_obytes)
                    }
                }
                offset += size
            }
            return counters
        }
    }
}
