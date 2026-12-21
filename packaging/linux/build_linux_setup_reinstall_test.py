"""Safe replacement journeys against the real installer in a disposable container.

LINUX_SETUP=/absolute/setup.run python3 packaging/linux/build_linux_setup_reinstall_test.py
No host processes, system directories, profiles, VPN devices or sockets are mounted.
"""

import os
from pathlib import Path
import shutil
import subprocess
import unittest
from uuid import uuid4


UI = Path(__file__).resolve().parents[2]
JOURNEY = r'''
set -eu
umask 022
export QT_QPA_PLATFORM=minimal XDG_RUNTIME_DIR=/tmp/qt-runtime LANG=C.UTF-8
mkdir -m 700 /tmp/qt-runtime
mkdir -p /home/fixture/.config/TunGo/profiles
printf 'profile fixture\n' > /home/fixture/.config/TunGo/profiles/keep
setup() {
    /bin/sh /input/setup.run --accept-licenses --default-answer --confirm-command install "$@"
}
snapshot() {
    find /opt/TunGo /usr/local/lib/tungo /usr/local/share/applications /usr/share/polkit-1/actions \
        -type f ! -name InstallationLog.txt -exec sha256sum '{}' + | sort -k 2
}
installed_snapshot() {
    # SIGKILL strands IFW's private random Copy backups; this simplified
    # installer deliberately has no janitor/watchdog for Qt temporary files.
    # Verify the restored application and actual system destinations instead.
    {
        find /opt/TunGo -type f ! -name InstallationLog.txt -exec sha256sum '{}' +
        sha256sum /usr/local/lib/tungo/tungo-tunnel \
            /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
            /usr/local/share/applications/io.github.jscommander.tungo.desktop \
            /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop
    } | sort -k 2
}
setup > /evidence/initial.log 2>&1
test ! -e /opt/TunGo.previous
setup > /evidence/repeat.log 2>&1
test -x /opt/TunGo/TunGo
test ! -e /opt/TunGo.previous
echo 'PASS repeated CLI installation'

start_backend() {
    /opt/TunGo/tungo-backend --test-profile --runtime /tmp/fixture/runtime \
        --data /tmp/fixture/data --tunnel /usr/local/lib/tungo/tungo-tunnel \
        > /evidence/backend.log 2>&1 &
    backend=$!
    attempt=0
    while [ ! -f /tmp/fixture/runtime/tungo-instance-lock.json ]; do
        attempt=$((attempt + 1))
        test "$attempt" -lt 100
        sleep 0.05
    done
}
start_backend
snapshot > /tmp/before
if setup > /evidence/cli-refused.log 2>&1; then
    echo 'FAIL running backend must require explicit consent'
    exit 1
fi
snapshot > /tmp/after
cmp /tmp/before /tmp/after
kill -0 "$backend"
test ! -e /opt/TunGo.previous
echo 'PASS absent consent leaves process and installation untouched'

if setup TunGoCloseRunning=true > /evidence/orphan-refused.log 2>&1; then
    echo 'FAIL an orphan backend must not be killed without its UI'
    exit 1
fi
snapshot > /tmp/after
cmp /tmp/before /tmp/after
kill -0 "$backend"
kill "$backend"
wait "$backend"
echo 'PASS unavailable application refuses closure without killing backend'

# Exercise names through real /proc entries, including the kernel's truncated
# comm field for Qt update files. These fixtures never create a network tunnel.
for name in tungo-tunnel tungo-tunnel.tmpUpdate tungo-worker; do
    cp /bin/sleep "/tmp/$name"
    "/tmp/$name" 120 &
    orphan=$!
    snapshot > /tmp/before
    if setup TunGoCloseRunning=true > "/evidence/orphan-$name.log" 2>&1; then
        echo "FAIL orphan $name must block replacement"
        exit 1
    fi
    kill -0 "$orphan"
    snapshot > /tmp/after
    cmp /tmp/before /tmp/after
    kill "$orphan"
    wait "$orphan" || true
done
echo 'PASS orphan tunnel, temporary tunnel and legacy worker block replacement without signals'

cp /bin/sleep /tmp/TunGo
setpriv --reuid=1000 --regid=1000 --clear-groups /tmp/TunGo 120 &
foreign=$!
snapshot > /tmp/before
if setup TunGoCloseRunning=true > /evidence/foreign-user.log 2>&1; then
    echo 'FAIL another users UI must block replacement'
    exit 1
fi
kill -0 "$foreign"
snapshot > /tmp/after
cmp /tmp/before /tmp/after
grep -q 'running as another user' /evidence/foreign-user.log
kill "$foreign"
wait "$foreign" || true
echo 'PASS another users application is not closed or replaced'

export DISPLAY=:99
Xvfb :99 -screen 0 1100x720x24 > /evidence/xvfb.log 2>&1 &
display=$!
trap 'kill "$display" 2>/dev/null || true' EXIT
sleep 0.5
openbox > /evidence/openbox.log 2>&1 &
start_application() {
    /opt/TunGo/TunGo --display-driver x11 --rendering-driver opengl3_es --audio-driver Dummy \
        -- --test-profile --test-tray --fixture-backend=/opt/TunGo/tungo-backend \
        --fixture-directory=/tmp/fixture > /evidence/application.log 2>&1 &
    application=$!
    attempt=0
    while [ ! -f /tmp/fixture/runtime/tungo-instance-lock.json ]; do
        attempt=$((attempt + 1))
        test "$attempt" -lt 100
        sleep 0.05
    done
}
check_application_log() {
    if grep -E '(SCRIPT |USER |SHADER )?(ERROR|WARNING):|\[(WARN|WARNING|ERROR)\]|Leaked instance|Resource still in use' /evidence/application.log; then
        cat /evidence/application.log
        exit 1
    fi
}
start_application
snapshot > /tmp/before
if env -u DBUS_SESSION_BUS_ADDRESS /bin/sh /input/setup.run \
    --accept-licenses --default-answer --confirm-command install TunGoCloseRunning=true \
    > /evidence/no-session-bus.log 2>&1; then
    echo 'FAIL unavailable session bus must block replacement'
    exit 1
fi
snapshot > /tmp/after
cmp /tmp/before /tmp/after
kill -0 "$application"
echo 'PASS missing session bus leaves application and installation untouched'

timeout 90 /bin/sh /input/setup.run --verbose --script /input/decline.qs > /evidence/gui-declined.log 2>&1 || true
snapshot > /tmp/after
cmp /tmp/before /tmp/after
kill -0 "$application"
test ! -e /opt/TunGo.previous
grep -q 'PASS GUI declined' /evidence/gui-declined.log
echo 'PASS declined GUI closure preserves running installation'

timeout 90 /bin/sh /input/setup.run --verbose --script /input/accept.qs > /evidence/gui-accepted.log 2>&1
wait "$application"
check_application_log
test ! -f /tmp/fixture/runtime/tungo-instance-lock.json
test -x /opt/TunGo/TunGo
test ! -e /opt/TunGo.previous
grep -q 'PASS GUI accepted' /evidence/gui-accepted.log
echo 'PASS accepted GUI closure shuts down real backend before replacement'

# IFW performs archive extraction before ordinary component operations. Inject
# a failed operation, then verify its undo and the saved old tree together.
printf 'old installation marker\n' > /opt/TunGo/previous-marker
cp /usr/local/lib/tungo/tungo-tunnel /tmp/original-tunnel
printf 'different old tunnel fixture\n' > /usr/local/lib/tungo/tungo-tunnel
snapshot > /tmp/before
if setup --script /input/fail.qs > /evidence/rollback.log 2>&1; then
    echo 'FAIL failed component operation must fail installation'
    exit 1
fi
snapshot > /tmp/after
cp /tmp/before /evidence/rollback-before.sha256
cp /tmp/after /evidence/rollback-after.sha256
cmp /tmp/before /tmp/after
test ! -e /opt/TunGo.previous
echo 'PASS post-extraction failure restores old application and shared files'
cp /tmp/original-tunnel /usr/local/lib/tungo/tungo-tunnel

installed_snapshot > /tmp/before
if setup --script /input/crash.qs > /evidence/crash-rollback.log 2>&1; then
    echo 'FAIL killed installer must not return success'
    exit 1
fi
test -f /opt/TunGo.previous/app/previous-marker
if setup --script /input/fail.qs > /evidence/crash-retry.log 2>&1; then
    echo 'FAIL failed retry must fail installation'
    exit 1
fi
installed_snapshot > /tmp/after
cp /tmp/before /evidence/crash-before.sha256
cp /tmp/after /evidence/crash-after.sha256
cmp /tmp/before /tmp/after
test ! -e /opt/TunGo.previous
echo 'PASS interrupted installer preserves old directory and retry restores it'

# The old backend is still executable through /proc even after its payload is
# deleted. Preflight comes from the NEW .run, not the missing installed script.
start_application
rm /opt/TunGo/TunGo /opt/TunGo/tungo-backend /opt/TunGo/installer/setup.sh
setup TunGoCloseRunning=true > /evidence/repair.log 2>&1
wait "$application"
check_application_log
test -x /opt/TunGo/TunGo
test -x /opt/TunGo/tungo-backend
test -f /opt/TunGo/installer/setup.sh
test ! -e /opt/TunGo.previous
echo 'PASS damaged running installation repaired without old scripts'

FONTCONFIG_FILE=/opt/TunGo/installer-fonts.conf FONTCONFIG_PATH=/opt/TunGo \
    /opt/TunGo/TunGoMaintenance --default-answer --confirm-command purge \
    > /evidence/remove.log 2>&1
test ! -e /opt/TunGo/TunGo
test ! -e /usr/local/lib/tungo/tungo-tunnel
test ! -e /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy
test ! -e /usr/local/share/applications/io.github.jscommander.tungo.desktop
grep -q '^profile fixture$' /home/fixture/.config/TunGo/profiles/keep
echo 'PASS replacement uninstaller removes new files without resurrecting old tunnel; profiles preserved'
'''


def automation(controller: str, accept: bool) -> str:
    return controller + r'''
var originalController = Controller;
Controller = function() {
    originalController.call(this);
    installer.setMessageBoxAutomaticAnswer("TunGoCloseRunning", QMessageBox.'''+ ("Yes" if accept else "No") + r''');
    installer.setMessageBoxAutomaticAnswer("cancelInstallation", QMessageBox.Yes);
};
Controller.prototype = originalController.prototype;
var originalIntroduction = Controller.prototype.IntroductionPageCallback;
Controller.prototype.IntroductionPageCallback = function() {
    originalIntroduction.call(this);
    gui.clickButton(buttons.NextButton);
};
var originalReady = Controller.prototype.ReadyForInstallationPageCallback;
Controller.prototype.ReadyForInstallationPageCallback = function() {
    originalReady.call(this);
''' + (r'''
    if (installer.value("TunGoCloseRunning") !== "true")
        throw new Error("GUI closure consent was not recorded");
    gui.clickButton(buttons.CommitButton);
};
var originalProgress = Controller.prototype.PerformInstallationPageCallback;
Controller.prototype.PerformInstallationPageCallback = function() {
    originalProgress.call(this);
    installer.installationFinished.connect(function() {
        gui.clickButton(buttons.CommitButton, 100);
    });
};
Controller.prototype.FinishedPageCallback = function() {
    if (installer.status !== QInstaller.Success)
        throw new Error("Accepted replacement did not succeed");
    console.log("PASS GUI accepted");
    gui.clickButton(buttons.FinishButton);
};
''' if accept else r'''
    if (installer.value("TunGoCloseRunning") !== "false")
        throw new Error("Declining closure was not recorded");
    if (installer.value("TunGoReplacementStarted") === "true")
        throw new Error("Declined replacement must not start a transaction");
    console.log("PASS GUI declined");
};
''')


@unittest.skipUnless(os.environ.get("LINUX_SETUP"), "Set LINUX_SETUP to a real .run")
class LinuxSetupReinstallTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.runtime = os.environ.get("CONTAINER_BIN") or shutil.which("podman") or shutil.which("docker")
        if not cls.runtime:
            raise RuntimeError("Podman or Docker is required")
        cls.image = os.environ.get("SETUP_TEST_IMAGE", "localhost/tungo-tray-desktop:latest")
        if "SETUP_TEST_IMAGE" not in os.environ:
            support = Path(__file__).with_name("tray_desktop")
            subprocess.run([cls.runtime, "build", "--platform", "linux/amd64", "-q", "-t", cls.image,
                            "-f", str(support / "Containerfile"), str(support)],
                           check=True, timeout=600, stdout=subprocess.DEVNULL)

    @unittest.skipUnless(os.environ.get("LEGACY_LINUX_SETUP"), "Set LEGACY_LINUX_SETUP to a previously released .run")
    def test_upgrade_from_a_previous_installer(self) -> None:
        command = r'''
set -eu
mkdir -p /tmp/qt-runtime /home/fixture/.config/TunGo/profiles
chmod 700 /tmp/qt-runtime
export QT_QPA_PLATFORM=minimal XDG_RUNTIME_DIR=/tmp/qt-runtime LANG=C.UTF-8
printf 'legacy profile fixture\n' > /home/fixture/.config/TunGo/profiles/keep
/bin/sh /input/legacy.run --accept-licenses --default-answer --confirm-command install
test -x /usr/local/lib/tungo/tungo-worker || test -x /usr/local/lib/tungo/tungo-tunnel
/bin/sh /input/setup.run --accept-licenses --default-answer --confirm-command install
test -x /opt/TunGo/TunGo
test -x /usr/local/lib/tungo/tungo-tunnel
test -f /opt/TunGo/libtungo_tray.linux.x86_64.so
grep -q '>/usr/local/lib/tungo/tungo-tunnel<' /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy
grep -q '^legacy profile fixture$' /home/fixture/.config/TunGo/profiles/keep
test ! -e /opt/TunGo.previous
echo 'PASS previous installation upgraded with profiles preserved'
'''
        evidence = UI / "temp/ui-review" / ("setup-legacy-upgrade-" + uuid4().hex[:8])
        evidence.mkdir(parents=True)
        with (evidence / "upgrade.log").open("w") as output:
            result = subprocess.run([
                self.runtime, "run", "--rm", "--platform", "linux/amd64",
                "-v", str(Path(os.environ["LINUX_SETUP"]).resolve()) + ":/input/setup.run:ro",
                "-v", str(Path(os.environ["LEGACY_LINUX_SETUP"]).resolve()) + ":/input/legacy.run:ro",
                self.image, "/bin/sh", "-c", command,
            ], stdout=output, stderr=subprocess.STDOUT, timeout=300)
        self.assertEqual(result.returncode, 0, (evidence / "upgrade.log").read_text()[-6000:])
        print(f"Legacy upgrade evidence: {evidence}", flush=True)

    def test_replacement_consent_rollback_repair_and_removal(self) -> None:
        setup = Path(os.environ["LINUX_SETUP"]).resolve()
        evidence = UI / "temp/ui-review" / ("setup-reinstall-" + uuid4().hex[:8])
        evidence.mkdir(parents=True)
        controller = Path(__file__).with_name("setup").joinpath("controller.qs").read_text()
        for name, accept in (("accept", True), ("decline", False)):
            (evidence / (name + ".qs")).write_text(automation(controller, accept))
        (evidence / "fail.qs").write_text(controller + r'''
var beginOriginal = prepareInstallation;
prepareInstallation = function() {
    beginOriginal();
    if (installer.value("TunGoSystemPrepared") === "true") {
        var component = installer.componentByName("io.github.jscommander.tungo");
        component.createOperations();
        component.addElevatedOperation("Execute", "/bin/false");
    }
};
''')
        (evidence / "crash.qs").write_text(controller + r'''
finishInstallation = function() {
    if (installer.status === QInstaller.Success)
        installer.execute("/bin/sh", ["-c", "kill -KILL \"$PPID\""]);
};
''')
        with (evidence / "journey.log").open("w") as stream:
            result = subprocess.run([
                self.runtime, "run", "--rm", "--platform", "linux/amd64",
                "-v", str(setup) + ":/input/setup.run:ro",
                "-v", str(evidence / "accept.qs") + ":/input/accept.qs:ro",
                "-v", str(evidence / "decline.qs") + ":/input/decline.qs:ro",
                "-v", str(evidence / "fail.qs") + ":/input/fail.qs:ro",
                "-v", str(evidence / "crash.qs") + ":/input/crash.qs:ro",
                "-v", str(evidence) + ":/evidence:rw",
                self.image, "dbus-run-session", "--", "/bin/sh", "-c", JOURNEY,
            ], stdout=stream, stderr=subprocess.STDOUT, timeout=600)
        print(f"Reinstall evidence: {evidence}", flush=True)
        output = (evidence / "journey.log").read_text()
        self.assertEqual(result.returncode, 0, output + "\nInspect per-attempt logs above.")
        self.assertEqual(output.count("PASS "), 12, output)


if __name__ == "__main__":
    unittest.main()
