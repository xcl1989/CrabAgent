import AgentCore
import Foundation

#if canImport(Python)
import Python

/// Runs a skill script inside the embedded CPython interpreter.
///
/// iOS allows one interpreter per process and no subprocesses, so calls reuse
/// a single lazily initialized `Py_Initialize`'d runtime on a dedicated serial
/// queue. Scripts execute via `runpy.run_path(..., run_name="__main__")` inside
/// an in-memory runner module (`_crab_runner`), receiving a writable scratch
/// directory under `temporaryDirectory` as a direct Python string argument.
/// Nothing is written into the read-only app bundle and nothing relies on
/// `setenv` after interpreter startup (CPython snapshots `os.environ` once).
final class PythonScriptRunner: ScriptRunner, @unchecked Sendable {
    private static let lock = NSLock()
    private static let workerQueue = DispatchQueue(label: "com.crabagent.ios.python-runner", qos: .userInitiated)
    private static let interruptQueue = DispatchQueue(label: "com.crabagent.ios.python-interrupt", qos: .userInitiated)

    nonisolated(unsafe) private static var isRunning = false
    nonisolated(unsafe) private static var isInitialized = false
    nonisolated(unsafe) private static var initError: String?
    nonisolated(unsafe) private static var activeRunToken: UUID?

    private let pythonHome: URL
    private let appPath: URL

    /// Returns nil when the bundled stdlib or packages directory is absent.
    /// Interpreter startup itself is deferred until the first `run(...)` call
    /// so app launch stays fast and off the main thread.
    init?(pythonHome: URL, appPath: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pythonHome.path),
              fm.fileExists(atPath: appPath.path) else {
            return nil
        }
        self.pythonHome = pythonHome
        self.appPath = appPath
    }

    func run(
        scriptPath: String, arguments: [String], workingDirectory: String,
        environment: [String: String], timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        let runToken = UUID()
        let acquired: Bool = Self.withLock {
            if Self.isRunning { return false }
            Self.isRunning = true
            Self.activeRunToken = runToken
            return true
        }
        guard acquired else { throw ScriptRunnerError.busy }

        // Always create the scratch directory in the writable sandbox tmp dir,
        // never inside Bundle.main (which is read-only on physical iOS devices).
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("crab-py-run-\(runToken.uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let request: [String: Any] = [
                "script": scriptPath,
                "argv": arguments,
                "cwd": workingDirectory,
                "env": environment,
            ]
            let data = try JSONSerialization.data(withJSONObject: request)
            try data.write(to: scratch.appendingPathComponent("request.json"), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            Self.releaseRun(token: runToken)
            throw error
        }

        let effectiveTimeout = max(0.05, timeout)
        let home = pythonHome
        let packages = appPath
        let gate = ContinuationGate()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)

                let timer = DispatchSource.makeTimerSource(queue: Self.interruptQueue)
                timer.schedule(deadline: .now() + effectiveTimeout)
                timer.setEventHandler {
                    if gate.resume(throwing: ScriptRunnerError.timedOut(timeout)) {
                        Self.interruptActiveThread(for: runToken)
                    }
                }
                timer.resume()

                Self.workerQueue.async {
                    let outcome: Result<ScriptRunResult, Error>
                    if let error = Self.ensureInitialized(pythonHome: home, appPath: packages) {
                        outcome = .failure(ScriptRunnerError.launchFailed(error))
                    } else {
                        outcome = .success(Self.execute(scratch: scratch))
                    }
                    // Release the run slot and clean up scratch BEFORE resuming the
                    // caller so back-to-back sequential calls never race into `.busy`.
                    timer.cancel()
                    try? FileManager.default.removeItem(at: scratch)
                    Self.releaseRun(token: runToken)
                    switch outcome {
                    case .success(let result):
                        _ = gate.resume(returning: result)
                    case .failure(let error):
                        _ = gate.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            if gate.resume(throwing: CancellationError()) {
                Self.interruptQueue.async {
                    Self.interruptActiveThread(for: runToken)
                }
            }
        }
    }

    // MARK: - Interpreter Lifecycle

    private static func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private static func releaseRun(token: UUID) {
        withLock {
            if activeRunToken == token {
                activeRunToken = nil
                isRunning = false
            }
        }
    }

    /// Idempotent interpreter startup. Called on `workerQueue`.
    private static func ensureInitialized(pythonHome: URL, appPath: URL) -> String? {
        withLock {
            if isInitialized { return initError }
            isInitialized = true

            let alreadyRunning = Py_IsInitialized() != 0
            if !alreadyRunning {
                setenv("PYTHONHOME", pythonHome.path, 1)
                setenv("PYTHONPATH", appPath.path, 1)
                setenv("PYTHONUTF8", "1", 1)
                setenv("PYTHONDONTWRITEBYTECODE", "1", 1)
                setenv("PYTHONNOUSERSITE", "1", 1)
                let cacert = appPath.appendingPathComponent("certifi/cacert.pem")
                if FileManager.default.fileExists(atPath: cacert.path), getenv("SSL_CERT_FILE") == nil {
                    setenv("SSL_CERT_FILE", cacert.path, 1)
                }
                Py_Initialize()
                guard Py_IsInitialized() != 0 else {
                    initError = "Py_Initialize failed"
                    return initError
                }
            }

            // Define the in-memory runner module while holding the GIL (when we
            // just initialized) or via PyGILState_Ensure if already initialized.
            let installError: String?
            if alreadyRunning {
                let gil = PyGILState_Ensure()
                installError = installRunnerModule(appPath: appPath)
                PyGILState_Release(gil)
            } else {
                installError = installRunnerModule(appPath: appPath)
                // Release the GIL acquired by Py_Initialize so worker and
                // interrupt threads can acquire it via PyGILState_Ensure.
                _ = PyEval_SaveThread()
            }
            initError = installError
            return initError
        }
    }

    /// Loads `_crab_runner` into the interpreter's module table once.
    /// Must be called with the GIL held.
    private static func installRunnerModule(appPath: URL) -> String? {
        guard let module = PyImport_AddModule("_crab_runner"),
              let dict = PyModule_GetDict(module) else {
            return capturePythonError() ?? "Failed to create _crab_runner module"
        }
        guard let res = PyRun_StringFlags(runnerSource, Py_file_input, dict, dict, nil) else {
            return capturePythonError() ?? "Failed to compile _crab_runner"
        }
        Py_DecRef(res)

        // Ensure bundled app_packages is on sys.path even if the interpreter
        // had already been initialized without PYTHONPATH.
        if let ensurePath = PyDict_GetItemString(dict, "_crab_ensure_path"),
           let pyPath = PyUnicode_FromString(appPath.path) {
            defer { Py_DecRef(pyPath) }
            if let callRes = PyObject_CallOneArg(ensurePath, pyPath) {
                Py_DecRef(callRes)
            } else {
                PyErr_Clear()
            }
        }
        return nil
    }

    /// Best-effort async exception injection to break out of a hung/timed-out
    /// script. Safe even if the script has already finished.
    private static func interruptActiveThread(for token: UUID) {
        let stillActive = withLock { activeRunToken == token && isInitialized && initError == nil }
        guard stillActive else { return }

        let gil = PyGILState_Ensure()
        defer { PyGILState_Release(gil) }
        guard let module = PyImport_AddModule("_crab_runner"),
              let dict = PyModule_GetDict(module),
              let tidObj = PyDict_GetItemString(dict, "_ACTIVE_TID"),
              let excObj = PyDict_GetItemString(dict, "_TIMEOUT_EXC") else {
            PyErr_Clear()
            return
        }
        let tid = PyLong_AsUnsignedLong(tidObj)
        if PyErr_Occurred() != nil {
            PyErr_Clear()
            return
        }
        if tid != 0 {
            _ = PyThreadState_SetAsyncExc(tid, excObj)
        }
    }

    // MARK: - Execution

    private static func execute(scratch: URL) -> ScriptRunResult {
        let gil = PyGILState_Ensure()
        var invokeError: String?
        if let module = PyImport_AddModule("_crab_runner"),
           let dict = PyModule_GetDict(module),
           let runFn = PyDict_GetItemString(dict, "_crab_run"),
           let arg = PyUnicode_FromString(scratch.path) {
            defer { Py_DecRef(arg) }
            if let result = PyObject_CallOneArg(runFn, arg) {
                Py_DecRef(result)
            } else {
                invokeError = capturePythonError() ?? "Python runner raised an unhandled exception"
            }
        } else {
            invokeError = capturePythonError() ?? "_crab_runner._crab_run is unavailable"
        }
        PyGILState_Release(gil)

        func read(_ name: String) -> String {
            guard let data = try? Data(contentsOf: scratch.appendingPathComponent(name)) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }

        let stdout = read("stdout")
        var stderr = read("stderr")
        if let invokeError {
            if !stderr.isEmpty { stderr += "\n" }
            stderr += invokeError
            return ScriptRunResult(exitCode: 1, stdout: stdout, stderr: stderr)
        }
        let exitText = read("exit").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let exitCode = Int32(exitText) else {
            if !stderr.isEmpty { stderr += "\n" }
            stderr += "runner produced no exit status"
            return ScriptRunResult(exitCode: 1, stdout: stdout, stderr: stderr)
        }
        return ScriptRunResult(exitCode: exitCode, stdout: stdout, stderr: stderr)
    }

    /// Fetches and clears the active CPython exception as a readable string.
    /// Must be called with the GIL held.
    private static func capturePythonError() -> String? {
        guard PyErr_Occurred() != nil else { return nil }
        var ptype: UnsafeMutablePointer<PyObject>?
        var pvalue: UnsafeMutablePointer<PyObject>?
        var ptraceback: UnsafeMutablePointer<PyObject>?
        PyErr_Fetch(&ptype, &pvalue, &ptraceback)
        PyErr_NormalizeException(&ptype, &pvalue, &ptraceback)
        defer {
            Py_DecRef(ptype)
            Py_DecRef(pvalue)
            Py_DecRef(ptraceback)
            PyErr_Clear()
        }
        let target = pvalue ?? ptype
        guard let target, let strObj = PyObject_Str(target) else { return nil }
        defer { Py_DecRef(strObj) }
        guard let cstr = PyUnicode_AsUTF8(strObj) else { return nil }
        let msg = String(cString: cstr)
        if let ptype, let nameObj = PyObject_GetAttrString(ptype, "__name__") {
            defer { Py_DecRef(nameObj) }
            if let cname = PyUnicode_AsUTF8(nameObj) {
                return "\(String(cString: cname)): \(msg)"
            }
        }
        return msg
    }

    /// Thread-safe one-shot wrapper around `CheckedContinuation` so timeout,
    /// cancellation, and normal completion can race without double-resuming.
    private final class ContinuationGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<ScriptRunResult, Error>?
        private var pendingOutcome: Result<ScriptRunResult, Error>?
        private var finished = false

        func install(_ c: CheckedContinuation<ScriptRunResult, Error>) {
            let outcome: Result<ScriptRunResult, Error>? = {
                lock.lock(); defer { lock.unlock() }
                if let pending = pendingOutcome {
                    pendingOutcome = nil
                    return pending
                }
                continuation = c
                return nil
            }()
            if let outcome {
                c.resume(with: outcome)
            }
        }

        @discardableResult
        func resume(returning value: ScriptRunResult) -> Bool {
            resume(with: .success(value))
        }

        @discardableResult
        func resume(throwing error: Error) -> Bool {
            resume(with: .failure(error))
        }

        private func resume(with result: Result<ScriptRunResult, Error>) -> Bool {
            let (c, didWin): (CheckedContinuation<ScriptRunResult, Error>?, Bool) = {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return (nil, false) }
                finished = true
                if let existing = continuation {
                    continuation = nil
                    return (existing, true)
                }
                pendingOutcome = result
                return (nil, true)
            }()
            c?.resume(with: result)
            return didWin
        }
    }

    /// In-memory Python harness executed via `PyObject_CallOneArg`.
    private static let runnerSource = """
    import json, os, runpy, sys, threading, traceback

    _ACTIVE_TID = None
    _TIMEOUT_EXC = TimeoutError

    def _crab_ensure_path(path):
        if path and path not in sys.path:
            sys.path.insert(0, path)

    def _is_under(path, roots):
        try:
            real = os.path.realpath(path)
        except OSError:
            return False
        for r in roots:
            if real == r or real.startswith(r + os.sep):
                return True
        return False

    def _crab_run(scratch_dir):
        global _ACTIVE_TID
        with open(os.path.join(scratch_dir, 'request.json'), encoding='utf-8') as _rf:
            _req = json.load(_rf)
        _script = _req['script']
        _cwd = _req['cwd']
        _argv = _req.get('argv') or []
        _env = _req.get('env') or {}

        _orig_cwd = os.getcwd()
        _orig_argv = sys.argv[:]
        _orig_path = sys.path[:]
        _orig_stdout, _orig_stderr = sys.stdout, sys.stderr
        _orig_env = dict(os.environ)
        _orig_modules = set(sys.modules.keys())

        _roots = []
        for _p in (_cwd, os.path.dirname(_script)):
            if _p:
                try:
                    _roots.append(os.path.realpath(_p))
                except OSError:
                    pass

        _out = open(os.path.join(scratch_dir, 'stdout'), 'w', encoding='utf-8')
        _err = open(os.path.join(scratch_dir, 'stderr'), 'w', encoding='utf-8')
        _exit = 0
        _ACTIVE_TID = threading.get_ident()
        try:
            os.chdir(_cwd)
            for _k, _v in _env.items():
                os.environ[str(_k)] = str(_v)
            sys.argv = [_script] + list(_argv)
            sys.stdout, sys.stderr = _out, _err
            runpy.run_path(_script, run_name='__main__')
        except SystemExit as _e:
            _c = _e.code
            if _c is None:
                _exit = 0
            elif isinstance(_c, bool):
                _exit = 1 if _c else 0
            elif isinstance(_c, int):
                _exit = _c
            else:
                print(_c, file=sys.stderr)
                _exit = 1
        except BaseException:
            traceback.print_exc(file=sys.stderr)
            _exit = 1
        finally:
            _ACTIVE_TID = None
            sys.stdout, sys.stderr = _orig_stdout, _orig_stderr
            try:
                _out.flush()
                _out.close()
            except Exception:
                pass
            try:
                _err.flush()
                _err.close()
            except Exception:
                pass
            sys.argv[:] = _orig_argv
            sys.path[:] = _orig_path
            try:
                os.chdir(_orig_cwd)
            except OSError:
                pass
            for _k in list(os.environ.keys()):
                if _k not in _orig_env:
                    os.environ.pop(_k, None)
            for _k, _v in _orig_env.items():
                if os.environ.get(_k) != _v:
                    os.environ[_k] = _v
            for _name in list(sys.modules.keys()):
                if _name in _orig_modules:
                    continue
                _mod = sys.modules.get(_name)
                _mfile = getattr(_mod, '__file__', None)
                if _mfile and _is_under(_mfile, _roots):
                    sys.modules.pop(_name, None)
            with open(os.path.join(scratch_dir, 'exit'), 'w', encoding='utf-8') as _f:
                _f.write(str(_exit))
    """
}
#else
final class PythonScriptRunner: ScriptRunner, @unchecked Sendable {
    init?(pythonHome: URL, appPath: URL) { nil }
    func run(
        scriptPath: String, arguments: [String], workingDirectory: String,
        environment: [String: String], timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        throw ScriptRunnerError.runtimeUnavailable
    }
}
#endif
