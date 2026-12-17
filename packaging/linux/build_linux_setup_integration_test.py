"""Install and remove a real .run only inside disposable, unprivileged containers.

Run from the repository root: LINUX_SETUP=/absolute/path/TunGo-Setup.run python3 packaging/linux/build_linux_setup_integration_test.py
No host system directories, real profiles, display sockets or devices are mounted.
"""

import os
from pathlib import Path
import shutil
import subprocess
import unittest
from uuid import uuid4


ROOT = Path(__file__).resolve().parent
INSTALL_AND_REMOVE = r'''
set -eu
umask 077
mkdir -p /tmp/qt-runtime /home/fixture/.config/TunGo/profiles
export XDG_RUNTIME_DIR=/tmp/qt-runtime QT_QPA_PLATFORM=offscreen
export LANG=C.UTF-8
printf 'isolated profile fixture\n' > /home/fixture/.config/TunGo/profiles/keep.txt
. /etc/os-release
if [ "$ID" = arch ]; then pacman -Syu --noconfirm; fi
if [ "$ID" = debian ]; then
    QT_QPA_PLATFORM=minimal timeout 90 /bin/sh /input/setup.run --script /input/automation.qs
    test -s /tmp/tungo-visible-installation.log
    echo "PASS visible installation log: recorded from the actual wizard"
else
    /bin/sh /input/setup.run --accept-licenses --default-answer --confirm-command install
fi
stat -c '%u:%a %n' /opt/TunGo /opt/TunGo/TunGo /usr/local/lib/tungo /usr/local/lib/tungo/tungo-tunnel
test "$(stat -c '%u:%a' /opt/TunGo/TunGo)" = 0:755
test "$(stat -c '%u:%a' /opt/TunGo)" = 0:755
test "$(stat -c '%u:%a' /usr/local/lib/tungo)" = 0:755
test "$(stat -c '%u:%a' /usr/local/lib/tungo/tungo-tunnel)" = 0:755
test -f /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy
grep -q '^Exec=/opt/TunGo/TunGo$' /usr/local/share/applications/io.github.jscommander.tungo.desktop
test -f /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop
command -v ip
command -v iptables
command -v pkexec
test -x /opt/TunGo/TunGoMaintenance
mkdir /tmp/ui-fixture-home
chown nobody /tmp/ui-fixture-home
if [ "$ID" = fedora ]; then dnf install -y --setopt=install_weak_deps=False util-linux; fi
if ! setpriv --reuid="$(id -u nobody)" --regid="$(id -g nobody)" --clear-groups \
    /bin/sh -c 'HOME=/tmp/ui-fixture-home /opt/TunGo/TunGo --headless --quit-after 10 -- --test-profile' > /tmp/installed-ui.log 2>&1; then
    cat /tmp/installed-ui.log
    exit 1
fi
if grep -E '(^|SCRIPT )(ERROR|WARNING):|Leaked instance|Resource still in use' /tmp/installed-ui.log; then
    cat /tmp/installed-ui.log
    exit 1
fi
export FONTCONFIG_FILE=/opt/TunGo/installer-fonts.conf
export FONTCONFIG_PATH=/opt/TunGo
/opt/TunGo/tungo-backend --test-profile --runtime /tmp/tungo-fixture/runtime --data /tmp/tungo-fixture/data --tunnel /usr/local/lib/tungo/tungo-tunnel > /tmp/fixture-backend.log 2>&1 &
backend=$!
trap 'kill "$backend" 2>/dev/null || true' EXIT
attempt=0
while [ ! -f /tmp/tungo-fixture/runtime/tungo-instance-lock.json ]; do
    attempt=$((attempt + 1))
    test "$attempt" -lt 50
    sleep 0.1
done
if /opt/TunGo/TunGoMaintenance --reject-messages --confirm-command purge > /tmp/refused-removal.log 2>&1; then
    echo "ERROR: uninstaller must refuse an active backend"
    exit 1
fi
grep -q 'Закройте TunGo' /tmp/refused-removal.log
test -x /usr/local/lib/tungo/tungo-tunnel
test -x /opt/TunGo/TunGo
kill "$backend"
wait "$backend"
trap - EXIT
/opt/TunGo/TunGoMaintenance --default-answer --confirm-command purge
test ! -e /opt/TunGo/TunGo
test ! -e /usr/local/lib/tungo/tungo-tunnel
test ! -e /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy
test ! -e /usr/local/share/applications/io.github.jscommander.tungo.desktop
test ! -e /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop
grep -q '^isolated profile fixture$' /home/fixture/.config/TunGo/profiles/keep.txt
command -v ip
printf 'PASS setup: install, root ownership, unprivileged application launch, dependencies, desktop entries, removal, profile preservation\n'
'''


@unittest.skipUnless(os.environ.get("LINUX_SETUP"), "Set LINUX_SETUP to an actual .run file")
class LinuxSetupTest(unittest.TestCase):
    def test_installs_and_removes_without_touching_user_profiles(self) -> None:
        setup = Path(os.environ["LINUX_SETUP"]).resolve()
        self.assertTrue(setup.is_file(), setup)
        runtime = os.environ.get("CONTAINER_BIN") or shutil.which("podman") or shutil.which("docker")
        self.assertIsNotNone(runtime, "Podman or Docker is required")
        logs = ROOT.parents[1] / "temp/ui-review" / ("setup-containers-" + uuid4().hex[:8])
        logs.mkdir(parents=True)
        (ROOT.parents[1] / "temp/.gdignore").touch()
        automation = logs / "automation.qs"
        controller = (ROOT / "setup/controller.qs").read_text()
        automation.write_text(controller + r'''
var showIntroduction = Controller.prototype.IntroductionPageCallback;
Controller.prototype.IntroductionPageCallback = function() {
    showIntroduction.call(this);
    if (gui.currentPageWidget().MessageLabel.text.indexOf("обновит") < 0)
        throw new Error("Missing user-facing introduction");
    gui.clickButton(buttons.NextButton);
};
var showReady = Controller.prototype.ReadyForInstallationPageCallback;
Controller.prototype.ReadyForInstallationPageCallback = function() {
    showReady.call(this);
    if (gui.currentPageWidget().MessageLabel.text.indexOf("пароль администратора") < 0)
        throw new Error("Missing authorization explanation");
    if (gui.currentPageWidget().TaskDetailsBrowser.visible)
        throw new Error("The confirmation page shows internal component details");
    gui.clickButton(buttons.CommitButton);
};
var showProgress = Controller.prototype.PerformInstallationPageCallback;
Controller.prototype.PerformInstallationPageCallback = function() {
    showProgress.call(this);
    var journal = gui.findChild(gui.currentPageWidget(), "JournalView");
    if (!journal || !journal.visible)
        throw new Error("Installation log must be visible without an extra click");
    var copy = gui.findChild(gui.currentPageWidget(), "CopyLogButton");
    if (!copy || !copy.visible)
        throw new Error("Missing Copy Log button during installation");
    var save = gui.findChild(gui.currentPageWidget(), "SaveLogButton");
    if (!save || !save.visible)
        throw new Error("Missing Save Log button during installation");
    installer.installationFinished.connect(function() {
        var log = journal.plainText;
        var stages = ["System check", "Dependencies", "Permissions",
                      "VPN setup", "Desktop entries", "Verification"];
        for (var index = 0; index < stages.length; ++index) {
            if (log.indexOf("[" + stages[index] + "]") < 0)
                throw new Error("Missing live installation stage: " + stages[index]);
        }
        var saved = installer.execute("/bin/sh", ["-c", "cat > /tmp/tungo-visible-installation.log"],
                                      log, "UTF-8", "UTF-8");
        if (saved[1] !== 0)
            throw new Error("Cannot save the observed GUI log");
    });
};
var showFinished = Controller.prototype.FinishedPageCallback;
Controller.prototype.FinishedPageCallback = function() {
    showFinished.call(this);
    if (gui.currentPageWidget().MessageLabel.text.indexOf("TunGo установлен") < 0)
        throw new Error("Missing successful installation confirmation");
    var copy = gui.findChild(gui.currentPageWidget(), "CopyLogButton");
    var save = gui.findChild(gui.currentPageWidget(), "SaveLogButton");
    var journal = gui.findChild(gui.currentPageWidget(), "JournalView");
    if (!copy || !copy.visible || !save || !save.visible || !journal || !journal.visible)
        throw new Error("Successful result must show the journal and both actions");
    if (journal.plainText.indexOf("[Bootstrap]") < 0)
        throw new Error("The result must show the full journal");
    gui.clickButton(buttons.FinishButton);
};
''')
        for image in ("debian:12-slim", "ubuntu:24.04", "fedora:43", "archlinux:base"):
            with self.subTest(distribution=image):
                log = logs / (image.replace(":", "-") + ".log")
                with log.open("w") as stream:
                    result = subprocess.run(
                        [runtime, "run", "--rm", "--platform", "linux/amd64",
                         "-v", str(setup) + ":/input/setup.run:ro",
                         "-v", str(automation.resolve()) + ":/input/automation.qs:ro",
                         "docker.io/library/" + image, "/bin/sh", "-c", INSTALL_AND_REMOVE],
                        stdout=stream, stderr=subprocess.STDOUT, timeout=600,
                    )
                output = log.read_text()
                print(f"{image}: exit {result.returncode}; log {log}", flush=True)
                self.assertEqual(result.returncode, 0, output[-6000:])
                self.assertIn("PASS setup:", output)
                if image == "debian:12-slim":
                    self.assertIn("PASS visible installation log:", output)


if __name__ == "__main__":
    unittest.main()
