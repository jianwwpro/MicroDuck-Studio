import Foundation
import SwiftUI

enum StudioConnection: Equatable {
    case idle
    case checking
    case connecting
    case open
    case closed
    case auth

    var label: String {
        switch self {
        case .idle: return L("未连接")
        case .checking: return L("检查会话…")
        case .connecting: return L("正在连接鸭子…")
        case .open: return L("已连接")
        case .closed: return L("连接断开")
        case .auth: return L("需要登录")
        }
    }

    var isOpen: Bool { self == .open }
    var color: Color {
        switch self {
        case .open: return .green
        case .connecting, .checking: return .orange
        case .closed: return .red
        case .auth, .idle: return .secondary
        }
    }
}

/// 与官方 Microduck Studio 通信的客户端。
///
/// - HTTP：`/api/session`、`/api/login`、`/api/logout`、`/api/password` 以及其余 `/api/*`（带 `X-CSRF` 和同源 `Origin`）
/// - WebSocket `/ws`：发 `{t:"hb"}` 和 `{t:"cmd",id,name,args}`，收 `hello/state/servo/imu/tune/pad/log/result/commit/hb`
/// - 协议细节见同目录 `PROTOCOL.md`。
@MainActor
final class StudioClient: ObservableObject {
    static let defaultServer = "http://10.42.0.1:8000"
    private static let serverKey = "studio.serverURL"

    // MARK: 配置与会话
    @Published var serverURLString: String
    @Published private(set) var connection: StudioConnection = .idle
    @Published private(set) var bootstrapped = false
    @Published private(set) var session: StudioSession?
    @Published private(set) var hasPassword = false
    @Published private(set) var serverVersion = ""
    @Published private(set) var duck: JSONValue?
    @Published private(set) var lastError: String?

    // MARK: 实时快照
    @Published private(set) var state: StudioState?
    @Published private(set) var servo: ServoSnapshot?
    @Published private(set) var imu: IMUSnapshot?
    @Published private(set) var tune: TuneSnapshot?
    @Published private(set) var pad: PadSnapshot?
    @Published private(set) var logs: [LogEntry] = []
    @Published private(set) var commitProgress: CommitProgress?
    @Published private(set) var lastStateAt: Date?
    /// 3D 模型缓存变化时递增，让 Duck3DView 重新加载内置或 Studio 同步的模型。
    @Published private(set) var modelRevision = 0
    /// App Store 审核 / 无硬件体验用的演示模式：全部使用内置样例数据，不访问网络或控制真实机器人。
    @Published private(set) var demoMode = false
    private var demoCheckRecording = false

    // MARK: 界面提示
    @Published var toast: String?
    private var toastTask: Task<Void, Never>?

    // MARK: 私有
    private let urlSession: URLSession
    private var wsTask: URLSessionWebSocketTask?
    private var wsGeneration = 0
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pending: [String: Pending] = [:]
    private var commandSeq = 0
    private var heartbeatSeq = 0
    private var backoff: TimeInterval = 1
    private var route = "/"
    private var padVisible = false
    private var diagnosticsVisible = false
    private var appVisible = true
    private var onboardingCache: JSONValue?

    private final class Pending {
        let continuation: CheckedContinuation<CommandResult, Never>
        let name: String
        var timeoutTask: Task<Void, Never>?
        init(continuation: CheckedContinuation<CommandResult, Never>, name: String) {
            self.continuation = continuation
            self.name = name
        }
    }

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpShouldSetCookies = true
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.urlSession = URLSession(configuration: config)
        self.serverURLString = UserDefaults.standard.string(forKey: Self.serverKey) ?? Self.defaultServer
    }

    // MARK: - 地址

    /// 把用户输入整理为 `http(s)://host[:port]`；接受 `10.42.0.1:8000`、`http://10.42.0.1:8000/` 等写法。
    static func normalizeServer(_ input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard var comps = URLComponents(string: s),
              let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        comps.scheme = scheme
        comps.path = ""
        comps.query = nil
        comps.fragment = nil
        comps.user = nil
        comps.password = nil
        return comps.url
    }

    private var baseURL: URL? { Self.normalizeServer(serverURLString) }

    private var originString: String {
        guard let base = baseURL else { return "" }
        var s = "\(base.scheme ?? "http")://\(base.host ?? "")"
        if let port = base.port { s += ":\(port)" }
        return s
    }

    func saveServer() {
        if let base = baseURL { serverURLString = base.absoluteString }
        UserDefaults.standard.set(serverURLString, forKey: Self.serverKey)
    }

    private func makeURL(_ path: String) -> URL? {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        guard let base = baseURL, var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        comps.path = String(parts[0])
        if parts.count > 1 { comps.percentEncodedQuery = String(parts[1]) }
        return comps.url
    }

    // MARK: - 启动 / 登录

    func bootstrap() async {
        guard !bootstrapped else { return }
        if baseURL == nil {
            connection = .closed
            lastError = L("服务器地址不正确")
            bootstrapped = true
            return
        }
        connection = .checking
        let ok = await refreshSession()
        bootstrapped = true
        if ok { connectWebSocket() }
        else if connection != .auth { scheduleReconnect() }
    }

    /// 进入本地演示模式（App Store 审核员无硬件时也能浏览全部界面）。
    func enterDemoMode() {
        cancelSocket()
        demoMode = true
        session = StudioSession(
            csrf: "demo",
            duck: .object(["label": .string(L("演示鸭")), "hostname": .string("demo-duck")]),
            version: L("演示模式")
        )
        hasPassword = true
        serverVersion = L("演示模式")
        connection = .open
        lastError = nil
        state = StudioState(raw: DemoData.stateRaw())
        servo = ServoSnapshot(raw: DemoData.servoSnapshot())
        imu = IMUSnapshot(raw: DemoData.imu())
        tune = TuneSnapshot(raw: DemoData.tune())
        pad = PadSnapshot(raw: DemoData.pad())
        logs = DemoData.logEntries()
        commitProgress = nil
        lastStateAt = Date()
        bootstrapped = true
        notify(L("已进入演示模式：所有数据为本地样例，不会连接或控制真实机器人"))
    }

    /// 退出演示模式，回到登录 / 连接页。
    func exitDemoMode() {
        cancelSocket()
        demoMode = false
        session = nil
        state = nil
        servo = nil
        imu = nil
        tune = nil
        pad = nil
        logs = []
        commitProgress = nil
        hasPassword = false
        serverVersion = ""
        lastError = nil
        connection = .idle
        bootstrapped = true
        toast = nil
        demoCheckRecording = false
    }

    /// 用户修改了地址或点了重连：重新检查会话并连 WS。
    func connectToServer() async {
        if demoMode {
            demoMode = false
            cancelSocket()
            session = nil
            state = nil
            servo = nil
            imu = nil
            tune = nil
            pad = nil
            logs = []
            commitProgress = nil
            hasPassword = false
            lastError = nil
            bootstrapped = true
        }
        saveServer()
        guard baseURL != nil else {
            connection = .closed
            lastError = L("服务器地址不正确，例如 http://10.42.0.1:8000")
            return
        }
        cancelSocket()
        session = nil
        backoff = 1
        connection = .checking
        let ok = await refreshSession()
        if ok { connectWebSocket() }
        else if connection != .auth { scheduleReconnect() }
    }

    @discardableResult
    func refreshSession() async -> Bool {
        if demoMode { return true }
        let resp = await rawRequest(method: "GET", path: "/api/session", body: nil, timeout: 6, csrf: false)
        if resp.status == 200, resp.ok {
            let csrf = resp.json["csrf"]?.stringValue ?? ""
            let version = resp.json["version"]?.stringValue ?? ""
            session = StudioSession(csrf: csrf, duck: resp.json["duck"], version: version)
            if let v = resp.json["version"]?.stringValue, !v.isEmpty { serverVersion = v }
            if let d = resp.json["duck"], !d.isNull { duck = d }
            if let hp = resp.json["has_password"]?.boolValue { hasPassword = hp }
            lastError = nil
            return true
        }
        if resp.status == 401 {
            session = nil
            hasPassword = resp.json["has_password"]?.boolValue ?? true
            connection = .auth
            return false
        }
        session = nil
        lastError = resp.transportError ?? resp.error ?? L("Studio 没有响应")
        connection = .closed
        return false
    }

    func login(password: String, remember: Bool) async -> String? {
        let body: JSONValue = ["password": .string(password), "remember": .bool(remember)]
        let resp = await rawRequest(method: "POST", path: "/api/login", body: body, timeout: 10, csrf: false)
        if resp.ok {
            let ok = await refreshSession()
            if ok { connectWebSocket(); return nil }
            return lastError ?? L("登录成功但读取会话失败")
        }
        if let wait = resp.json["wait"]?.doubleValue, wait > 0 {
            return L("%@（%@ 秒后再试）", String(describing: resp.json["error"]?.stringValue ?? L("登录失败")), String(describing: Int(wait)))
        }
        return resp.json["error"]?.stringValue ?? resp.transportError ?? L("登录失败")
    }

    func logout() async {
        if demoMode { exitDemoMode(); return }
        _ = await rawRequest(method: "POST", path: "/api/logout", body: .object([:]), timeout: 8, csrf: true)
        cancelSocket()
        session = nil
        state = nil
        servo = nil
        imu = nil
        tune = nil
        pad = nil
        logs = []
        commitProgress = nil
        connection = .auth
    }

    func setPassword(action: String, password: String?, confirm: String?) async -> String? {
        if demoMode { return L("演示模式不支持修改网页登录密码") }
        var body: [String: JSONValue] = ["action": .string(action)]
        if let password { body["password"] = .string(password) }
        if let confirm { body["confirm"] = .string(confirm) }
        let resp = await post("/api/password", body: .object(body), timeout: 20)
        if !resp.ok { return resp.error ?? L("修改密码失败") }
        if let hp = resp.json["has_password"]?.boolValue { hasPassword = hp }
        if action == "clear" || !resp.ok {
            cancelSocket()
            session = nil
            connection = .auth
        } else {
            await refreshSession()
        }
        return nil
    }

    // MARK: - HTTP

    private func friendlyError(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .timedOut: return L("请求超时")
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
                return L("连不上 Studio（%@）", String(describing: e.localizedDescription))
            default: return e.localizedDescription
            }
        }
        return error.localizedDescription
    }

    private func rawRequest(method: String, path: String, body: JSONValue?, timeout: TimeInterval,
                            csrf: Bool, rawBody: Data? = nil, contentType: String? = nil,
                            extraHeaders: [String: String] = [:]) async -> APIResponse {
        if demoMode {
            return method == "GET" ? demoGet(path) : demoPost(path, body)
        }
        guard let url = makeURL(path), baseURL != nil else {
            return APIResponse(status: 0, json: .null, transportError: L("服务器地址不正确"))
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(originString, forHTTPHeaderField: "Origin")
        req.setValue("MicroDuckStudio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if csrf, let token = session?.csrf, !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-CSRF")
        }
        if let rawBody {
            req.httpBody = rawBody
            req.setValue(contentType ?? "application/octet-stream", forHTTPHeaderField: "Content-Type")
        } else if let body {
            req.httpBody = body.encodedData()
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, response) = try await urlSession.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = JSONValue.parse(data)
            if status == 401 && path != "/api/session" && path != "/api/login" {
                handleAuthExpired()
            }
            return APIResponse(status: status, json: json, transportError: nil)
        } catch {
            return APIResponse(status: 0, json: .null, transportError: friendlyError(error))
        }
    }

    @discardableResult
    func get(_ path: String, timeout: TimeInterval = 10) async -> APIResponse {
        await rawRequest(method: "GET", path: path, body: nil, timeout: timeout, csrf: true)
    }

    @discardableResult
    func post(_ path: String, body: JSONValue = .object([:]), timeout: TimeInterval = 15) async -> APIResponse {
        await rawRequest(method: "POST", path: path, body: body, timeout: timeout, csrf: true)
    }

    /// 原始文件上传（模型包 / 动作 ONNX）。服务端 `/api/models/import` 直接读请求体，不是 multipart。
    func upload(path: String, queryItems: [URLQueryItem], data: Data, timeout: TimeInterval = 240) async -> APIResponse {
        if demoMode { return demoError(L("演示模式不支持上传文件")) }
        guard let base = baseURL, var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return APIResponse(status: 0, json: .null, transportError: L("服务器地址不正确"))
        }
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        comps.path = String(parts[0])
        comps.queryItems = queryItems
        guard let url = comps.url else {
            return APIResponse(status: 0, json: .null, transportError: L("请求地址不正确"))
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.httpBody = data
        req.setValue(originString, forHTTPHeaderField: "Origin")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("MicroDuckStudio-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if let token = session?.csrf, !token.isEmpty { req.setValue(token, forHTTPHeaderField: "X-CSRF") }
        do {
            let (body, response) = try await urlSession.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { handleAuthExpired() }
            return APIResponse(status: status, json: JSONValue.parse(body), transportError: nil)
        } catch {
            return APIResponse(status: 0, json: .null, transportError: friendlyError(error))
        }
    }

    // MARK: - 3D 模型

    /// 从当前 Studio 的 `/model/model.json` + `/model/meshes.bin` 拉取模型并缓存到本机。
    /// 成功后递增 `modelRevision`，Duck3DView 会优先加载缓存；失败返回人话错误。
    @MainActor
    func syncModelFromStudio() async -> String? {
        if demoMode { return L("演示模式不支持从 Studio 同步模型；请先退出演示模式并连接真实 Studio") }
        let manifestResp = await download("/model/model.json", timeout: 20)
        if let err = manifestResp.error { return L("读取 /model/model.json 失败：%@", String(describing: err)) }
        guard let manifestData = manifestResp.data, !manifestData.isEmpty else { return L("Studio 返回的 model.json 为空") }
        guard let parsed = JSONValue.parse(manifestData).objectValue,
              let bodies = parsed["bodies"]?.arrayValue, !bodies.isEmpty,
              let meshes = parsed["meshes"]?.objectValue, !meshes.isEmpty else {
            return L("Studio 返回的 model.json 不是有效的模型清单")
        }
        let binResp = await download("/model/meshes.bin", timeout: 90)
        if let err = binResp.error { return L("读取 /model/meshes.bin 失败：%@", String(describing: err)) }
        guard let binData = binResp.data, binData.count > 1024 else { return L("Studio 返回的 meshes.bin 为空或过小") }
        do {
            try DuckModelStore.save(manifest: manifestData, bin: binData)
        } catch {
            return L("写入本地模型缓存失败：%@", String(describing: error.localizedDescription))
        }
        modelRevision += 1
        return nil
    }

    /// 删除本机缓存的 Studio 模型，恢复使用 App 内置模型。
    func restoreBundledModel() {
        DuckModelStore.clearCache()
        modelRevision += 1
    }

    /// 下载诊断包 / 档案（二进制），返回 (数据, 服务器建议文件名)。
    func download(_ path: String, timeout: TimeInterval = 60) async -> (data: Data?, filename: String?, error: String?) {
        if demoMode { return (nil, nil, L("演示模式不支持下载或导出")) }
        guard let url = makeURL(path), baseURL != nil else { return (nil, nil, L("服务器地址不正确")) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        req.setValue(originString, forHTTPHeaderField: "Origin")
        if let token = session?.csrf, !token.isEmpty { req.setValue(token, forHTTPHeaderField: "X-CSRF") }
        do {
            let (data, response) = try await urlSession.data(for: req)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 401 { handleAuthExpired(); return (nil, nil, L("登录已过期")) }
            guard (200..<300).contains(status) else {
                return (nil, nil, L("下载失败（HTTP %@）", String(describing: status)))
            }
            var filename: String?
            if let cd = http?.value(forHTTPHeaderField: "Content-Disposition") {
                if let r = cd.range(of: "filename=\"") {
                    let rest = cd[r.upperBound...]
                    if let end = rest.firstIndex(of: "\"") { filename = String(rest[..<end]) }
                }
            }
            return (data, filename, nil)
        } catch {
            return (nil, nil, friendlyError(error))
        }
    }

    // MARK: - WebSocket

    private func cookieHeader(for url: URL) -> String? {
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    private func cancelSocket() {
        wsGeneration += 1
        heartbeatTask?.cancel(); heartbeatTask = nil
        reconnectTask?.cancel(); reconnectTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        failAllPending(L("连接已关闭"))
    }

    private func enterAuth() {
        wsGeneration += 1
        heartbeatTask?.cancel(); heartbeatTask = nil
        reconnectTask?.cancel(); reconnectTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        failAllPending(L("登录已过期，请重新登录"))
        session = nil
        connection = .auth
    }

    private func handleAuthExpired() {
        if connection != .auth { enterAuth() }
    }

    private func connectWebSocket() {
        guard session != nil, let base = baseURL else { return }
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return }
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        comps.path = "/ws"
        comps.query = nil
        comps.fragment = nil
        guard let wsURL = comps.url else { return }

        reconnectTask?.cancel(); reconnectTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        wsGeneration += 1
        let generation = wsGeneration
        let old = wsTask
        wsTask = nil
        old?.cancel(with: .goingAway, reason: nil)
        failAllPending(L("正在重新连接 Studio"))

        var req = URLRequest(url: wsURL)
        req.timeoutInterval = 15
        req.setValue(originString, forHTTPHeaderField: "Origin")
        if let cookie = cookieHeader(for: wsURL) { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let task = urlSession.webSocketTask(with: req)
        task.maximumMessageSize = 8 * 1024 * 1024
        wsTask = task
        connection = .connecting
        task.resume()
        Task { @MainActor [weak self] in
            await self?.receiveLoop(task: task, generation: generation)
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation: Int) async {
        while !Task.isCancelled && generation == wsGeneration {
            do {
                let message = try await task.receive()
                guard generation == wsGeneration else { return }
                let text: String?
                switch message {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: text = nil
                }
                if connection != .open {
                    connection = .open
                    backoff = 1
                    lastError = nil
                    heartbeatTask?.cancel()
                    heartbeatTask = Task { @MainActor [weak self] in
                        await self?.heartbeatLoop(generation: generation)
                    }
                }
                if let text { handleMessage(text) }
            } catch {
                guard generation == wsGeneration else { return }
                let code = task.closeCode.rawValue
                handleDisconnect(generation: generation, closeCode: code, error: error)
                return
            }
        }
    }

    private func handleDisconnect(generation: Int, closeCode: Int, error: Error?) {
        guard generation == wsGeneration else { return }
        heartbeatTask?.cancel(); heartbeatTask = nil
        wsTask = nil
        failAllPending(L("和 Studio 的连接断了"))
        if closeCode == 4401 {
            enterAuth()
            return
        }
        if let error, (error as? URLError)?.code == .cancelled { return }
        connection = .closed
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        let delay = backoff
        backoff = min(backoff * 2, 8)
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            guard self.session != nil else {
                let ok = await self.refreshSession()
                if ok { self.connectWebSocket() }
                else if self.connection != .auth { self.scheduleReconnect() }
                return
            }
            if self.connection == .auth { return }
            // 重连前确认登录态；被 4401 踢掉时不会再来回撞。
            let ok = await self.refreshSession()
            if ok { self.connectWebSocket() }
            else if self.connection != .auth { self.scheduleReconnect() }
        }
    }

    private func heartbeatLoop(generation: Int) async {
        while !Task.isCancelled && generation == wsGeneration && connection == .open {
            sendHeartbeat()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func sendHeartbeat() {
        guard let task = wsTask, connection == .open else { return }
        heartbeatSeq += 1
        let msg: [String: JSONValue] = [
            "t": "hb",
            "seq": .number(Double(heartbeatSeq)),
            "visible": .bool(appVisible),
            "route": .string(diagnosticsVisible ? "/" : route),
            "pad_visible": .bool(padVisible),
            "diagnostics_visible": .bool(diagnosticsVisible)
        ]
        task.send(.string(JSONValue.object(msg).encodedString())) { _ in }
    }

    private func markHeartbeatNow() {
        guard connection == .open else { return }
        sendHeartbeat()
    }

    func setRoute(_ newRoute: String) {
        guard route != newRoute else { return }
        route = newRoute
        markHeartbeatNow()
    }

    func setPadVisible(_ visible: Bool) {
        guard padVisible != visible else { return }
        padVisible = visible
        markHeartbeatNow()
    }

    func setDiagnosticsVisible(_ visible: Bool) {
        guard diagnosticsVisible != visible else { return }
        diagnosticsVisible = visible
        markHeartbeatNow()
    }

    func setAppVisible(_ visible: Bool) {
        guard appVisible != visible else { return }
        appVisible = visible
        markHeartbeatNow()
    }

    private func handleMessage(_ text: String) {
        let json = JSONValue.parse(text)
        guard let obj = json.objectValue else { return }
        switch obj.text("t") {
        case "hello":
            if let v = obj.text("version") { serverVersion = v }
            if let d = obj["duck"], !d.isNull { duck = d }
        case "state":
            applyState(obj)
        case "servo":
            servo = ServoSnapshot(raw: obj)
        case "imu":
            imu = IMUSnapshot(raw: obj)
        case "tune":
            tune = TuneSnapshot(raw: obj)
        case "pad":
            pad = PadSnapshot(raw: obj)
        case "log":
            if let entry = obj["entry"]?.objectValue { appendLog(entry) }
        case "result":
            handleResult(obj)
        case "commit":
            handleCommit(obj)
        case "hb":
            // 后台挂起时定时器会被节流：服务端心跳来了就立刻回一个。
            markHeartbeatNow()
        default:
            break
        }
    }

    private func applyState(_ obj: [String: JSONValue]) {
        var merged = obj
        if obj.flag("onboarding_same"), obj["onboarding"] == nil, let cached = onboardingCache {
            merged["onboarding"] = cached
        } else if let fresh = obj["onboarding"], !fresh.isNull {
            onboardingCache = fresh
        }
        state = StudioState(raw: merged)
        lastStateAt = Date()
    }

    private func appendLog(_ entry: [String: JSONValue], replace: Bool = false) {
        let id = Self.logID(entry)
        var mutable = entry
        if mutable["id"] == nil { mutable["id"] = .string(id) }
        let item = LogEntry(id: id, raw: mutable)
        if let idx = logs.firstIndex(where: { $0.id == item.id }) {
            logs[idx] = item
        } else {
            logs.append(item)
        }
        if logs.count > 800 { logs.removeFirst(logs.count - 800) }
    }

    func clearLogs() {
        logs = []
    }

    func backfillLogs() async {
        let resp = await get("/api/logs?limit=300", timeout: 8)
        guard resp.ok, let items = resp.json["items"]?.arrayValue else { return }
        var kept = logs
        var seen = Set(kept.map(\.id))
        for value in items {
            guard let raw = value.objectValue else { continue }
            let id = Self.logID(raw)
            if seen.insert(id).inserted {
                var m = raw
                if m["id"] == nil { m["id"] = .string(id) }
                kept.append(LogEntry(id: id, raw: m))
            }
        }
        logs = Array(kept.suffix(800))
    }

    private static func logID(_ entry: [String: JSONValue]) -> String {
        if let id = entry.text("id") { return id }
        if let seq = entry.int("seq") { return "seq-\(seq)" }
        if let n = entry.int("n") { return "n-\(n)" }
        if let at = entry.num("at") { return "at-\(at)-\(entry.text("msg")?.prefix(24) ?? "")" }
        return "\(entry.text("t") ?? "")-\(entry.text("msg")?.prefix(40) ?? "")"
    }

    private func handleResult(_ obj: [String: JSONValue]) {
        guard let id = obj.text("id"), let item = pending.removeValue(forKey: id) else { return }
        item.timeoutTask?.cancel()
        let result = CommandResult(
            ok: obj["ok"]?.boolValue ?? false,
            reason: obj.text("reason"),
            error: obj.text("error"),
            data: obj["data"],
            raw: .object(obj)
        )
        item.continuation.resume(returning: result)
    }

    private func handleCommit(_ obj: [String: JSONValue]) {
        let progress = CommitProgress(
            phase: obj.text("phase") ?? "",
            msg: obj.text("msg") ?? obj.text("reason") ?? "",
            ok: obj["ok"]?.boolValue,
            reason: obj.text("reason"),
            detail: obj.dict("detail")
        )
        commitProgress = progress
    }

    // MARK: - 命令（WS）

    func cmd(_ name: String, _ args: [String: JSONValue] = [:], timeout: TimeInterval = 15) async -> CommandResult {
        if demoMode { return demoCommand(name, args) }
        guard let task = wsTask, connection == .open else {
            return .failure(connection == .auth ? L("请先登录 Studio") : L("还没连上 Studio"))
        }
        commandSeq += 1
        let id = "ios-\(commandSeq)-\(Int(Date().timeIntervalSince1970))"
        let message: [String: JSONValue] = [
            "t": "cmd", "id": .string(id), "name": .string(name), "args": .object(args)
        ]
        let text = JSONValue.object(message).encodedString()
        return await withCheckedContinuation { (continuation: CheckedContinuation<CommandResult, Never>) in
            let item = Pending(continuation: continuation, name: name)
            let timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0.5, timeout) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.timeoutPending(id, name: name, timeout: timeout)
            }
            item.timeoutTask = timeoutTask
            pending[id] = item
            task.send(.string(text)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in
                    self?.failPending(id, message: self?.friendlyError(error) ?? L("发送失败"))
                }
            }
        }
    }

    private func timeoutPending(_ id: String, name: String, timeout: TimeInterval) {
        guard let item = pending.removeValue(forKey: id) else { return }
        item.timeoutTask?.cancel()
        item.continuation.resume(returning: .failure(L("鸭子没回话（%@ 超时 %@ 秒）", String(describing: name), String(describing: Int(timeout)))))
    }

    private func failPending(_ id: String, message: String) {
        guard let item = pending.removeValue(forKey: id) else { return }
        item.timeoutTask?.cancel()
        item.continuation.resume(returning: .failure(message))
    }

    private func failAllPending(_ message: String) {
        let all = pending
        pending.removeAll()
        for (_, item) in all {
            item.timeoutTask?.cancel()
            item.continuation.resume(returning: .failure(message))
        }
    }

    // MARK: - 常用命令封装

    @discardableResult
    func relax() async -> CommandResult {
        await cmd("relax", [:], timeout: 7)
    }

    func padOp(_ op: String, _ extra: [String: JSONValue] = [:], timeout: TimeInterval = 20) async -> CommandResult {
        var args = extra
        args["op"] = .string(op)
        return await cmd("pad.op", args, timeout: timeout)
    }

    func servoOp(_ args: [String: JSONValue], timeout: TimeInterval = 15) async -> CommandResult {
        await cmd("servo.op", args, timeout: timeout)
    }

    func servoOpen() async -> CommandResult {
        await cmd("servo.open", [:], timeout: 45)
    }

    func servoClose(ifIdle: Bool = false) async -> CommandResult {
        var args: [String: JSONValue] = [:]
        if ifIdle { args["if_idle"] = true }
        return await cmd("servo.close", args, timeout: 90000)
    }

    func autonomous(_ on: Bool) async -> CommandResult {
        await cmd("autonomous", ["on": .bool(on)], timeout: 10)
    }

    // MARK: - 演示模式响应（本地样例，不访问网络）

    private func demoOK(_ fields: [String: JSONValue] = [:]) -> APIResponse {
        var json = fields
        json["ok"] = .bool(true)
        return APIResponse(status: 200, json: .object(json), transportError: nil)
    }

    private func demoData(_ data: [String: JSONValue]) -> APIResponse {
        demoOK(["data": .object(data)])
    }

    private func demoError(_ message: String) -> APIResponse {
        APIResponse(status: 400, json: .object([
            "ok": .bool(false), "code": .string("demo"), "error": .string(message)
        ]), transportError: nil)
    }

    private func demoGet(_ path: String) -> APIResponse {
        let p = String(path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        switch p {
        case "/api/logs":
            return demoOK(["items": .array(DemoData.logs().map { .object($0) })])
        case "/api/models": return demoData(DemoData.modelsView())
        case "/api/more-motions": return demoData(DemoData.moreMotions())
        case "/api/play": return demoData(DemoData.playView())
        case "/api/pad-keys": return demoData(DemoData.padKeysView())
        case "/api/camera": return demoData(DemoData.cameraView())
        case "/api/tof": return demoData(DemoData.tofView())
        case "/api/updates": return demoOK(DemoData.updatesView())
        case "/api/ai": return demoError(L("演示模式不包含 AI 功能"))
        case "/api/microphone": return demoData(DemoData.microphoneView())
        case "/api/microphone-test": return demoData(DemoData.microphoneTestView())
        case "/api/voice-bluetooth": return demoData(DemoData.voiceBluetoothView())
        default: return demoData([:])
        }
    }

    private func demoPost(_ path: String, _ body: JSONValue?) -> APIResponse {
        let p = String(path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let obj = body?.objectValue
        switch p {
        case "/api/play": return demoData(DemoData.playView())
        case "/api/pad-keys": return demoData(DemoData.padKeysView())
        case "/api/models/op": return demoData(DemoData.modelsView())
        case "/api/more-motions": return demoData(DemoData.moreMotions())
        case "/api/sensors/power": return demoOK(["note": .string(L("演示模式：已模拟传感器电源开关"))])
        case "/api/microphone": return demoData(DemoData.microphoneView())
        case "/api/microphone-test":
            let action = obj?.text("action") ?? ""
            return demoData(DemoData.microphoneView(selfTest: action == "start"))
        case "/api/voice-bluetooth": return demoData(DemoData.voiceBluetoothView())
        case "/api/voice-components": return demoData(DemoData.voiceBluetoothView())
        case "/api/ssh":
            if (obj?.text("action") ?? "status") == "status" {
                return demoOK(["ssh": .object(DemoData.sshView())])
            }
            return demoError(L("演示模式不会修改 SSH 设置"))
        case "/api/updates":
            if (obj?.text("op") ?? "") == "check" { return demoOK(DemoData.updatesView()) }
            return demoError(L("演示模式不会执行真实更新或下载"))
        case "/api/ai": return demoError(L("演示模式不包含 AI 功能"))
        case "/api/password": return demoError(L("演示模式不支持修改网页登录密码"))
        default: return demoOK([:])
        }
    }

    private func demoOKResult(_ reason: String, data: [String: JSONValue]? = nil) -> CommandResult {
        CommandResult(ok: true, reason: reason, error: nil,
                      data: data.map { .object($0) },
                      raw: .object(["ok": .bool(true), "reason": .string(reason)]))
    }

    private func updateDemoState(_ mutate: (inout [String: JSONValue]) -> Void) {
        var raw: [String: JSONValue] = state?.raw ?? DemoData.stateRaw()
        mutate(&raw)
        state = StudioState(raw: raw)
        lastStateAt = Date()
    }

    private func demoPosture(_ posture: String, joints: [Double], reason: String) -> CommandResult {
        updateDemoState { raw in
            raw["posture"] = .string(posture)
            raw["joints"] = .array(joints.map { .number($0) })
            if posture != "limp" {
                raw["estop"] = .object(["state": .string("confirmed"), "why": .string(L("演示模式"))])
            }
        }
        return demoOKResult(reason)
    }

    private func demoPadOp(_ op: String, _ args: [String: JSONValue]) -> CommandResult {
        switch op {
        case "stand":
            return demoPosture("holding", joints: DemoData.standJoints, reason: L("演示模式：已模拟站起"))
        case "sit":
            return demoPosture("sitting", joints: DemoData.sitJoints, reason: L("演示模式：已模拟坐下"))
        case "stop", "walk_stop":
            return demoPosture("holding", joints: DemoData.standJoints, reason: L("演示模式：已模拟停止运动"))
        case "walk":
            return demoPosture("walking", joints: DemoData.standJoints, reason: L("演示模式：已模拟开始走"))
        case "autonomous":
            let on = args["on"]?.boolValue ?? false
            updateDemoState { raw in raw["autonomous"] = .bool(on) }
            return demoOKResult(L("演示模式：已模拟自主%@", String(describing: on ? L("开启") : L("关闭"))))
        case "skill":
            return demoOKResult(L("演示模式：已模拟执行技能「%@」", String(describing: args.text("name") ?? "skill")))
        case "sound":
            return demoOKResult(L("演示模式：已模拟播放声音「%@」", String(describing: args.text("tag") ?? "sound")))
        case "drive":
            return demoOKResult(L("演示模式：遥控输入已模拟（不会驱动真实舵机）"))
        case "sticks":
            return demoOKResult(L("演示模式：已模拟摇杆输入"))
        default:
            return demoOKResult(L("演示模式：已模拟 pad.op %@", String(describing: op.isEmpty ? L("(无 op)") : op)))
        }
    }

    private func demoCommand(_ name: String, _ args: [String: JSONValue]) -> CommandResult {
        let op = args.text("op") ?? ""
        switch name {
        case "relax":
            updateDemoState { raw in
                raw["posture"] = .string("limp")
                raw["estop"] = .object(["state": .string("confirmed"), "why": .string(L("演示模式：已模拟卸力"))])
                raw["joints"] = .array(DemoData.limpJoints.map { .number($0) })
            }
            servo = ServoSnapshot(raw: DemoData.servoSnapshot(torqueOn: false))
            return demoOKResult(L("演示模式：已模拟全部卸力，未连接真实机器人"))
        case "autonomous":
            let on = args["on"]?.boolValue ?? false
            updateDemoState { raw in raw["autonomous"] = .bool(on) }
            return demoOKResult(L("演示模式：已模拟自主%@", String(describing: on ? L("开启") : L("关闭"))))
        case "pad.op":
            return demoPadOp(op, args)
        case "servo.open":
            servo = ServoSnapshot(raw: DemoData.servoSnapshot())
            return demoOKResult(L("演示模式：已模拟打开舵机总线"))
        case "servo.close":
            return demoOKResult(L("演示模式：已模拟关闭/交还舵机总线"))
        case "servo.ports":
            return demoOKResult(L("演示模式"), data: [
                "ports": .array([.string("/dev/ttyS2")]), "port": .string("/dev/ttyS2"),
                "sim": .bool(true), "state": .string("open")
            ])
        case "servo.op":
            return demoCommandResult("servo.op", op, args)
        case "tune.op":
            if op == "body" {
                return demoOKResult(L("演示模式：已读取样例重量"), data: [
                    "total_g": .number(744), "trunk_g": .number(264), "head_g": .number(120),
                    "leg_left_g": .number(180), "leg_right_g": .number(180),
                    "foot": .string(L("PLA（演示）")), "note": .string(L("演示模式样例")), "at": .string(L("演示样例"))
                ])
            }
            if op == "save_body" {
                return demoOKResult(L("演示模式：已模拟保存重量到 Studio"), data: ["at": .string(L("刚刚（演示模式）"))])
            }
            return demoOKResult(L("演示模式：tune.op %@ 已模拟", String(describing: op)))
        case "battery.op":
            if op == "get" { return demoOKResult(L("演示模式：电池设置为样例数据"), data: DemoData.batteryView()) }
            if op == "set" { return demoOKResult(L("演示模式：已模拟保存电池设置"), data: DemoData.batteryView()) }
            if op == "calibrate" {
                return demoOKResult(L("演示模式：已模拟读数校准"), data: [
                    "ok": .bool(true), "offset": .number(0.02), "servo_v": .number(7.95),
                    "confirm": .string(L("演示模式：仅模拟校准，不会写入真实设置"))
                ])
            }
            return demoOKResult(L("演示模式：battery.op 已模拟"), data: DemoData.batteryView())
        case "net.op":
            if op == "scan" { return demoOKResult(L("演示模式：已模拟扫描 WiFi"), data: DemoData.networkScan()) }
            return demoOKResult(L("演示模式：已模拟配网操作「%@」，不会切换真实网络", String(describing: op)))
        case "calib.op":
            if op == "preview" {
                return demoOKResult(L("演示模式：标定预览为样例数据"), data: [
                    "summary": .string(L("演示模式：不会写入主程序")),
                    "items": .array([
                        .object(["label": .string(L("舵机零位")), "ok": .bool(true), "text": .string(L("演示样例"))]),
                        .object(["label": .string(L("IMU 方向")), "ok": .bool(true), "text": .string(L("演示样例"))])
                    ])
                ])
            }
            if op == "commit" {
                commitProgress = CommitProgress(phase: "done", msg: L("演示模式：未执行真实写入或重启"),
                                                ok: true, reason: nil, detail: ["demo": .bool(true)])
                return demoOKResult(L("演示模式：已模拟写入流程（不会重启真实主程序）"), data: [
                    "started": .bool(true), "demo": .bool(true)
                ])
            }
            return demoOKResult(L("演示模式：calib.op 已模拟"))
        case "imu.op":
            if op == "verify" {
                return demoOKResult(L("演示模式：已模拟 IMU 方向验证"), data: ["ok": .bool(true), "verified": .bool(true)])
            }
            return demoOKResult(L("演示模式：已模拟 imu.op「%@」", String(describing: op)))
        case "check.op":
            return demoCheckCommand(op, args)
        case "onboard.op":
            return demoOKResult(L("演示模式：已模拟上手清单操作「%@」", String(describing: op)))
        default:
            return demoOKResult(L("演示模式：已模拟指令 %@%@", String(describing: name), String(describing: op.isEmpty ? "" : " \(op)")))
        }
    }

    private func demoCommandResult(_ name: String, _ op: String, _ args: [String: JSONValue]) -> CommandResult {
        switch op {
        case "poses":
            return demoOKResult(L("演示模式：样例姿态"), data: ["poses": .array(DemoData.demoPoses().map { .object($0) })])
        case "save_pose", "delete_pose":
            return demoOKResult(L("演示模式：已模拟姿态操作「%@」", String(describing: op)), data: ["poses": .array(DemoData.demoPoses().map { .object($0) })])
        case "find":
            var found: [[String: JSONValue]] = []
            for def in DemoData.servoDefs where def.id != 14 && def.id != 34 {
                found.append([
                    "id": .number(Double(def.id)), "known": .bool(true), "joint": .string(def.en),
                    "kind": .string("servo"), "firmware": .string("0.1"), "model": .string("demo")
                ])
            }
            found.append(["id": .number(1), "known": .bool(false), "kind": .string("servo"),
                          "firmware": .string("0.1"), "model": .string("demo")])
            found.append(["id": .number(200), "known": .bool(false), "kind": .string("imu")])
            found.sort { ($0["id"]?.doubleValue ?? 0) < ($1["id"]?.doubleValue ?? 0) }
            return demoOKResult(L("演示模式：找到样例设备（不会访问总线）"), data: [
                "found": .array(found.map { .object($0) }),
                "missing": .array([.number(14), .number(34)])
            ])
        case "set_id":
            return demoOKResult(L("演示模式：已模拟写入舵机 ID"), data: [
                "ok": .bool(true), "old": args["old"] ?? .null, "new": args["new"] ?? .null
            ])
        case "goal":
            let id = args.int("id") ?? 0
            let pos = args.int("pos") ?? 2048
            var rows = DemoData.servoRows(torqueOn: true)
            if let idx = rows.firstIndex(where: { $0["id"]?.intValue == id }) {
                rows[idx]["raw"] = .number(Double(pos))
                rows[idx]["deg"] = .number(Double(pos - 2048) * 360.0 / 4096.0)
                rows[idx]["age_ms"] = .number(0)
            }
            var snap = DemoData.servoSnapshot()
            snap["rows"] = .array(rows.map { .object($0) })
            servo = ServoSnapshot(raw: snap)
            return demoOKResult(L("演示模式：已模拟 %@ 号舵机目标位 → %@", String(describing: id), String(describing: pos)), data: [:])
        case "scan":
            return demoOKResult(L("演示模式：在线 15 颗（样例）"), data: ["found": .array(DemoData.servoDefs.map { .number(Double($0.id)) }), "lost": .array([])])
        default:
            return demoOKResult(L("演示模式：已模拟 servo.op「%@」", String(describing: op)), data: [:])
        }
    }

    private func demoCheckCommand(_ op: String, _ args: [String: JSONValue]) -> CommandResult {
        switch op {
        case "view":
            var view = DemoData.checkView()
            if demoCheckRecording {
                view["recording"] = .object(["id": .string("demo-check-live"), "label": .string(L("演示记录")),
                                            "seconds": .number(1.2), "frames": .number(120)])
            }
            return demoOKResult(L("演示模式：样例体检数据"), data: view)
        case "status":
            if demoCheckRecording {
                return demoOKResult(L("演示模式"), data: ["recording": .object([
                    "id": .string("demo-check-live"), "label": .string(L("演示记录")),
                    "seconds": .number(1.2), "frames": .number(120)
                ])])
            }
            return demoOKResult(L("演示模式"), data: [:])
        case "start":
            demoCheckRecording = true
            return demoOKResult(L("演示模式：已模拟开始录制"), data: ["recording": .object([
                "id": .string("demo-check-live"), "label": .string(args.text("action") ?? L("演示记录")),
                "seconds": .number(0.0), "frames": .number(0)
            ])])
        case "stop":
            demoCheckRecording = false
            if args.flag("discard") {
                return demoOKResult(L("演示模式：已丢掉这一段"), data: ["saved": .bool(false), "why": .string(L("演示模式：已丢弃"))])
            }
            return demoOKResult(L("演示模式：已保存样例记录"), data: ["saved": .bool(true), "id": .string("demo-rec")])
        case "get", "edit":
            return demoOKResult(L("演示模式：样例报告"), data: DemoData.checkRecord())
        case "export":
            return demoOKResult(L("演示模式：样例导出"), data: ["name": .string("demo-rec.json"), "note": .string(L("演示模式：样例数据"))])
        case "delete":
            return demoOKResult(L("演示模式：已模拟删除记录"))
        case "drive_start":
            demoCheckRecording = true
            return demoOKResult(L("演示模式：已模拟固定指令走"), data: ["recording": .object([
                "id": .string("demo-drive"), "label": .string(L("固定指令走（演示）")),
                "drive": .object(["phase": .string("running"), "left_s": .number(3.0),
                                  "pct": .number(70), "hold_s": .number(4.0)])
            ])])
        case "drive_hb":
            return demoOKResult(L("演示模式"))
        case "drive_stop":
            demoCheckRecording = false
            return demoOKResult(L("演示模式：已模拟停止固定指令走"), data: ["saved": .bool(true), "id": .string("demo-rec")])
        default:
            return demoOKResult(L("演示模式：check.op 已模拟"))
        }
    }

    // MARK: - 提示

    func notify(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func notifyResult(_ result: CommandResult, success: String? = nil) {
        if result.ok { notify(success ?? (result.reason?.isEmpty == false ? result.reason! : L("完成"))) }
        else { notify(L("未完成：%@", String(describing: result.message))) }
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }
}
