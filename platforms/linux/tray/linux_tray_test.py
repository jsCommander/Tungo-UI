"""Real Linux tray protocol contracts on a private D-Bus, without Godot/profiles.

Run with a Python providing dbus-python and PyGObject:
    /usr/bin/python ui/platforms/linux/tray/linux_tray_test.py
The outer process creates a disposable session bus; it never uses the desktop bus.
"""
from __future__ import annotations

import ctypes
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parent
WATCHER = "org.kde.StatusNotifierWatcher"
ITEM = "org.kde.StatusNotifierItem"
MENU = "com.canonical.dbusmenu"
PROPS = "org.freedesktop.DBus.Properties"


def run_session() -> None:
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib

    DBusGMainLoop(set_as_default=True)

    class Watcher(dbus.service.Object):
        def __init__(self, bus):
            self.host = True
            self.items = []
            self.name = dbus.service.BusName(WATCHER, bus=bus, do_not_queue=True)
            super().__init__(bus, "/StatusNotifierWatcher")

        @dbus.service.method(WATCHER, in_signature="s", out_signature="", sender_keyword="sender")
        def RegisterStatusNotifierItem(self, path, sender=None):
            self.items.append((str(sender), str(path)))

        @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
        def Get(self, interface, name):
            if interface != WATCHER or name != "IsStatusNotifierHostRegistered":
                raise dbus.exceptions.DBusException("Unknown property")
            return dbus.Boolean(self.host, variant_level=1)

    class TrayContracts(unittest.TestCase):
        @classmethod
        def setUpClass(cls):
            cls.directory = tempfile.TemporaryDirectory(prefix="tungo-tray-")
            output = Path(cls.directory.name) / "tray.so"
            subprocess.run(["cc", "-std=c11", "-D_DEFAULT_SOURCE", "-shared", "-fPIC",
                            "-Wall", "-Wextra", "-Werror", str(ROOT / "linux_tray.c"),
                            "-ldl", "-o", str(output)], check=True)
            cls.library = ctypes.CDLL(str(output))
            cls.library.tungo_tray_open.argtypes = [ctypes.c_void_p]
            cls.library.tungo_tray_open.restype = ctypes.c_void_p
            cls.library.tungo_tray_poll.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int)]
            cls.library.tungo_tray_poll.restype = ctypes.c_int
            cls.library.tungo_tray_update.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int]
            cls.library.tungo_tray_set_icon.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
            cls.library.tungo_tray_close.argtypes = [ctypes.c_void_p]

        @classmethod
        def tearDownClass(cls):
            cls.directory.cleanup()

        def setUp(self):
            self.bus = dbus.SessionBus(private=True)
            self.watcher = Watcher(self.bus)
            self.tray = self.library.tungo_tray_open(bytes([1, 2, 3, 4]) * 1024)
            self.assertTrue(self.tray)
            self.available = False
            self.actions = []
            self.until(lambda: bool(self.watcher.items) and self.available)
            self.destination, self.path = self.watcher.items[-1]

        def tearDown(self):
            self.library.tungo_tray_close(self.tray)
            self.watcher.remove_from_connection()
            self.watcher.name = None
            self.bus.close()

        def step(self):
            context = GLib.MainContext.default()
            for _ in range(32):
                if not context.pending():
                    break
                context.iteration(False)
            available = ctypes.c_int()
            action = self.library.tungo_tray_poll(self.tray, ctypes.byref(available))
            self.available = bool(available.value)
            if action >= 0:
                self.actions.append(action)

        def until(self, condition, seconds=4.0):
            deadline = time.monotonic() + seconds
            while not condition() and time.monotonic() < deadline:
                self.step()
                time.sleep(0.005)
            self.assertTrue(condition(), "D-Bus operation did not complete in time")

        def call(self, path, interface, method, *args):
            result, failure = [], []
            proxy = dbus.Interface(self.bus.get_object(self.destination, path, introspect=False), interface)
            getattr(proxy, method)(*args, reply_handler=lambda *values: result.append(values),
                                   error_handler=failure.append)
            self.until(lambda: bool(result or failure))
            if failure:
                raise failure[0]
            return result[0]

        def click(self, item):
            self.call("/Menu", MENU, "Event", dbus.Int32(item), "clicked",
                      dbus.Int32(0, variant_level=1), dbus.UInt32(0))

        def test_panel_can_read_frog_pixels_tooltip_and_native_menu(self):
            props, = self.call(self.path, PROPS, "GetAll", ITEM)
            self.assertEqual(props["Id"], "tungo")
            self.assertEqual(props["Menu"], "/Menu")
            self.assertEqual(tuple(props["IconPixmap"][0][:2]), (32, 32))
            self.assertEqual(bytes(props["IconPixmap"][0][2][:4]), b"\x04\x01\x02\x03")
            self.assertEqual(props["ToolTip"][2], "TunGo")
            _, layout = self.call("/Menu", MENU, "GetLayout", dbus.Int32(0),
                                  dbus.Int32(-1), dbus.Array([], signature="s"))
            self.assertEqual([int(child[0]) for child in layout[2]], [1, 2, 3, 4])
            self.assertEqual([str(child[1].get("label", "")) for child in layout[2]],
                             ["Открыть TunGo", "Подключить", "", "Выход"])

        def test_menu_actions_are_delivered_once_and_disabled_connect_is_rejected(self):
            self.click(2)
            self.assertEqual(self.actions, [])
            self.library.tungo_tray_update(self.tray, b"Connected", "Отключить".encode(), 1)
            for item, action in ((1, 0), (2, 1), (4, 2)):
                self.click(item)
                self.until(lambda: bool(self.actions))
                self.assertEqual(self.actions.pop(0), action)
            self.step()
            self.assertEqual(self.actions, [])

        def test_panel_activation_opens_the_existing_window(self):
            self.call(self.path, ITEM, "Activate", dbus.Int32(100), dbus.Int32(200))
            self.until(lambda: self.actions == [0])

        def test_real_status_updates_menu_and_tooltip(self):
            tooltip = "TunGo · Подключено"
            self.library.tungo_tray_update(self.tray, tooltip.encode(), "Отключить".encode(), 1)
            props, = self.call(self.path, PROPS, "GetAll", ITEM)
            self.assertEqual(props["ToolTip"][3], tooltip)
            _, layout = self.call("/Menu", MENU, "GetLayout", dbus.Int32(2),
                                  dbus.Int32(0), dbus.Array([], signature="s"))
            self.assertEqual(layout[1]["label"], "Отключить")
            self.assertTrue(layout[1]["enabled"])

        def test_new_state_icon_reaches_the_panel(self):
            self.library.tungo_tray_set_icon(self.tray, bytes([4, 3, 2, 1]) * 1024)
            pixmaps, = self.call(self.path, PROPS, "Get", ITEM, "IconPixmap")
            self.assertEqual(bytes(pixmaps[0][2][:4]), b"\x01\x04\x03\x02")

        def test_watcher_without_a_host_does_not_allow_hiding_the_window(self):
            self.watcher.host = False
            self.until(lambda: not self.available)
            self.watcher.host = True
            self.until(lambda: self.available)

        def test_panel_restart_reregisters_without_restarting_vpn_or_application(self):
            self.watcher.remove_from_connection()
            self.watcher.name = None
            self.until(lambda: not self.available)
            self.watcher = Watcher(self.bus)
            self.until(lambda: self.available and bool(self.watcher.items))
            self.assertEqual(self.watcher.items[-1][0], self.destination)

        def test_invalid_calls_return_errors_without_breaking_the_tray(self):
            with self.assertRaises(dbus.exceptions.DBusException):
                self.call("/Menu", MENU, "GetLayout", dbus.Int32(99),
                          dbus.Int32(-1), dbus.Array([], signature="s"))
            with self.assertRaises(dbus.exceptions.DBusException):
                self.call(self.path, PROPS, "Get", ITEM, "Missing")
            self.call(self.path, ITEM, "Activate", dbus.Int32(0), dbus.Int32(0))
            self.until(lambda: self.actions == [0])

        def test_missing_session_bus_cannot_claim_a_working_tray(self):
            address = os.environ.pop("DBUS_SESSION_BUS_ADDRESS")
            try:
                self.assertFalse(self.library.tungo_tray_open(bytes(4096)))
            finally:
                os.environ["DBUS_SESSION_BUS_ADDRESS"] = address

    suite = unittest.defaultTestLoader.loadTestsFromTestCase(TrayContracts)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    raise SystemExit(0 if result.wasSuccessful() else 1)


if __name__ == "__main__":
    if os.environ.get("TUNGO_TRAY_TEST_BUS") == "1":
        run_session()
    else:
        result = subprocess.run(["dbus-run-session", "--", sys.executable, str(Path(__file__).resolve())],
                                env=dict(os.environ, TUNGO_TRAY_TEST_BUS="1"))
        raise SystemExit(result.returncode)
