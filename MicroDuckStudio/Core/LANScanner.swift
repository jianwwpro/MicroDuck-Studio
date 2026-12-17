import Foundation
import Darwin

/// 局域网中扫描到的 Microduck Studio。
struct DiscoveredStudio: Identifiable, Hashable {
    let address: String
    let version: String
    let suiteVersion: String

    var id: String { address }
    var endpoint: String { address.replacingOccurrences(of: "http://", with: "") }
    var detail: String {
        var parts: [String] = []
        if !suiteVersion.isEmpty { parts.append("suite \(suiteVersion)") }
        if !version.isEmpty { parts.append("Studio \(version)") }
        return parts.isEmpty ? "Microduck Studio" : parts.joined(separator: " · ")
    }
}

/// 在当前 Wi-Fi 局域网内探测监听 8000 端口、`/healthz` 可识别的 Studio。
/// 只做只读 GET 请求，不登录、不改任何设置。
@MainActor
final class LANScanner: ObservableObject {
    @Published private(set) var found: [DiscoveredStudio] = []
    @Published private(set) var scanning = false
    @Published private(set) var completed = false
    @Published private(set) var progress = 0
    @Published private(set) var total = 0
    @Published private(set) var subnets: [String] = []
    @Published private(set) var error: String?

    private var scanTask: Task<Void, Never>?
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 2.0
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    func startScan() {
        scanTask?.cancel()
        found = []
        completed = false
        progress = 0
        total = 0
        subnets = []
        error = nil
        scanning = true
        scanTask = Task { [weak self] in
            await self?.runScan()
        }
    }

    func cancel() {
        scanTask?.cancel()
        scanTask = nil
        scanning = false
    }

    private func runScan() async {
        let targets = Self.scanTargets()
        subnets = targets.subnets
        guard !targets.hosts.isEmpty else {
            error = L("没有检测到可扫描的 Wi-Fi 局域网接口。请先让 iPhone 和鸭子连接到同一个 Wi-Fi。")
            scanning = false
            completed = true
            return
        }
        total = targets.hosts.count
        progress = 0
        let batchSize = 32
        let probeSession = session

        var start = 0
        while start < targets.hosts.count {
            if Task.isCancelled { break }
            let end = min(start + batchSize, targets.hosts.count)
            let batch = Array(targets.hosts[start..<end])
            let results = await withTaskGroup(of: DiscoveredStudio?.self, returning: [DiscoveredStudio].self) { group in
                for ip in batch {
                    group.addTask { await Self.probe(ip: ip, session: probeSession) }
                }
                var collected: [DiscoveredStudio] = []
                for await item in group {
                    if let item { collected.append(item) }
                }
                return collected
            }
            if Task.isCancelled { break }
            for item in results where !found.contains(where: { $0.address == item.address }) {
                found.append(item)
            }
            found.sort { $0.address.localizedStandardCompare($1.address) == .orderedAscending }
            progress = end
            start = end
        }
        scanning = false
        completed = true
        scanTask = nil
    }

    // MARK: - 局域网接口

    private struct ScanTargets {
        let hosts: [String]
        let subnets: [String]
    }

    /// 枚举已启用的 Wi-Fi/Ethernet 接口，各扫本机所在 /24（最多两个网段），最多 508 个地址。
    private static func scanTargets() -> ScanTargets {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return ScanTargets(hosts: [], subnets: []) }
        defer { freeifaddrs(ifaddr) }
        var ptr = ifaddr
        var ownIPs = Set<String>()
        var bases: [UInt32] = []
        var names: [(String, UInt32)] = []
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            if let ip = ipv4String(addr) { ownIPs.insert(ip) }
            guard let maskPtr = current.pointee.ifa_netmask,
                  let ip = ipv4UInt32(addr), let mask = ipv4UInt32(maskPtr) else { continue }
            // 跳过点对点 /32 和链路本地地址
            if mask == 0xFFFFFFFF { continue }
            let base = ip & 0xFFFFFF00
            if base == 0 || base == 0xA9FE0000 || (ip & 0xFFFF0000) == 0xA9FE0000 { continue }
            if !names.contains(where: { $0.0 == name && $0.1 == base }) {
                names.append((name, base))
            }
        }
        names.sort { $0.0 < $1.0 }
        for (_, base) in names where !bases.contains(base) {
            bases.append(base)
            if bases.count >= 2 { break }
        }
        var hosts: [String] = []
        var subnets: [String] = []
        for base in bases {
            subnets.append("\(formatIPv4(base))/24")
            for last in 1...254 {
                let ip = formatIPv4(base | UInt32(last))
                if ownIPs.contains(ip) { continue }
                hosts.append(ip)
            }
        }
        if hosts.count > 512 { hosts = Array(hosts.prefix(512)) }
        return ScanTargets(hosts: hosts, subnets: subnets)
    }

    private static func ipv4UInt32(_ sa: UnsafePointer<sockaddr>) -> UInt32? {
        sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
            UInt32(bigEndian: sin.pointee.sin_addr.s_addr)
        }
    }

    private static func ipv4String(_ sa: UnsafePointer<sockaddr>) -> String? {
        sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
            var address = sin.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        }
    }

    private static func formatIPv4(_ value: UInt32) -> String {
        "\((value >> 24) & 0xFF).\((value >> 16) & 0xFF).\((value >> 8) & 0xFF).\(value & 0xFF)"
    }

    // MARK: - 探测

    nonisolated private static func probe(ip: String, session: URLSession) async -> DiscoveredStudio? {
        guard let url = URL(string: "http://\(ip):8000/healthz") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.2)
        request.httpMethod = "GET"
        request.setValue("MicroDuckStudio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["ok"] as? Bool) == true else { return nil }
            let version = obj["version"] as? String ?? ""
            let suite = obj["suite_version"] as? String ?? ""
            let root = obj["runtime_root"] as? String ?? ""
            // 官方健康检查同时带 suite_version / runtime_root；避免把别的 8000 端口服务当 Studio。
            guard !suite.isEmpty || root.lowercased().contains("microduck") else { return nil }
            return DiscoveredStudio(address: "http://\(ip):8000", version: version, suiteVersion: suite)
        } catch {
            return nil
        }
    }
}
