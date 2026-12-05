#!/usr/bin/env python3
"""Time a small synthetic Hindsight workload in a fresh, named scratch bank."""

import argparse
import ipaddress
import json
import os
import re
import statistics
import sys
import time
import uuid
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener


# Common words, rather than codes, avoid measuring the LLM's spelling of opaque IDs.
FIXTURES = (
    ("Atlas Park", "copper lantern"),
    ("Brindle Park", "marble fountain"),
    ("Clover Park", "granite sundial"),
    ("Dovetail Park", "wooden windmill"),
    ("Ember Park", "bronze telescope"),
)


class BenchmarkError(Exception):
    pass


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Never forward the bearer key or silently change the target/method.
        return None


OPENER = build_opener(NoRedirect())


def request_json(base_url, path, method, payload, key, timeout, label):
    headers = {"Accept": "application/json"}
    if key is not None:
        headers["Authorization"] = f"Bearer {key}"
    body = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(payload).encode()
    request = Request(base_url + path, data=body, headers=headers, method=method)
    start = time.perf_counter()
    try:
        with OPENER.open(request, timeout=timeout) as response:
            data = response.read()
        seconds = time.perf_counter() - start
        result = json.loads(data)
    except HTTPError as exc:
        exc.close()
        raise BenchmarkError(f"{label}: HTTP {exc.code}") from None
    except (URLError, OSError, ValueError) as exc:
        # No URLs, headers, or response bodies in diagnostics.
        raise BenchmarkError(f"{label}: {type(exc).__name__}") from None
    if not isinstance(result, dict):
        raise BenchmarkError(f"{label}: expected a JSON object")
    return result, seconds


def parse_base_url(value):
    try:
        url = urlsplit(value)
        _ = url.port  # Reject malformed ports before issuing requests.
    except ValueError:
        raise BenchmarkError("expected a valid HTTP(S) base URL") from None
    if (url.scheme not in ("https", "http") or not url.hostname or url.username is not None
            or "?" in value or "#" in value or any(c.isspace() for c in value)):
        raise BenchmarkError("expected an HTTP(S) base URL without credentials, query or fragment")
    return url


def is_loopback(hostname):
    if hostname == "localhost":
        return True
    try:
        return ipaddress.ip_address(hostname).is_loopback
    except ValueError:
        return False


def ollama_sample(base_url):
    try:
        result, _ = request_json(base_url, "/api/ps", "GET", None, None, 5, "Ollama /api/ps")
        models = result.get("models")
        if not isinstance(models, list):
            raise BenchmarkError("Ollama /api/ps: expected a model list")
        return {"models": [{field: model[field] for field in ("name", "size_vram", "context_length")
                            if field in model} for model in models if isinstance(model, dict)]}
    except BenchmarkError as exc:
        # Optional read-only telemetry should not prevent the Hindsight workload.
        return {"error": str(exc)}


def contains_fact(text, fact):
    return isinstance(text, str) and re.search(rf"\b{re.escape(fact)}\b", " ".join(text.split()), re.I)


def measured_sample(seconds, result):
    sample = {"seconds": seconds}
    usage = result.get("usage")
    if isinstance(usage, dict):
        tokens = {name: usage[name] for name in ("input_tokens", "output_tokens", "total_tokens")
                  if type(usage.get(name)) is int and usage[name] >= 0}
        if tokens:
            sample["usage"] = tokens
    return sample


def summarize(samples):
    times = [sample["seconds"] for sample in samples]
    return {"samples": samples, "p50_seconds": statistics.median(times), "max_seconds": max(times)}


def benchmark(base_url, key, bank, sample_count, reflect_count, timeout):
    root = f"/v1/default/banks/{bank}"
    request_json(base_url, root, "PUT", {"enable_observations": False}, key, timeout, "create bank")
    operations = {}
    for operation, endpoint, fixtures in (
        ("retain", "/memories", FIXTURES[:sample_count]),
        ("recall", "/memories/recall", FIXTURES[:sample_count]),
        ("reflect", "/reflect", FIXTURES[:reflect_count]),
    ):
        samples = []
        for index, (name, fact) in enumerate(fixtures, 1):
            label = f"{operation} {index}"
            if operation == "retain":
                payload = {"items": [{"content": f"{name}'s landmark is the {fact}."}], "async": False}
            else:
                payload = {"query": f"What is the landmark in {name}?", "budget": "low", "max_tokens": 256}
            result, seconds = request_json(base_url, root + endpoint, "POST", payload, key, timeout, label)
            if operation == "retain":
                if result.get("success") is not True or result.get("items_count") != 1 or result.get("async") is not False:
                    raise BenchmarkError(f"{label}: expected one successful synchronous retain")
            elif operation == "recall":
                results = result.get("results")
                if not isinstance(results, list) or not any(
                    contains_fact(hit.get("text"), fact) for hit in results if isinstance(hit, dict)
                ):
                    raise BenchmarkError(f"{label}: expected landmark {fact!r} not found in recall hits")
            elif not contains_fact(result.get("text"), fact):
                raise BenchmarkError(f"{label}: expected landmark {fact!r} not found in reflect answer")
            samples.append(measured_sample(seconds, result))
        operations[operation] = summarize(samples)
    return {"bank_id": bank, "operations": operations}


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=(
        "Set HINDSIGHT_API_URL and HINDSIGHT_API_KEY in the environment. Use a disposable "
        "endpoint or an explicitly authorised test tenant. The scratch bank is left in place. "
        "Optionally set HINDSIGHT_BENCH_OLLAMA_URL to the Ollama base URL (without /v1) for "
        "read-only /api/ps snapshots before and after."
    ))
    parser.add_argument("--samples", type=int, choices=range(1, 6), default=5,
                        help="retain and recall samples each (default: 5)")
    parser.add_argument("--reflect-samples", type=int, choices=range(1, 4),
                        help="reflect samples, at most --samples (default: min(2, --samples))")
    parser.add_argument("--allow-http", action="store_true",
                        help="allow plaintext bearer auth outside loopback; use only on trusted test networks")
    args = parser.parse_args()
    reflect_count = args.reflect_samples or min(2, args.samples)
    if reflect_count > args.samples:
        parser.error("--reflect-samples must not exceed --samples")
    base_url = os.environ.get("HINDSIGHT_API_URL", "").rstrip("/")
    key = os.environ.get("HINDSIGHT_API_KEY")
    if not base_url or not key:
        parser.error("HINDSIGHT_API_URL and HINDSIGHT_API_KEY are required")
    ollama_url = os.environ.get("HINDSIGHT_BENCH_OLLAMA_URL", "").rstrip("/")
    try:
        url = parse_base_url(base_url)
        if url.scheme == "http" and not (is_loopback(url.hostname) or args.allow_http):
            raise BenchmarkError("HTTPS is required for non-loopback Hindsight URLs unless --allow-http is set")
        if ollama_url:
            parse_base_url(ollama_url)
    except BenchmarkError as exc:
        parser.error(str(exc))
    bank = f"hermes-bench-{uuid.uuid4().hex}"
    before = ollama_sample(ollama_url) if ollama_url else None
    try:
        report = benchmark(base_url, key, bank, args.samples, reflect_count, 90)
    except BenchmarkError as exc:
        print(f"{bank}: {exc}", file=sys.stderr)
        return 1
    if ollama_url:
        report["ollama_ps"] = {"before": before, "after": ollama_sample(ollama_url)}
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
