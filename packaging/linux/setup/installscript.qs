function Component() {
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
    component.addElevatedOperation("Execute", "/bin/sh", "@TargetDir@/installer/prepare.sh", "prepare");
    component.addElevatedOperation("Execute", "/bin/echo",
                                  "\n[Подключение] Настраиваем подключение к VPN.");
    component.addElevatedOperation("Copy", "@TargetDir@/tungo-tunnel", "/usr/local/lib/tungo/tungo-tunnel");
    component.addElevatedOperation("Copy", "@TargetDir@/io.github.jscommander.tungo.policy",
                                  "/usr/share/polkit-1/actions/io.github.jscommander.tungo.policy");
    component.addElevatedOperation("Execute", "/bin/echo",
                                  "\n[Меню приложений] Добавляем TunGo и команду удаления.");
    component.addElevatedOperation("Copy", "@TargetDir@/installer/tungo.desktop",
                                  "/usr/local/share/applications/io.github.jscommander.tungo.desktop");
    component.addElevatedOperation("Copy", "@TargetDir@/installer/tungo-maintenance.desktop",
                                   "/usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop");
    component.addElevatedOperation("Execute", "/bin/sh", "@TargetDir@/installer/prepare.sh",
                                  "verify");
    // Undo runs in reverse order: refuse removal while TunGo is still running.
    component.addElevatedOperation("Execute", "/bin/true", "UNDOEXECUTE",
                                  "/bin/sh", "@TargetDir@/installer/prepare.sh", "check-running");
};
