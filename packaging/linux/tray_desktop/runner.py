"""Black-box desktop journey. Runs only in the disposable test container."""
import os
from pathlib import Path
import re
import subprocess
import time
import dbus

E = Path("/evidence")
processes = []
logs = []

def start(name, command):
    log = (E / (name + ".log")).open("w")
    logs.append(log)
    p = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT)
    processes.append(p)
    return p

def command(*args):
    return subprocess.check_output(args, text=True).strip()

def until(condition, message, seconds=10):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if condition():
            print("PASS", message, flush=True)
            return
        time.sleep(.05)
    raise AssertionError(message)

def visible(window):
    return "Map State: IsViewable" in command("xwininfo", "-id", str(window))

def screen(name):
    subprocess.run(["scrot", str(E / (name + ".png"))], check=True)

def client_windows():
    output = command("xprop", "-root", "_NET_CLIENT_LIST")
    return [int(s, 16) for s in re.findall(r"0x[0-9a-f]+", output)]

def backend_processes():
    result = {}
    for path in Path("/proc").glob("[0-9]*/cmdline"):
        try:
            arguments = path.read_bytes().split(b"\0")
            if arguments[0] == b"/bundle/tungo-backend" and b"/home/fixture/session/runtime" in arguments:
                # PID plus start time distinguishes a retained backend from a respawn.
                result[int(path.parent.name)] = (path.parent / "stat").read_text().split()[21]
        except (OSError, IndexError):
            continue
    return result

try:
    runtime = Path("/home/fixture/runtime")
    runtime.mkdir(mode=0o700)
    os.environ["XDG_RUNTIME_DIR"] = str(runtime)
    os.environ["NO_AT_BRIDGE"] = "1"
    start("xvfb", ["Xvfb", ":99", "-screen", "0", "1200x900x24"])
    until(lambda: Path("/tmp/.X11-unix/X99").exists(), "isolated X server")
    start("openbox", ["openbox"])
    config = Path.home() / ".config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
    config.parent.mkdir(parents=True)
    config.write_text('''<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
 <property name="configver" type="int" value="2"/>
 <property name="panels" type="array"><value type="int" value="1"/>
  <property name="panel-1" type="empty">
   <property name="position" type="string" value="p=6;x=0;y=0"/>
   <property name="position-locked" type="bool" value="true"/>
   <property name="length" type="uint" value="100"/>
   <property name="size" type="uint" value="36"/>
   <property name="plugin-ids" type="array"><value type="int" value="1"/></property>
  </property>
 </property>
 <property name="plugins" type="empty"><property name="plugin-1" type="string" value="systray">
  <property name="icon-size" type="int" value="28"/>
 </property></property>
</channel>''')
    panel = start("panel", ["xfce4-panel", "--disable-wm-check"])
    bus = dbus.SessionBus()
    until(lambda: bus.name_has_owner("org.kde.StatusNotifierWatcher"), "real Xfce tray watcher")
    app = start("application", ["/bundle/TunGo", "--display-driver", "x11", "--rendering-driver", "opengl3_es", "--audio-driver", "Dummy",
                               "--disable-vsync", "--", "--test-profile", "--test-tray",
                               "--fixture-backend=/bundle/tungo-backend", "--fixture-directory=/home/fixture/session"])
    def registered():
        try:
            watcher = dbus.Interface(bus.get_object("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher"),
                                     "org.freedesktop.DBus.Properties")
            return any("StatusNotifierItem" in str(item) for item in watcher.Get("org.kde.StatusNotifierWatcher", "RegisteredStatusNotifierItems"))
        except dbus.exceptions.DBusException:
            return False
    until(registered, "frog registered in actual desktop panel")
    runtime_file = Path("/home/fixture/session/runtime/tungo-instance-lock.json")
    until(runtime_file.exists, "isolated real backend started")
    original_runtime = runtime_file.read_text()
    original_backend = backend_processes()
    assert len(original_backend) == 1
    windows = command("xdotool", "search", "--onlyvisible", "--pid", str(app.pid), "--name", "TunGo").splitlines()
    window = int(windows[-1])
    time.sleep(1)
    screen("open")
    command("xdotool", "windowactivate", "--sync", str(window))
    command("xdotool", "key", "alt+F4")
    until(lambda: not visible(window), "window closes into tray")
    until(lambda: window not in client_windows(), "window removed from taskbar")
    assert app.poll() is None
    assert runtime_file.read_text() == original_runtime
    assert backend_processes() == original_backend
    screen("hidden")
    panel_windows = command("xdotool", "search", "--onlyvisible", "--class", "xfce4-panel").splitlines()
    panel_window = int(panel_windows[0])
    geometry = command("xdotool", "getwindowgeometry", "--shell", str(panel_window))
    values = dict(line.split("=", 1) for line in geometry.splitlines())
    x, y = int(values["X"]) + 18, int(values["Y"]) + 18
    command("xdotool", "mousemove", "--sync", str(x), str(y), "click", "1")
    until(lambda: visible(window), "left click restores the same window")
    assert runtime_file.read_text() == original_runtime
    assert backend_processes() == original_backend
    screen("restored")
    command("xdotool", "mousemove", "--sync", str(x), str(y), "click", "3")
    time.sleep(.5)
    screen("menu")
    command("xdotool", "key", "Escape")
    command("xdotool", "windowactivate", "--sync", str(window))
    command("xdotool", "key", "alt+F4")
    until(lambda: not visible(window), "second close keeps the backend")
    panel.terminate()
    panel.wait(timeout=5)
    until(lambda: visible(window), "panel disappearance restores the hidden window")
    assert app.poll() is None and runtime_file.read_text() == original_runtime
    assert backend_processes() == original_backend
    panel = start("panel-restarted", ["xfce4-panel", "--disable-wm-check"])
    until(registered, "tray reregisters after panel restart")
    time.sleep(.5)
    command("xdotool", "windowactivate", "--sync", str(window))
    command("xdotool", "key", "alt+F4")
    until(lambda: not visible(window), "closing works after tray recovery")
    command("xdotool", "mousemove", "--sync", str(x), str(y), "click", "3")
    time.sleep(.5)
    screen("exit-menu")
    command("xdotool", "key", "End", "Return")
    until(lambda: app.poll() is not None, "Exit closes the application")
    assert app.returncode == 0
    until(lambda: not runtime_file.exists(), "Exit waits for backend shutdown")
    panel.terminate()
    panel.wait(timeout=5)
    until(lambda: not bus.name_has_owner("org.kde.StatusNotifierWatcher"), "desktop without tray support")
    app = start("no-tray-application", ["/bundle/TunGo", "--display-driver", "x11",
                                      "--rendering-driver", "opengl3_es", "--audio-driver", "Dummy",
                                      "--disable-vsync", "--", "--test-profile", "--test-tray",
                                      "--fixture-backend=/bundle/tungo-backend",
                                      "--fixture-directory=/home/fixture/no-tray-session"])
    runtime_file = Path("/home/fixture/no-tray-session/runtime/tungo-instance-lock.json")
    until(runtime_file.exists, "new isolated backend started without a tray")
    daemon = dbus.Interface(bus.get_object("org.freedesktop.DBus", "/org/freedesktop/DBus"),
                            "org.freedesktop.DBus")
    def no_tray_ready():
        for name in bus.list_names():
            if not str(name).startswith(":"):
                continue
            try:
                if int(daemon.GetConnectionUnixProcessID(name)) != app.pid:
                    continue
                props = dbus.Interface(bus.get_object(name, "/StatusNotifierItem", introspect=False),
                                       "org.freedesktop.DBus.Properties")
                return str(props.Get("org.kde.StatusNotifierItem", "ToolTip", timeout=1)[3]).endswith("Добавьте профиль")
            except dbus.exceptions.DBusException:
                continue
        return False
    until(no_tray_ready, "public status confirms the fresh UI/backend handshake")
    window = int(command("xdotool", "search", "--onlyvisible", "--pid", str(app.pid), "--name", "TunGo").splitlines()[-1])
    command("xdotool", "windowactivate", "--sync", str(window))
    command("xdotool", "key", "alt+F4")
    until(lambda: app.poll() is not None and not runtime_file.exists(), "without a tray closing exits cleanly instead of losing the window")
    assert app.returncode == 0
    for name in ["application", "no-tray-application"]:
        text = (E / (name + ".log")).read_text()
        assert not re.search(r"(?im)(?:WARNING|ERROR):|SCRIPT ERROR|Leaked instance", text), text
    print("PASS actual tray desktop journey", flush=True)
finally:
    for process in reversed(processes):
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
    for log in logs:
        log.close()
