#!/usr/bin/env python3
"""Generate and edit artwork with the OpenAI Images API (Python 3.9+)."""

from __future__ import annotations

import argparse
import base64
import binascii
from datetime import datetime, timezone
import hashlib
from http.client import HTTPException
import json
import os
from pathlib import Path
import re
import sys
import time
from urllib import error, request


API_BASE = "https://api.openai.com/v1"
MODELS = (
    "gpt-image-2.6-sunburst",
    "gpt-image-2.6-flare",
    "gpt-image-2.5-sunburst",
    "gpt-image-2.5-flare",
)
OUTPUT_FORMATS = {".png": "png", ".webp": "webp", ".jpg": "jpeg", ".jpeg": "jpeg"}
# Inline image URLs have a 20 MiB limit, including base64 encoding.
MAX_INPUT_BYTES = 15_000_000


class ImageError(Exception):
    pass


class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Never forward the Authorization header to a redirect destination.
        return None


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def positive_int(value: str) -> int:
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError("Must be greater than zero.")
    return number


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("generate", "edit"):
        sub = commands.add_parser(command, help="Create an image." if command == "generate" else "Edit an image or create from references.")
        sub.add_argument("--prompt", help="Instruction appended after any prompt files.")
        sub.add_argument("--prompt-file", type=Path, action="append", default=[], help="UTF-8 prompt file; repeat to combine files in order.")
        sub.add_argument("--out", type=Path, required=True, help="New .png, .webp, .jpg or .jpeg path; never overwritten.")
        sub.add_argument("--model", choices=MODELS, default=MODELS[0])
        sub.add_argument("--quality", choices=("low", "medium", "high", "xhigh", "max", "auto"), default="high")
        sub.add_argument("--size", default="1024x1024", help="WIDTHxHEIGHT, or auto (default: 1024x1024).")
        sub.add_argument("--background", choices=("transparent", "opaque", "auto"), default="transparent")
        sub.add_argument("--complexity", choices=("low", "medium", "high"), help="Planning effort for GPT Image 2.6; omitted by default.")
        sub.add_argument("--timeout", type=positive_int, default=600, help="HTTP timeout in seconds; requests are NEVER automatically retried.")
        sub.add_argument("--dry-run", action="store_true", help="Validate and print the request plan without a key, network access or file writes.")
        if command == "edit":
            sub.add_argument("--image", type=Path, action="append", required=True, help="First image: source; subsequent images: references. Repeat up to 16 times.")
            region = sub.add_mutually_exclusive_group()
            region.add_argument("--mask", type=Path, help="PNG mask matching the first image; transparent areas are editable.")
            region.add_argument("--markup", type=Path, help="Transparent PNG annotation overlay matching the first image.")
    return parser.parse_args()


def image_mime(data: bytes) -> str:
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if data.startswith(b"RIFF") and data[8:12] == b"WEBP":
        return "image/webp"
    raise ImageError("Expected a PNG, JPEG or WebP file (not KRA, SVG or a renamed file).")


def load_image(path: Path, png_only: bool = False) -> tuple[dict, dict]:
    path = path.expanduser().resolve(strict=True)
    if not path.is_file() or not 0 < path.stat().st_size <= MAX_INPUT_BYTES:
        raise ImageError(f"Input must be a nonempty file of at most 15 MB: {path}")
    data = path.read_bytes()
    mime = image_mime(data)
    if png_only and mime != "image/png":
        raise ImageError(f"Masks and markup must be PNG: {path}")
    reference = {"image_url": f"data:{mime};base64,{base64.b64encode(data).decode('ascii')}"}
    provenance = {"path": str(path), "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data), "mime": mime}
    return reference, provenance


def prepare(args: argparse.Namespace) -> tuple[dict, dict, Path, Path]:
    parts = [path.expanduser().read_text(encoding="utf-8").strip() for path in args.prompt_file]
    if args.prompt:
        parts.append(args.prompt.strip())
    prompt = "\n\n".join(part for part in parts if part)
    if not 0 < len(prompt) <= 32000:
        raise ImageError("Provide --prompt and/or --prompt-file, totaling 1–32000 characters.")
    output = args.out.expanduser().absolute()
    metadata = output.with_name(output.name + ".json")
    output_format = OUTPUT_FORMATS.get(output.suffix.lower())
    if output_format is None:
        raise ImageError("--out must end in .png, .webp, .jpg or .jpeg.")
    for path in (output, metadata):
        if path.exists() or path.is_symlink():
            raise ImageError(f"Refusing to overwrite {path}. Choose a new versioned filename.")
    if output_format == "jpeg" and args.background == "transparent":
        raise ImageError("JPEG cannot be transparent. Use .png/.webp or --background opaque.")
    if args.size != "auto":
        match = re.fullmatch(r"([1-9][0-9]*)x([1-9][0-9]*)", args.size)
        if not match:
            raise ImageError("--size must be WIDTHxHEIGHT, e.g. 1024x1024, or auto.")
        width, height = map(int, match.groups())
        if (width % 16 or height % 16 or max(width, height) > 3840
                or max(width, height) > 3 * min(width, height)
                or not 655360 <= width * height <= 8294400):
            raise ImageError("Size must use multiples of 16, 655360–8294400 pixels, a maximum edge of 3840 and an aspect ratio no greater than 3:1.")
    params = {"model": args.model, "prompt": prompt, "n": 1, "size": args.size,
              "quality": args.quality, "background": args.background, "output_format": output_format}
    if args.complexity:
        if not args.model.startswith("gpt-image-2.6-"):
            raise ImageError("This CLI exposes --complexity only for GPT Image 2.6.")
        params["complexity"] = args.complexity
    payload = dict(params)
    sources: dict = {}
    endpoint = "/images/generations"
    if args.command == "edit":
        if len(args.image) > 16:
            raise ImageError("At most 16 input images are supported.")
        inputs = [load_image(path) for path in args.image]
        payload["images"] = [item[0] for item in inputs]
        sources["images"] = [item[1] for item in inputs]
        for kind in ("mask", "markup"):
            path = getattr(args, kind)
            if path is not None:
                payload[kind], sources[kind] = load_image(path, png_only=True)
        endpoint = "/images/edits"
    record = {"status": "dry_run" if args.dry_run else "prepared", "started_at": utc_now(),
              "command": args.command, "endpoint": API_BASE + endpoint, "parameters": params,
              "sources": sources, "output": str(output), "metadata": str(metadata),
              "timeout_seconds": args.timeout}
    return payload, record, output, metadata


def redact(message: str, key: str) -> str:
    if key:
        message = message.replace(key, "[REDACTED]")
    return re.sub(r"\bsk-[A-Za-z0-9_.*-]+", "[REDACTED]", message)


def call_api(endpoint: str, payload: dict, key: str, timeout: int) -> tuple[dict, str | None]:
    req = request.Request(endpoint, data=json.dumps(payload).encode("utf-8"), method="POST",
                          headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json",
                                   "User-Agent": "openai-image-cli/1"})
    try:
        with request.build_opener(NoRedirect()).open(req, timeout=timeout) as response:
            request_id = response.headers.get("x-request-id")
            try:
                result = json.load(response)
            except ValueError:
                raise ImageError(f"API returned invalid JSON (request ID: {request_id or 'unknown'}). No retry was made; check billing before repeating the request.") from None
    except error.HTTPError as exc:
        request_id = exc.headers.get("x-request-id")
        message = "Authentication failed; check OPENAI_API_KEY."
        if exc.code != 401:
            raw = exc.read(8192).decode("utf-8", errors="replace")
            try:
                message = json.loads(raw)["error"]["message"]
            except (ValueError, KeyError, TypeError):
                message = "Request rejected. Check API access, billing, model availability and parameters."
        raise ImageError(f"HTTP {exc.code}: {redact(str(message), key)} (request ID: {request_id or 'unknown'}). No retry was made.") from None
    except (error.URLError, TimeoutError, OSError, HTTPException) as exc:
        raise ImageError(f"Network error: {redact(str(exc), key)}. No retry was made; the server may still have processed and billed the request.") from None
    if not isinstance(result, dict):
        raise ImageError("Unexpected API response; no retry was made.")
    return result, request_id


def write_record(handle, record: dict) -> None:
    handle.seek(0)
    json.dump(record, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
    handle.truncate()
    handle.flush()


def run(args: argparse.Namespace) -> None:
    payload, record, output, metadata = prepare(args)
    if args.dry_run:
        print(json.dumps(record, ensure_ascii=False, indent=2))
        return
    key = os.environ.get("OPENAI_API_KEY", "").strip()
    if not key:
        raise ImageError("Set OPENAI_API_KEY in the environment. Do not put the key in prompts or command-line arguments.")
    output.parent.mkdir(parents=True, exist_ok=True)
    # Reserve both names and check write access BEFORE the paid request.
    image_file = output.open("xb")
    try:
        record_file = metadata.open("x", encoding="utf-8")
    except OSError:
        image_file.close()
        output.unlink()  # Only the empty file exclusively created just above.
        raise
    started = time.monotonic()
    saved = False
    try:
        with image_file, record_file:
            record["status"] = "request_started"
            write_record(record_file, record)
            print(f"Sending ONE paid {args.command} request: {args.model}, {args.quality}, {args.size}.", flush=True)
            print(f"Result: {output}\nMetadata: {metadata}\nAutomatic retries: disabled.", flush=True)
            try:
                response, request_id = call_api(record["endpoint"], payload, key, args.timeout)
                record["request_id"] = request_id
                # Keep token usage and returned settings, never raw image data or credentials.
                record["response"] = {name: response[name] for name in
                                      ("created", "background", "output_format", "quality", "size", "usage")
                                      if name in response}
                write_record(record_file, record)
                images = response.get("data")
                if not isinstance(images, list) or len(images) != 1 or not isinstance(images[0], dict):
                    raise ImageError("API did not return exactly one image; no retry was made.")
                encoded = images[0].get("b64_json")
                if not isinstance(encoded, str) or not encoded:
                    raise ImageError("API did not return a base64 image; no retry was made.")
                try:
                    data = base64.b64decode(encoded, validate=True)
                except (binascii.Error, ValueError):
                    raise ImageError("Invalid base64 image in the API response; no retry was made.") from None
                expected_mime = "image/" + payload["output_format"]
                if image_mime(data) != expected_mime:
                    raise ImageError("API returned an unexpected image format; no retry was made.")
                image_file.write(data)
                image_file.flush()
                saved = True
                record["status"] = "succeeded"
                record["output_sha256"] = hashlib.sha256(data).hexdigest()
                record["output_bytes"] = len(data)
            except (ImageError, OSError, ValueError, KeyboardInterrupt) as exc:
                record["status"] = "interrupted" if isinstance(exc, KeyboardInterrupt) else "failed"
                record["error"] = redact(str(exc), key)
                raise
            finally:
                record["finished_at"] = utc_now()
                record["elapsed_seconds"] = round(time.monotonic() - started, 3)
                write_record(record_file, record)
    finally:
        if not saved and output.stat().st_size == 0:
            output.unlink()  # Remove only our own empty reserved image, not the request record.
    print(f"Saved {output}")
    usage = record["response"].get("usage")
    if usage is not None:
        print("Usage: " + json.dumps(usage, ensure_ascii=False))


def main() -> int:
    args = parse_args()
    try:
        run(args)
    except KeyboardInterrupt:
        print("Interrupted. A submitted request may still be billed; inspect the metadata before retrying.", file=sys.stderr)
        return 130
    except (ImageError, OSError, ValueError) as exc:
        print("Error: " + redact(str(exc), os.environ.get("OPENAI_API_KEY", "").strip()), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
