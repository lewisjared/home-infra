"""Exercise the benchmark CLI against a real loopback HTTP server."""

import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer


SCRIPT = Path(__file__).with_name("hindsight-benchmark.py")
KEY = "synthetic-test-bearer"


class BenchmarkTest(unittest.TestCase):
    def setUp(self):
        self.requests = []
        self.facts = {}
        self.bad_response = None
        test = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def do_GET(self):
                test.requests.append((self.command, self.path, self.headers["Authorization"], None))
                self.respond({"models": [{"name": "fixture-model", "size_vram": 3456,
                                          "context_length": 8192, "unexpected": KEY}]})

            def respond(self, data, status=200, location=None):
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                if location is not None:
                    self.send_header("Location", location)
                self.end_headers()
                self.wfile.write(json.dumps(data).encode())

            def handle_request(self):
                data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                test.requests.append((self.command, self.path, self.headers["Authorization"], data))
                if self.command == "PUT":
                    if test.bad_response == "redirect":
                        self.respond({"echoed": KEY}, 307, "/unexpected")
                        return
                    response = {}
                elif self.path.endswith("/memories"):
                    content = data["items"][0]["content"]
                    name, fact = content.split("'s landmark is the ")
                    test.facts[name] = fact.rstrip(".")
                    response = {"success": True, "items_count": 1, "async": False,
                                "usage": {"input_tokens": 12, "output_tokens": 3, "total_tokens": 15}}
                else:
                    name = next(name for name in test.facts if name in data["query"])
                    fact = test.facts[name]
                    if self.path.endswith("/recall"):
                        response = {"results": [{"text": f"{name}'s landmark is the {fact}."}]}
                        if test.bad_response == "recall":
                            response = {"results": [{"text": "No matching fact."}], "debug": fact}
                    else:
                        response = {"text": f"The landmark is the {fact.upper()}."}
                        if test.bad_response == "reflect":
                            response = {"text": "No matching fact.", "based_on": [{"text": fact}]}
                self.respond(response)

            do_PUT = do_POST = handle_request

        with_server = HTTPServer(("127.0.0.1", 0), Handler)
        self.addCleanup(with_server.server_close)
        thread = threading.Thread(target=with_server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(with_server.shutdown)
        self.url = f"http://127.0.0.1:{with_server.server_port}"

    def run_cli(self, *args, api_url=None, key: str | None = KEY, ollama_url=None):
        env = dict(os.environ, HINDSIGHT_API_URL=self.url if api_url is None else api_url)
        env.pop("HINDSIGHT_API_KEY", None)
        if key is not None:
            env["HINDSIGHT_API_KEY"] = key
        env.pop("HINDSIGHT_BENCH_OLLAMA_URL", None)
        if ollama_url is not None:
            env["HINDSIGHT_BENCH_OLLAMA_URL"] = ollama_url
        return subprocess.run([sys.executable, str(SCRIPT), *args], env=env,
                              capture_output=True, text=True, timeout=10, check=False)

    def test_default_run_reports_sequential_samples_for_new_scratch_bank(self):
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        bank = report["bank_id"]
        self.assertRegex(bank, r"^hermes-bench-[0-9a-f]{32}$")
        root = f"/v1/default/banks/{bank}"
        self.assertEqual([(method, path) for method, path, _, _ in self.requests],
                         [("PUT", root)] + [("POST", root + "/memories")] * 5
                         + [("POST", root + "/memories/recall")] * 5
                         + [("POST", root + "/reflect")] * 2)
        for _, path, authorization, payload in self.requests:
            self.assertEqual(authorization, f"Bearer {KEY}")
            if path.endswith("/memories"):
                self.assertIs(payload["async"], False)
                self.assertEqual(len(payload["items"]), 1)
            if "query" in payload:
                self.assertEqual(payload["budget"], "low")
                self.assertTrue(all(not re.search(re.escape(fact), payload["query"], re.I)
                                    for fact in self.facts.values()))
        for op, count in [("retain", 5), ("recall", 5), ("reflect", 2)]:
            aggregate = report["operations"][op]
            samples = aggregate["samples"]
            times = [sample["seconds"] for sample in samples]
            self.assertEqual(len(times), count)
            self.assertTrue(all(seconds > 0 for seconds in times))
            self.assertAlmostEqual(aggregate["p50_seconds"], statistics.median(times), places=6)
            self.assertEqual(aggregate["max_seconds"], max(times))
        self.assertEqual(report["operations"]["retain"]["samples"][0]["usage"]["total_tokens"], 15)
        self.assertNotIn("usage", report["operations"]["recall"]["samples"][0])
        self.assertNotIn(KEY, result.stdout + result.stderr)

    def test_fails_if_recall_does_not_return_the_fact(self):
        self.bad_response = "recall"
        result = self.run_cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("recall 1", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_fails_if_reflect_does_not_answer_with_the_fact(self):
        self.bad_response = "reflect"
        result = self.run_cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("reflect 1", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_refuses_redirects_without_leaking_the_key(self):
        self.bad_response = "redirect"
        result = self.run_cli()
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("create bank: HTTP 307", result.stderr)
        self.assertNotIn(KEY, result.stdout + result.stderr)
        self.assertEqual(len(self.requests), 1)

    def test_requires_the_environment_key_before_writing(self):
        result = self.run_cli(key=None)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("HINDSIGHT_API_KEY", result.stderr)
        self.assertEqual(self.requests, [])

    def test_refuses_non_loopback_http_before_writing(self):
        result = self.run_cli(api_url=self.url.replace("127.0.0.1", "0.0.0.0"))
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("HTTPS", result.stderr)
        self.assertEqual(self.requests, [])

    def test_samples_ollama_without_sending_hindsight_credentials(self):
        result = self.run_cli(ollama_url=self.url)
        self.assertEqual(result.returncode, 0, result.stderr)
        sample = {"models": [{"name": "fixture-model", "size_vram": 3456, "context_length": 8192}]}
        self.assertEqual(json.loads(result.stdout)["ollama_ps"], {"before": sample, "after": sample})
        self.assertEqual(self.requests[0], ("GET", "/api/ps", None, None))
        self.assertEqual(self.requests[-1], ("GET", "/api/ps", None, None))
        self.assertNotIn(KEY, result.stdout + result.stderr)

    def test_rejects_samples_over_the_workload_cap(self):
        result = self.run_cli("--samples", "6")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("choose from", result.stderr)
        self.assertEqual(self.requests, [])

    def test_accepts_a_smaller_workload(self):
        result = self.run_cli("--samples", "1", "--reflect-samples", "1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.requests), 4)
