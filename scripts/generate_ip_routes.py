#!/usr/bin/env python3
"""Generate TunGo tunnel routes from Hiddify's Russian IP rule set."""

import argparse
from bisect import bisect_left
import hashlib
import io
import ipaddress
import json
from pathlib import Path
import urllib.request
import zlib


URL = "https://raw.githubusercontent.com/hiddify/hiddify-geo/rule-set/country/geoip-ru.srs"
PRIORITY_URL = "https://raw.githubusercontent.com/hiddify/hiddify-geo/main/ru/ru-direct.json"
OUTPUT = Path(__file__).resolve().parents[1] / "vpn-backend/services/routing/ip_routes.json"
LIMIT = 4 << 20
# Allow room for the rest of VpnConfig and concurrent Binder calls. The Android
# test serializes both families as RouteInfo objects, not as JSON strings.
ANDROID_CAP = {4: 7000, 6: 2100}

# Local, shared, loopback, link-local, documentation, benchmark and reserved space.
EXCLUDE_V4 = (
    "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8",
    "169.254.0.0/16", "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24",
    "192.88.99.0/24", "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24",
    "203.0.113.0/24", "224.0.0.0/3",
)
EXCLUDE_V6 = ("2001:2::/48", "2001:db8::/32", "3fff::/20")


def read_ranges(data):
    # Only accept a single positive destination IP set in sing-box SRS v1.
    if len(data) > LIMIT or data[:4] != b"SRS\x01":
        raise ValueError("Invalid or unsupported SRS file")
    decoder = zlib.decompressobj()
    stream = io.BytesIO(decoder.decompress(data[4:], LIMIT))
    if not decoder.eof or decoder.unused_data or stream.read(4) != b"\x01\x00\x06\x01":
        raise ValueError("Expected one destination IP rule")

    def address():
        size = int.from_bytes(stream.read(1), "big")
        raw = stream.read(size)
        if size not in (4, 16) or len(raw) != size:
            raise ValueError("Invalid SRS address")
        return ipaddress.ip_address(raw)

    ranges = {4: [], 6: []}
    for _ in range(int.from_bytes(stream.read(8), "big")):
        start, end = address(), address()
        if start.version != end.version or start > end:
            raise ValueError("Invalid SRS range")
        ranges[start.version].append((start, end))
    if stream.read() != b"\xff\x00" or not all(ranges.values()):
        raise ValueError("Expected non-inverted IPv4 and IPv6 ranges")
    return ranges


def complement(space, exclusions, ranges):
    network = ipaddress.ip_network(space)
    start, last = network.network_address, network.broadcast_address
    skipped = [(n.network_address, n.broadcast_address)
               for n in map(ipaddress.ip_network, exclusions)]
    for lo, hi in sorted(ranges + skipped):
        if hi < start:
            continue
        if lo > last:
            break
        if start < lo:
            yield from ipaddress.summarize_address_range(start, lo - 1)
        if hi >= last:
            return
        start = hi + 1
    yield from ipaddress.summarize_address_range(start, last)


def generate(data):
    ranges = read_ranges(data)
    result = {}
    for v, space, exclusions in [(4, "0.0.0.0/0", EXCLUDE_V4), (6, "2000::/3", EXCLUDE_V6)]:
        routes = list(complement(space, exclusions, ranges[v]))
        if not routes or len(ranges[v]) < 1000:
            raise ValueError(f"Unexpectedly small IPv{v} rule set")
        result[f"TunnelRoutesV{v}"] = list(map(str, routes))
    return result


def android_routes(desktop, priority):
    services = [ipaddress.ip_network(cidr) for rule in json.loads(priority)["rules"]
                for cidr in rule.get("ip_cidr", [])]
    if not services:
        raise ValueError("Missing ru-direct service networks")
    result = {}
    for v, space, local in [(4, "0.0.0.0/0", EXCLUDE_V4), (6, "::/0", EXCLUDE_V6)]:
        # Only rank prefixes already excluded on desktop. Never introduce a
        # wider bypass by combining unrelated addresses into a supernet.
        candidates = list(complement(space, desktop[f"TunnelRoutesV{v}"], []))
        important = list(ipaddress.collapse_addresses(
            [n for n in services if n.version == v] + list(map(ipaddress.ip_network, local))))
        ends = [n.broadcast_address for n in important]

        def required(n):
            i = bisect_left(ends, n.network_address)
            return (v == 6 and n.prefixlen <= 3) or (i < len(important) and important[i].overlaps(n))

        ranked = sorted(candidates, key=lambda n: (not required(n), n.prefixlen))
        cap = ANDROID_CAP[v]
        minimum = sum(map(required, ranked))
        if minimum > cap:
            raise ValueError(f"IPv{v} priority routes exceed the Android budget")
        result[f"ExcludedRoutesV{v}"] = list(map(str, sorted(ranked[:cap])))

        # API 26–32 has no excludeRoute. Fit the inverse of a smaller subset
        # into the same budget, keeping local and service exceptions first.
        def legacy(count):
            return list(complement(space, ranked[:count], []))

        best = legacy(minimum)
        if len(best) > cap:
            raise ValueError(f"IPv{v} priority routes exceed the legacy Android budget")
        low, high = minimum + 1, min(cap, len(ranked))
        while low <= high:
            mid = (low + high) // 2
            routes = legacy(mid)
            if len(routes) <= cap:
                best, low = routes, mid + 1
            else:
                high = mid - 1
        result[f"TunnelRoutesV{v}"] = list(map(str, best))
    return result


def load(path, url):
    if path:
        return path.read_bytes()
    with urllib.request.urlopen(url, timeout=30) as response:
        data = response.read(LIMIT + 1)
    if len(data) > LIMIT:
        raise ValueError("Route source exceeds size limit")
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Local geoip-ru.srs instead of downloading")
    parser.add_argument("--priority", type=Path, help="Local ru-direct.json instead of downloading")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    args = parser.parse_args()
    data = load(args.source, URL)
    priority = load(args.priority, PRIORITY_URL)
    routes = generate(data)
    android = android_routes(routes, priority)
    if len(json.dumps(routes)) > 3 << 20:
        raise ValueError("Route list exceeds the tunnel session budget")
    print(f"Source SHA-256: {hashlib.sha256(data).hexdigest()}")
    print(f"Priority SHA-256: {hashlib.sha256(priority).hexdigest()}")
    android_output = args.output.with_name(args.output.stem + "_android.json")
    for output, preset in [(args.output, routes), (android_output, android)]:
        temp = output.with_suffix(".json.tmp")
        temp.write_text(json.dumps(preset, indent=2) + "\n", encoding="utf-8")
        temp.replace(output)
        for name, entries in preset.items():
            print(f"{output.name} {name}: {len(entries)}")


if __name__ == "__main__":
    main()
