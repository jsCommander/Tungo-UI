function Controller() {
    if (!installer.isInstaller()) {
        var check = installer.execute("/bin/sh", ["/opt/TunGo/installer/prepare.sh", "check-running"]);
        if (check[1] != 0)
            throw new Error("Закройте TunGo через «Выход» перед удалением приложения.");
    }
    if (installer.isInstaller()) {
        var work = installer.environmentVariable("TUNGO_SETUP_WORK");
        if (!work)
            throw new Error("Запустите установку из файла TunGo-Setup.run.");
        installer.setValue("TunGoSetupWork", work);
        var process = installer.execute("/bin/sh", ["-c", "echo \"$PPID\""]);
        installer.setValue("TunGoSetupPID", process[0].trim());
        var token = work.split("/").pop();
        // IFW must not rewrite a restored old components file on teardown.
        // Its own maintenance configuration remembers this new file name.
        installer.setValue("TargetConfigurationFile", "components-" + token + ".xml");
        // IFW's CLI rejects an existing maintenance tool unconditionally.
        // Validate an unused path here; our beginInstallation preflight owns
        // existing/partial installations. Never extract into this check path.
        if (installer.isCommandLineInstance()) {
            installer.setValue("TargetDir", work + "/destination-check");
        }
        installer.installationStarted.connect(beginTransaction);
        installer.installationFinished.connect(finishTransaction);
    }
    installer.setDefaultPageVisible(QInstaller.TargetDirectory, false);
    installer.setDefaultPageVisible(QInstaller.ComponentSelection, false);
    installer.setDefaultPageVisible(QInstaller.LicenseCheck, false);
    installer.setDefaultPageVisible(QInstaller.StartMenuSelection, false);
    installer.setValue("FinishedText", installer.isInstaller()
        ? "Теперь TunGo можно открыть из меню приложений."
        : "Ваши профили сохранены.");
    installer.installationFinished.connect(installationCompleted);
    installer.uninstallationFinished.connect(installationCompleted);
}

function beginTransaction() {
    var work = installer.value("TunGoSetupWork");
    try {
        var expected = installer.isCommandLineInstance()
            ? work + "/destination-check" : "/opt/TunGo";
        if (installer.value("TargetDir") !== expected)
            throw new Error("TunGo нужно установить в /opt/TunGo.");
        installer.setValue("TargetDir", "/opt/TunGo");
        var stop = installer.value("TunGoCloseRunning") === "true" ? "stop" : "check-running";
        // The session bus belongs to the user: exit BEFORE elevation.
        if (!installer.performOperation("Execute", ["/bin/sh", work + "/stop.sh", stop]))
            throw new Error("TunGo не завершился. Файлы не заменены.");
        installer.gainAdminRights();
        if (!installer.performOperation("Execute", ["/bin/sh", work + "/prepare.sh", "prepare"]))
            throw new Error("Не удалось подготовить систему. Файлы не заменены.");
        if (!installer.performOperation("Execute", ["/bin/sh", work + "/replace.sh", "backup",
                                                   installer.value("TunGoSetupPID")]))
            throw new Error("Не удалось сохранить предыдущую установку.");
        installer.setValue("TunGoSetupActive", "true");
    } catch (error) {
        // A JS exception in a signal slot alone does NOT stop IFW, and an
        // empty TargetDir reverts to its default. Cancel AND divert IFW's
        // initial Mkdir/permission handling into our disposable workspace.
        // No operation may touch the existing installation on this path.
        installer.setValue("FinishedText", String(error));
        installer.setCanceled();
        installer.setValue("TargetDir", work + "/aborted");
        console.log(String(error));
    }
}

function finishTransaction() {
    if (installer.value("TunGoSetupActive") !== "true")
        return;
    try {
        installer.gainAdminRights();
    } catch (error) {
        installer.setValue("FinishedText", "Установка не завершена. Предыдущая копия сохранена в /opt/TunGo.previous.");
        installer.setCanceled();
        return;
    }
    var command = installer.status === QInstaller.Success ? "finish" : "restore";
    if (!installer.performOperation("Execute", ["/bin/sh", installer.value("TunGoSetupWork") + "/replace.sh",
                                               command, installer.value("TunGoSetupPID")])) {
        installer.setValue("FinishedText", "Не удалось завершить замену. Предыдущая копия сохранена в /opt/TunGo.previous.");
        installer.setCanceled();
        return;
    }
    if (command === "restore")
        installer.setValue("FinishedText", "Установка не завершена. Предыдущая копия восстановлена. Профили сохранены.");
    installer.setValue("TunGoSetupActive", "false");
}

function installationCompleted() {
    if (installer.status != QInstaller.Success)
        return;
    var page = gui.pageById(QInstaller.PerformInstallation);
    if (!page)
        return; // There are no widgets in CLI mode.
    page.title = installer.isInstaller() ? "Установка завершена" : "Удаление завершено";
    page.ProgressLabel.text = installer.isInstaller() ? "TunGo установлен." : "TunGo удалён.";
    page.DownloadStatus.text = "";
}

Controller.prototype.IntroductionPageCallback = function() {
    var page = gui.currentPageWidget();
    page.title = installer.isInstaller() ? "Установка TunGo" : "Удаление TunGo";
    page.MessageLabel.text = installer.isInstaller()
        ? "<p>Установим TunGo и добавим его в меню приложений.</p>"
          + "<p>Существующую установку обновим или восстановим. Профили сохранятся.</p>"
        : "<p>Мастер удалит TunGo. Ваши профили останутся на компьютере.</p>";
};

Controller.prototype.ReadyForInstallationPageCallback = function() {
    // Keep IFW's actual disk-space/component errors instead of hiding them.
    if (!gui.isButtonEnabled(buttons.CommitButton))
        return;
    var page = gui.currentPageWidget();
    page.title = installer.isInstaller() ? "Начать установку?" : "Удалить TunGo?";
    page.MessageLabel.text = installer.isInstaller()
        ? "<p>Для установки потребуется пароль администратора.</p>"
          + "<p>Если не хватает программ для подключения, мастер скачает их "
           + "автоматически. Для этого нужен интернет.</p>"
        : "<p>TunGo будет удалён из меню приложений.</p>"
           + "<p>Ваши профили и общие системные программы не удаляются.</p>";
    var running = installer.isInstaller()
        ? installer.execute("/bin/sh", [installer.value("TunGoSetupWork") + "/stop.sh", "check-running"]) : ["", 0];
    if (running[1] !== 0) {
        var answer = QMessageBox.question("TunGoCloseRunning", "Закрыть TunGo?",
            "TunGo сейчас работает. Закрыть приложение и установить новую версию?\n\n"
            + "VPN отключится. Дождёмся очистки сети, затем заменим файлы. Профили сохранятся.",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No);
        installer.setValue("TunGoCloseRunning", answer === QMessageBox.Yes ? "true" : "false");
        if (answer !== QMessageBox.Yes) {
            gui.rejectWithoutPrompt();
            return;
        } else {
            page.MessageLabel.text += "<p>Перед установкой закроем TunGo и отключим VPN.</p>";
        }
    }
};

Controller.prototype.PerformInstallationPageCallback = function() {
    var page = gui.currentPageWidget();
    // The real IFW log receives extraction progress and live stdout/stderr.
    // Expanding it keeps the completed log open until the user presses Next.
    if (!page.DetailsBrowser.visible)
        page.DetailsButton.click();
    page.DetailsButton.visible = false;
};

Controller.prototype.FinishedPageCallback = function() {
    var page = gui.currentPageWidget();
    if (installer.status == QInstaller.Success)
        page.title = installer.isInstaller() ? "TunGo установлен" : "TunGo удалён";
};
