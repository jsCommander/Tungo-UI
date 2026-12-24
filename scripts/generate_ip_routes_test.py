import ipaddress
import json
import unittest
import zlib

from generate_ip_routes import ANDROID_CAP, OUTPUT, complement, read_ranges


class RouteGenerationTest(unittest.TestCase):
    def test_mobile_lists_never_bypass_desktop_tunnel_destinations(self):
        desktop = json.loads(OUTPUT.read_text())
        mobile = json.loads(OUTPUT.with_name("ip_routes_android.json").read_text())
        for v, space in [(4, "0.0.0.0/0"), (6, "::/0")]:
            key = f"TunnelRoutesV{v}"
            allowed = list(complement(space, desktop[key], []))
            excluded = list(map(ipaddress.ip_network, mobile[f"ExcludedRoutesV{v}"]))
            self.assertLessEqual(len(excluded), ANDROID_CAP[v])
            self.assertLessEqual(len(mobile[key]), ANDROID_CAP[v])
            self.assertTrue(set(excluded) <= set(allowed))
            legacy = list(complement(space, mobile[key], []))
            self.assertTrue(set(legacy) <= set(excluded))
            for value in (["10.0.0.1", "77.88.8.8", "5.255.250.1"] if v == 4 else
                          ["fe80::1", "2a02:6b8:215::1"]):
                address = ipaddress.ip_address(value)
                self.assertTrue(any(address in prefix for prefix in legacy), value)

    def test_complement_clips_and_merges_exclusions(self):
        ranges = [
            (ipaddress.ip_address(a), ipaddress.ip_address(b))
            for a, b in [
                ("1.0.0.14", "1.0.0.25"),
                ("0.255.255.255", "1.0.0.1"),
                ("1.0.0.6", "1.0.0.9"),
                ("1.0.0.7", "1.0.0.7"),
            ]
        ]
        routes = complement("1.0.0.0/28", ["1.0.0.4/30"], ranges)
        self.assertEqual(list(map(str, routes)), ["1.0.0.2/31", "1.0.0.10/31", "1.0.0.12/31"])

    def test_srs_requires_positive_complete_rule(self):
        body = b"\x01\x00\x06\x01" + (2).to_bytes(8, "big")
        for value in ("77.88.8.8", "2a02:6b8::2"):
            raw = ipaddress.ip_address(value).packed
            body += (bytes([len(raw)]) + raw) * 2
        data = b"SRS\x01" + zlib.compress(body + b"\xff\x00")
        self.assertEqual(read_ranges(data)[6][0][0], ipaddress.ip_address("2a02:6b8::2"))
        for bad in (data[:-1], data + b"x", b"SRS\x01" + zlib.compress(body + b"\xff\x01")):
            with self.assertRaises(ValueError):
                read_ranges(bad)


if __name__ == "__main__":
    unittest.main()
