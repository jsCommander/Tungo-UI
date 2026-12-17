function Component() {
    if (!installer.isInstaller() || installer.isCommandLineInstance())
        return;
    var form = component.userInterface("InstallationLogs");
    var path = installer.environmentVariable("TUNGO_SETUP_LOG");
    var copyButton = form.CopyLogButton;
    var copyStyle = copyButton.styleSheet;
    var copyText = copyButton.text;
    function resetCopyFeedback() {
        copyButton.styleSheet = copyStyle;
        copyButton.text = copyText;
    }
    installer.installationFinished.connect(resetCopyFeedback);
    copyButton.clicked.connect(function() {
        var log = installer.readFile(path, "UTF-8");
        if (!log) {
            resetCopyFeedback();
            form.LogStatus.text = "Не удалось прочитать журнал.";
            return;
        }
        form.ClipboardBuffer.plainText = log;
        form.ClipboardBuffer.selectAll();
        form.ClipboardBuffer.copy();
        form.LogStatus.text = "";
        copyButton.styleSheet = "qproperty-icon: url(:/tungo-installer/icons/copy-confirmed.png);";
        copyButton.text = "Скопировано";
    });
    form.SaveLogButton.clicked.connect(function() {
        var folder = QFileDialog.getExistingDirectory("Куда сохранить журнал?",
            QDesktopServices.storageLocation(QDesktopServices.DownloadLocation), "TunGoLogDirectory");
        if (!folder)
            return;
        var work = installer.value("TunGoSetupWork");
        // IFW can route execute() through its privileged helper during installation.
        // Drop to the original launch user before opening the chosen destination.
        var result = installer.execute("/bin/sh", ["-c",
            'uid=$1; gid=$2; shift 2; if [ "$(id -u)" != "$uid" ]; then '
            + 'exec /usr/bin/setpriv --reuid "$uid" --regid "$gid" --init-groups -- /bin/sh "$1" "$2" "$3" 2>&1; '
            + 'fi; exec /bin/sh "$1" "$2" "$3" 2>&1',
            "tungo-save-log", installer.value("TunGoSetupUID"), installer.value("TunGoSetupGID"),
            work + "/save-log.sh", path, folder], "", "UTF-8", "UTF-8");
        if (result.length !== 2 || result[1] !== 0) {
            form.LogStatus.text = "Не удалось сохранить журнал. Попробуйте другую папку.";
            console.log("[TunGo Setup] Could not save a copy of the installation log: "
                        + (result.length === 2 ? "exit " + result[1] + ": " + result[0].trim()
                                               : "Save process could not start."));
            return;
        }
        form.LogStatus.text = "";
    });
    installer.addWizardPageItem(component, "InstallationLogs", QInstaller.PerformInstallation);
}

Component.prototype.beginInstallation = function() {
    if (installer.value("TunGoSetupActive") !== "true")
        throw new Error("Предварительная проверка установки не завершена.");
};

Component.prototype.createOperations = function() {
    if (installer.value("TargetDir") !== "/opt/TunGo")
        throw new Error("TunGo нужно установить в /opt/TunGo.");
    component.createOperations();
    // Recheck after extraction too: a user may reopen TunGo while it runs.
    component.addElevatedOperation("Execute", "/bin/sh", "@TargetDir@/installer/prepare.sh", "prepare",
                                  "showStandardError");
    component.addElevatedOperation("Execute", "/bin/echo",
                                  "\n[VPN setup] Installing the privileged tunnel and its policy.");
    component.addElevatedOperation("Copy", "@TargetDir@/tungo-tunnel", "/usr/local/lib/tungo/tungo-tunnel");
    component.addElevatedOperation("Copy", "@TargetDir@/io.github.jscommander.tungo.policy",
                                  "/usr/share/polkit-1/actions/io.github.jscommander.tungo.policy");
    component.addElevatedOperation("Execute", "/bin/echo",
                                  "\n[Desktop entries] Installing the app and uninstall shortcuts.");
    component.addElevatedOperation("Copy", "@TargetDir@/installer/tungo.desktop",
                                  "/usr/local/share/applications/io.github.jscommander.tungo.desktop");
    component.addElevatedOperation("Copy", "@TargetDir@/installer/tungo-maintenance.desktop",
                                   "/usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop");
    component.addElevatedOperation("Execute", "/bin/sh", "@TargetDir@/installer/prepare.sh",
                                  "verify", "showStandardError");
    // Undo runs in reverse order: refuse removal while TunGo is still running.
    component.addElevatedOperation("Execute", "/bin/true", "UNDOEXECUTE",
                                  "/bin/sh", "@TargetDir@/installer/prepare.sh", "check-running");
};
