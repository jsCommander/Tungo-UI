function Component() {
    if (!installer.isInstaller() || installer.isCommandLineInstance())
        return;
    var form = component.userInterface("InstallationLogs");
    var path = installer.environmentVariable("TUNGO_SETUP_LOG");
    form.LogPath.text = "Файл журнала: " + path;
    form.CopyLogButton.clicked.connect(function() {
        var log = installer.readFile(path, "UTF-8");
        if (!log) {
            form.CopyStatus.text = "Не удалось прочитать лог.";
            return;
        }
        form.ClipboardBuffer.plainText = log;
        form.ClipboardBuffer.selectAll();
        form.ClipboardBuffer.copy();
        form.CopyStatus.text = "Лог скопирован.";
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
