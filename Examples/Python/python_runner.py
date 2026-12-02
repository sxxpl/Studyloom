"""Local Studyloom runner for the introductory Python exercises."""

import argparse
import ast
import io
import json
import operator
import resource
import subprocess
import sys
import tempfile
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


RUNTIME = "python-demo"
OUTPUT_LIMIT = 8192
REQUEST_LIMIT = 96 * 1024
FUNCTIONS = {"input": input, "int": int, "print": print}
OPERATORS = {"Add": operator.add, "Sub": operator.sub, "Mult": operator.mul,
             "FloorDiv": operator.floordiv, "Mod": operator.mod}
ALLOWED_NODES = (
    ast.Module, ast.Assign, ast.Expr, ast.Name, ast.Store, ast.Load, ast.Constant,
    ast.Call, ast.BinOp, ast.UnaryOp, ast.Add, ast.Sub, ast.Mult, ast.FloorDiv, ast.Mod, ast.UAdd, ast.USub,
)


def calculate(operation, left, right):
    if type(left) is not int or type(right) is not int:
        raise ValueError("Для вычислений нужны целые числа. Преобразуй ввод через int().")
    result = OPERATORS[operation](left, right)
    if result.bit_length() > 4096:
        raise ValueError("Слишком большое число для учебного раннера.")
    return result


class CheckedArithmetic(ast.NodeTransformer):
    def visit_BinOp(self, node):
        self.generic_visit(node)
        return ast.copy_location(ast.Call(
            func=ast.Name(id="_studyloom_calculate", ctx=ast.Load()),
            args=[ast.Constant(type(node.op).__name__), node.left, node.right], keywords=[],
        ), node)


def compile_lesson(source):
    tree = ast.parse(source, filename="<упражнение>")
    nodes = list(ast.walk(tree))
    if len(nodes) > 160:
        raise SyntaxError("Программа слишком длинная для учебного раннера.")
    for node in nodes:
        if not isinstance(node, ALLOWED_NODES):
            raise SyntaxError(f"Эта конструкция недоступна в примере: {type(node).__name__}.")
        if isinstance(node, ast.Call) and (
            not isinstance(node.func, ast.Name) or node.func.id not in FUNCTIONS or node.keywords
        ):
            raise SyntaxError("В этом примере доступны input(), int() и print().")
        if isinstance(node, ast.Name) and node.id.startswith("_"):
            raise SyntaxError("Имя переменной должно начинаться с буквы.")
        if isinstance(node, ast.Constant) and (type(node.value) is not int or node.value.bit_length() > 4096):
            raise SyntaxError("В этом примере используются только целочисленные литералы.")
    checked = CheckedArithmetic().visit(tree)
    return compile(ast.fix_missing_locations(checked), "<упражнение>", "exec")


def worker():
    resource.setrlimit(resource.RLIMIT_FSIZE, (OUTPUT_LIMIT + 1, OUTPUT_LIMIT + 1))
    source, test_input = json.load(sys.stdin)
    sys.stdin = io.StringIO(test_input)
    try:
        program = compile_lesson(source)
    except (SyntaxError, ValueError, RecursionError) as error:
        print(getattr(error, "msg", str(error)), file=sys.stderr)
        return 2
    try:
        exec(program, {"__builtins__": FUNCTIONS, "_studyloom_calculate": calculate})
    except Exception as error:
        print(f"{type(error).__name__}: {error}", file=sys.stderr)
        return 1
    return 0


def run_test(source, test_input):
    command = [sys.executable, "-I", "-S", "-B", "-X", "utf8", str(Path(__file__).resolve()), "--worker"]
    with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
        try:
            result = subprocess.run(command, input=json.dumps([source, test_input]).encode(),
                                    stdout=output, stderr=errors, timeout=3, check=False)
        except subprocess.TimeoutExpired:
            return {"status": "runtime_error", "message": "Превышено время выполнения."}
        output.seek(0)
        errors.seek(0)
        stdout, stderr = output.read(OUTPUT_LIMIT + 1), errors.read(OUTPUT_LIMIT + 1)
    if max(len(stdout), len(stderr)) > OUTPUT_LIMIT:
        return {"status": "runtime_error", "message": "Программа превысила лимит вывода."}
    if result.returncode:
        status = "compile_error" if result.returncode == 2 else "runtime_error"
        return {"status": status, "message": stderr.decode("utf-8", errors="replace").strip() or "Python завершился с ошибкой."}
    return {"status": "ok", "output": stdout.decode("utf-8")}


class RunnerHandler(BaseHTTPRequestHandler):
    timeout = 5

    def do_POST(self):
        if self.path != "/check":
            self.send_error(404)
            return
        if self.headers.get_content_type() != "application/json" or self.headers.get("Origin"):
            self.send_error(415)
            return
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 < size <= REQUEST_LIMIT:
                raise ValueError
            data = json.loads(self.rfile.read(size))
            if not isinstance(data, dict) or data.get("version") != 1 or data.get("runtime") != RUNTIME:
                raise ValueError
            source, inputs = data.get("source"), data.get("inputs")
            if not isinstance(source, str) or len(source.encode()) > 16384 or not isinstance(inputs, list):
                raise ValueError
            if not 1 <= len(inputs) <= 5 or any(not isinstance(value, str) or len(value.encode()) > 4096 for value in inputs):
                raise ValueError
        except (ValueError, RecursionError):
            self.send_error(400)
            return

        outputs = []
        for test_input in inputs:
            result = run_test(source, test_input)
            if result["status"] != "ok":
                self.reply(result)
                return
            outputs.append(result["output"])
        self.reply({"status": "ok", "outputs": outputs})

    def reply(self, body):
        payload = json.dumps({"version": 1, **body}, ensure_ascii=False).encode()
        if len(payload) > 96 * 1024:
            payload = json.dumps({"version": 1, "status": "runtime_error",
                                  "message": "Общий объём вывода превышает 96 КБ."}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    if sys.argv[1:] == ["--worker"]:
        sys.exit(worker())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    with HTTPServer(("127.0.0.1", args.port), RunnerHandler) as server:
        print(f"Studyloom · {RUNTIME} · http://127.0.0.1:{server.server_port}/check", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
