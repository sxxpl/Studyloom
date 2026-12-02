import Foundation
import WebKit

@MainActor
final class JavaScriptRunner: NSObject, WKNavigationDelegate, CodeRunner {
    private var webView: WKWebView?
    private var loading: CheckedContinuation<Void, Error>?

    func check(_ source: String, tests: [CodeTest]) async -> CodeCheckResult {
        guard (1...5).contains(tests.count), tests.allSatisfy({ $0.output.utf8.count <= 4_096 }) else {
            return .error("Тесты превышают лимиты тренажёра.")
        }
        for (index, test) in tests.enumerated() {
            switch await run(source, input: test.input) {
            case .success(let output):
                if !test.matches(output) {
                    return .mismatch(test: index + 1, input: test.input, expected: test.output, actual: output)
                }
            case .failure(let failure):
                return failure.checkResult
            }
        }
        return .passed(tests.count)
    }

    func run(_ source: String, input: String) async -> CodeRunResult {
        guard source.utf8.count <= 16_384, input.utf8.count <= 4_096 else {
            return .failure(.runner("Код или ввод превышают лимиты тренажёра."))
        }

        do {
            let webView = try await prepare()
            try Task.checkCancellation()
            let reply = try await webView.callAsyncJavaScript(
                Self.runTest,
                arguments: ["source": source, "input": input, "workerSource": Self.workerSource],
                contentWorld: .page
            )
            guard let report = reply as? [String: Any], let status = report["status"] as? String else {
                return .failure(.runner("Тренажёр не получил результат. Попробуйте ещё раз."))
            }

            switch status {
            case "timeout":
                return .failure(.execution("Запуск занял больше двух секунд. Проверьте условия выхода из циклов."))
            case "error":
                return .failure(.execution(report["message"] as? String ?? "Проверьте код и запустите его снова."))
            case "syntaxError":
                return .failure(.compilation(report["message"] as? String ?? "Проверьте синтаксис кода."))
            case "success":
                guard report["truncated"] as? Bool != true else {
                    return .failure(.execution("Программа превысила лимит вывода."))
                }
                return .success(report["output"] as? String ?? "")
            default:
                return .failure(.runner("Тренажёр вернул неожиданный результат."))
            }
        } catch {
            return .failure(.runner("Не удалось запустить JavaScript. Попробуйте ещё раз."))
        }
    }

    private func prepare() async throws -> WKWebView {
        if let webView { return webView }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        self.webView = webView

        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            webView.loadHTMLString(Self.document, baseURL: nil)
        }
        return webView
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading?.resume()
        loading = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failLoad(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failLoad(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failLoad(CourseIssue("Процесс тренажёра завершился."))
    }

    private func failLoad(_ error: Error) {
        loading?.resume(throwing: error)
        loading = nil
        webView = nil
    }

    private static let document = """
    <!doctype html>
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-eval'; worker-src blob:; connect-src 'none'">
    """

    private static let runTest = """
    return await new Promise((resolve) => {
        const url = URL.createObjectURL(new Blob([workerSource], { type: 'text/javascript' }));
        let worker;
        let channel;
        let timer;
        const finish = (result) => {
            clearTimeout(timer);
            channel?.port1.close();
            worker?.terminate();
            URL.revokeObjectURL(url);
            resolve(result);
        };
        try {
            worker = new Worker(url);
            channel = new MessageChannel();
            channel.port1.onmessage = ({ data }) => finish(data);
            worker.onerror = () => finish({ status: 'error', message: 'Не удалось запустить учебную среду.' });
            timer = setTimeout(() => finish({ status: 'timeout' }), 2000);
            worker.postMessage({ source, input, port: channel.port2 }, [channel.port2]);
        } catch {
            finish({ status: 'error', message: 'Не удалось открыть учебную среду.' });
        }
    });
    """

    private static let workerSource = #"""
    self.onmessage = ({ data: { source, input, port } }) => {
        self.onmessage = null;
        const reply = port.postMessage.bind(port);
        const toText = String;
        const limit = 8192;
        let output = '';
        let truncated = false;
        let hasLine = false;

        for (const name of ['Worker', 'SharedWorker', 'WebSocket', 'fetch', 'XMLHttpRequest',
                            'EventSource', 'WebTransport', 'importScripts', 'BroadcastChannel',
                            'indexedDB', 'caches']) {
            Object.defineProperty(self, name, { value: undefined });
        }

        const print = (...values) => {
            for (let i = 0; i < values.length || i === 0; i++) {
                const text = (i ? ' ' : hasLine ? '\n' : '') + (i < values.length ? toText(values[i]) : '');
                if (output.length + text.length > limit) truncated = true;
                output += text.slice(0, limit - output.length);
            }
            hasLine = true;
        };

        let program;
        try {
            program = new Function('input', 'console', '"use strict";\n' + source);
        } catch (error) {
            reply({ status: 'syntaxError', message: toText(error).slice(0, 500) });
            return;
        }

        try {
            const console = Object.freeze({ log: print, info: print, warn: print, error: print });
            program(input, console);
            reply({ status: 'success', output, truncated });
        } catch (error) {
            reply({ status: 'error', message: toText(error).slice(0, 500) });
        }
    };
    """#
}
