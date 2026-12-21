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
        var result = installer.execute("/bin/sh", [work + "/setup.sh", "save-log",
            installer.value("TunGoSetupUID"), installer.value("TunGoSetupGID"), path, folder], "", "UTF-8", "UTF-8");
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
    if (installer.value("TunGoSystemPrepared") !== "true")
        throw new Error("Предварительная проверка установки не завершена.");
};

Component.prototype.createOperations = function() {
    if (installer.value("TargetDir") !== "/opt/TunGo")
        throw new Error("TunGo нужно установить в /opt/TunGo.");
    component.createOperations();
    var setup = "@TargetDir@/installer/setup.sh";
    // Recheck after extraction too: a user may reopen TunGo while it runs.
    component.addElevatedOperation("Execute", "/bin/sh", setup, "check-before-copy");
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
    component.addElevatedOperation("Execute", "/bin/sh", setup, "verify-files");
    // Stop accepting clients before Qt removes any installed files.
    component.addElevatedOperation("Execute", "/bin/true", "UNDOEXECUTE",
                                  "/bin/sh", setup, "remove-vpn-service");
    component.addElevatedOperation("Execute", "/bin/sh", setup,
                                  "install-vpn-service", installer.value("TunGoVPNUID"));
    // Undo runs in reverse order: refuse removal while TunGo is still running.
    component.addElevatedOperation("Execute", "/bin/true", "UNDOEXECUTE",
                                  "/bin/sh", setup, "check-running");
};
