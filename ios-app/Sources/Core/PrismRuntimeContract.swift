import Foundation

public enum PrismJITVerification: Equatable, Sendable {
    case unavailable(String)
    case debuggedUnverified
    case active(probeMicros: UInt64, usedMapJIT: Bool)

    public var isExecutable: Bool {
        if case .active = self { return true }
        return false
    }
}

public enum PrismGuestLanguage: String, CaseIterable, Identifiable, Sendable {
    case c11 = "C11 (c2mir -> ARM64 JIT)"
    case mirIR = "MIR IR (Native ARM64 JIT)"

    public var id: String { rawValue }
}

public struct PrismRuntimeConfig: Equatable, Sendable {
    public var name: String
    public var source: String
    public var language: PrismGuestLanguage
    public var requireJIT: Bool

    public init(
        name: String,
        source: String,
        language: PrismGuestLanguage = .c11,
        requireJIT: Bool = true
    ) {
        self.name = name
        self.source = source
        self.language = language
        self.requireJIT = requireJIT
    }
}

public enum PrismRuntimeState: Equatable, Sendable {
    case idle
    case compiling
    case running(jitEnabled: Bool)
    case exited(code: Int32, compileMicros: UInt64, execMicros: UInt64, jitEnabled: Bool)
    case failed(String)
}

public struct PrismConsoleChunk: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let isStderr: Bool
    public let timestamp: Date

    public init(id: UUID = UUID(), text: String, isStderr: Bool, timestamp: Date = Date()) {
        self.id = id
        self.text = text
        self.isStderr = isStderr
        self.timestamp = timestamp
    }
}

public protocol PrismRuntimeSession: AnyObject, Sendable {
    var hasNativeJITBackend: Bool { get }
    func verifyJITExecution() async -> PrismJITVerification
    func start(config: PrismRuntimeConfig) async
    func stop() async
    var outputStream: AsyncStream<PrismConsoleChunk> { get }
    var stateStream: AsyncStream<PrismRuntimeState> { get }
}

private final class OutputBox: @unchecked Sendable {
    let yield: @Sendable (PrismConsoleChunk) -> Void
    init(yield: @escaping @Sendable (PrismConsoleChunk) -> Void) {
        self.yield = yield
    }
}

private func prismCString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        let ptr = raw.bindMemory(to: CChar.self)
        guard let base = ptr.baseAddress else { return "" }
        return String(cString: base)
    }
}

public final class PrismMIRRuntimeSession: PrismRuntimeSession, @unchecked Sendable {
    private let outputCont: AsyncStream<PrismConsoleChunk>.Continuation
    private let stateCont: AsyncStream<PrismRuntimeState>.Continuation
    public let outputStream: AsyncStream<PrismConsoleChunk>
    public let stateStream: AsyncStream<PrismRuntimeState>

    private let lock = NSLock()
    private var runningTask: Task<Void, Never>?

    public var hasNativeJITBackend: Bool {
        prism_jit_has_mir_backend()
    }

    public init() {
        var oCont: AsyncStream<PrismConsoleChunk>.Continuation!
        self.outputStream = AsyncStream { oCont = $0 }
        self.outputCont = oCont

        var sCont: AsyncStream<PrismRuntimeState>.Continuation!
        self.stateStream = AsyncStream { sCont = $0 }
        self.stateCont = sCont
    }

    public func verifyJITExecution() async -> PrismJITVerification {
        await Task.detached(priority: .userInitiated) {
            let probe = prism_jit_run_page_probe()
            if probe.ok {
                return .active(probeMicros: probe.elapsed_us, usedMapJIT: probe.used_map_jit)
            }
            let detail = prismCString(probe.detail)
            return .unavailable(detail.isEmpty ? "JIT page probe failed (err=\(probe.err))" : detail)
        }.value
    }

    public func start(config: PrismRuntimeConfig) async {
        await stop()
        let outCont = self.outputCont
        let stCont = self.stateCont

        let task = Task.detached(priority: .userInitiated) {
            stCont.yield(.compiling)

            let box = OutputBox { chunk in
                outCont.yield(chunk)
            }
            let unmanaged = Unmanaged.passRetained(box)
            defer { unmanaged.release() }

            let cb: prism_output_cb_t = { data, len, isStderr, ctx in
                guard let data, let ctx, len > 0 else { return }
                let b = Unmanaged<OutputBox>.fromOpaque(ctx).takeUnretainedValue()
                let bytes = UnsafeRawBufferPointer(start: data, count: len)
                let str = String(decoding: bytes, as: UTF8.self)
                b.yield(PrismConsoleChunk(text: str, isStderr: isStderr))
            }

            let status = prism_jit_query_status()
            stCont.yield(.running(jitEnabled: status.is_debugged))

            let result: prism_jit_exec_result_t = config.name.withCString { cName in
                config.source.withCString { cSrc in
                    switch config.language {
                    case .c11:
                        return prism_jit_run_c_source(cName, cSrc, config.requireJIT, cb, unmanaged.toOpaque())
                    case .mirIR:
                        return prism_jit_run_mir_text(cName, cSrc, config.requireJIT, cb, unmanaged.toOpaque())
                    }
                }
            }

            if result.ok {
                stCont.yield(.exited(
                    code: result.exit_code,
                    compileMicros: result.compile_us,
                    execMicros: result.exec_us,
                    jitEnabled: result.used_jit
                ))
            } else {
                let err = prismCString(result.error)
                stCont.yield(.failed(err.isEmpty ? "Execution failed." : err))
            }
        }

        lock.lock()
        runningTask = task
        lock.unlock()
    }

    public func stop() async {
        prism_jit_request_stop()
        lock.lock()
        let task = runningTask
        runningTask = nil
        lock.unlock()
        task?.cancel()
        _ = await task?.value
        stateCont.yield(.idle)
    }
}

public enum PrismBuiltInPayloads {
    public static let primeSieveC = """
    int prism_printf(const char *fmt, ...);
    unsigned long long prism_time_us(void);
    int prism_should_stop(void);

    int main(void) {
        unsigned long long t0 = prism_time_us();
        int limit = 50000;
        int count = 0;
        int last_prime = 2;
        for (int n = 2; n <= limit; n++) {
            if ((n & 1023) == 0 && prism_should_stop()) {
                prism_printf("Stopped early at n=%d\\n", n);
                return 130;
            }
            int is_prime = 1;
            for (int d = 2; d * d <= n; d++) {
                if (n % d == 0) {
                    is_prime = 0;
                    break;
                }
            }
            if (is_prime) {
                count++;
                last_prime = n;
            }
        }
        unsigned long long elapsed = prism_time_us() - t0;
        prism_printf("PrismOS ARM64 JIT Prime Sieve (<= %d)\\n", limit);
        prism_printf("Found %d primes (largest: %d) in %llu us\\n", count, last_prime, elapsed);
        return 0;
    }
    """
}
