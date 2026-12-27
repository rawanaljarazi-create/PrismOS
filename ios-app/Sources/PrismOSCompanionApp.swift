import SwiftUI

// PrismOS iOS app. Execution of guest C11 / MIR code goes through the
// upstream MIR native JIT once StikJIT or StikDebug has set CS_DEBUGGED.
// iOS still does not let one app boot a second kernel or run another app's binaries.
@main
struct PrismOSCompanionApp: App {
    @State private var jit = StikJITManager()

    var body: some Scene {
        WindowGroup {
            PrismOSRootView(jit: jit)
        }
    }
}

struct PrismOSRootView: View {
    @Bindable var jit: StikJITManager
    @State private var session = PrismMIRRuntimeSession()
    @State private var source = PrismBuiltInPayloads.primeSieveC
    @State private var language: PrismGuestLanguage = .c11
    @State private var console = ""
    @State private var runtimeLine = "Idle"
    @State private var probeLine = "JIT execution has not been probed yet."
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard
                    probeCard
                    editorCard
                    consoleCard
                }
                .padding()
            }
            .navigationTitle("PrismOS")
            .task {
                jit.refresh()
                await listen()
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("StikJIT")
                .font(.headline)
            Text(statusText)
            Text("Code-signing flags: \(jit.formattedFlagsHex)")
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
            if let message = jit.lastActivationMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Enable with StikJIT") {
                    Task { await jit.requestActivation() }
                }
                .buttonStyle(.borderedProminent)
                Button("Refresh") {
                    jit.refresh()
                }
                .buttonStyle(.bordered)
            }
            Text(session.hasNativeJITBackend
                 ? "MIR native JIT backend is linked."
                 : "MIR native JIT backend is not linked in this build.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var probeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("JIT probe")
                .font(.headline)
            Text(probeLine)
                .font(.footnote)
            Button("Run executable-page probe") {
                Task {
                    let result = await session.verifyJITExecution()
                    probeLine = describe(result)
                    jit.refresh()
                }
            }
            .buttonStyle(.bordered)
            .disabled(busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var editorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Run with JIT")
                .font(.headline)
            Picker("Language", selection: $language) {
                ForEach(PrismGuestLanguage.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.menu)
            TextEditor(text: $source)
                .font(.system(.footnote, design: .monospaced))
                .frame(minHeight: 180)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            HStack {
                Button("Run") {
                    Task { await runGuest() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                Button("Stop") {
                    Task { await session.stop() }
                }
                .buttonStyle(.bordered)
                Button("Load prime sieve") {
                    language = .c11
                    source = PrismBuiltInPayloads.primeSieveC
                }
                .buttonStyle(.bordered)
            }
            Text(runtimeLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var consoleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Console")
                .font(.headline)
            Text(console.isEmpty ? "No output yet." : console)
                .font(.system(.footnote, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    private var statusText: String {
        switch jit.status {
        case .enabled:
            return "JIT is enabled (CS_DEBUGGED)."
        case .waitingForStikJIT:
            return "Waiting for StikJIT or StikDebug to attach."
        case .missingEntitlement:
            return "This install is missing get-task-allow, so StikJIT cannot attach."
        case .unsupportedPlatform:
            return "JIT status is only available on iOS."
        }
    }

    private func describe(_ result: PrismJITVerification) -> String {
        switch result {
        case .unavailable(let detail):
            return detail
        case .debuggedUnverified:
            return "CS_DEBUGGED is set, but executable memory was not verified."
        case .active(let micros, let usedMapJIT):
            let mode = usedMapJIT ? "MAP_JIT" : "RW to RX"
            return "Executable page ran in \(micros) us (\(mode))."
        }
    }

    private func runGuest() async {
        busy = true
        console = ""
        runtimeLine = "Starting"
        jit.refresh()
        let config = PrismRuntimeConfig(
            name: language == .c11 ? "guest.c" : "guest.mir",
            source: source,
            language: language,
            requireJIT: true
        )
        await session.start(config: config)
        busy = false
    }

    private func listen() async {
        async let output: Void = consumeOutput()
        async let states: Void = consumeStates()
        _ = await (output, states)
    }

    private func consumeOutput() async {
        for await chunk in session.outputStream {
            console += chunk.text
        }
    }

    private func consumeStates() async {
        for await state in session.stateStream {
            switch state {
            case .idle:
                runtimeLine = "Idle"
                busy = false
            case .compiling:
                runtimeLine = "Compiling"
                busy = true
            case .running(let jitEnabled):
                runtimeLine = jitEnabled ? "Running with JIT" : "Running"
                busy = true
            case .exited(let code, let compileMicros, let execMicros, let jitEnabled):
                let mode = jitEnabled ? "native JIT" : "interpreter"
                runtimeLine = "Exited \(code) via \(mode). Compile \(compileMicros) us, run \(execMicros) us."
                busy = false
            case .failed(let message):
                runtimeLine = message
                busy = false
            }
        }
    }
}
