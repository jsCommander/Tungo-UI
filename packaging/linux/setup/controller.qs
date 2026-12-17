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
        var process = installer.execute("/bin/sh", ["-c", "printf '%s\\n' \"$PPID\"; id -u; id -g"]);
        var identity = process.length === 2 ? process[0].trim().match(/^([1-9][0-9]*)\n([0-9]+)\n([0-9]+)$/) : null;
        if (!identity || process[1] !== 0)
            throw new Error("Не удалось определить процесс установщика. См. лог установки.");
        installer.setValue("TunGoSetupPID", identity[1]);
        installer.setValue("TunGoSetupUID", identity[2]);
        installer.setValue("TunGoSetupGID", identity[3]);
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
        if (!installer.isCommandLineInstance()) {
            // Don't offer to skip a failed operation. Roll back and show the result.
            installer.setMessageBoxAutomaticAnswer("installationErrorWithCancel", QMessageBox.Cancel);
            installer.setMessageBoxAutomaticAnswer("installationError", QMessageBox.Ok);
            installer.titleMessageChanged.connect(function() {
                var page = gui.pageById(QInstaller.PerformInstallation);
                if (page)
                    page.title = "";
            });
        }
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

function setupLog(message) {
    console.log("[TunGo Setup] " + message);
    if (installer.isCommandLineInstance())
        return;
    var page = gui.pageById(QInstaller.PerformInstallation);
    // QTextEdit.append can interpret markup; package manager output is plain text.
    if (page)
        page.DetailsBrowser.append("<span>" + plainHtml(message) + "</span>");
}

function plainHtml(text) {
    return text.replace(/&/g, "&amp;").replace(/</g, "&lt;")
               .replace(/>/g, "&gt;").replace(/\n/g, "<br>");
}

function runSetupStep(script, args) {
    // execute() captures stdout only. Merge inside the child, including when
    // IFW runs it through the elevated process.
    var command = [ "-c", 'exec "$@" 2>&1', "tungo-setup", "/bin/sh",
                    installer.value("TunGoSetupWork") + "/" + script ].concat(args);
    var result = installer.execute("/bin/sh", command, "", "UTF-8", "UTF-8");
    if (result.length !== 2)
        throw new Error("Не удалось запустить " + script + ".");
    var output = result[0].trim();
    if (output)
        setupLog(output);
    if (result[1] !== 0) {
        var lines = output.split("\n");
        var reason = lines[lines.length - 1] || script;
        throw new Error(reason + " (код выхода " + result[1] + ")");
    }
}

function setupFailure(reason) {
    installer.setValue("TunGoSetupFailure", reason);
    setupLog("Installation failed: " + reason);
}

function beginTransaction() {
    var work = installer.value("TunGoSetupWork");
    var stage = "Проверка каталога установки";
    try {
        var expected = installer.isCommandLineInstance()
            ? work + "/destination-check" : "/opt/TunGo";
        if (installer.value("TargetDir") !== expected)
            throw new Error("TunGo нужно установить в /opt/TunGo.");
        installer.setValue("TargetDir", "/opt/TunGo");
        var stop = installer.value("TunGoCloseRunning") === "true" ? "stop" : "check-running";
        // The session bus belongs to the user: exit BEFORE elevation.
        stage = "Закрытие TunGo";
        setupLog("Checking for running TunGo processes.");
        runSetupStep("stop.sh", [stop]);
        stage = "Получение прав администратора";
        setupLog("Requesting administrator rights.");
        installer.gainAdminRights();
        stage = "Подготовка системы";
        setupLog("Preparing system dependencies and install directories.");
        runSetupStep("prepare.sh", ["prepare"]);
        stage = "Резервная копия";
        setupLog("Preparing the previous installation for replacement.");
        runSetupStep("replace.sh", ["backup", installer.value("TunGoSetupPID")]);
        installer.setValue("TunGoSetupActive", "true");
    } catch (error) {
        // A JS exception in a signal slot alone does NOT stop IFW, and an
        // empty TargetDir reverts to its default. Cancel AND divert IFW's
        // initial Mkdir/permission handling into our disposable workspace.
        // No operation may touch the existing installation on this path.
        var reason = stage + ": " + error.message;
        setupFailure(reason);
        installer.setCanceled();
        installer.setValue("TargetDir", work + "/aborted");
    }
}

function finishTransaction() {
    if (installer.value("TunGoSetupActive") !== "true")
        return;
    try {
        installer.gainAdminRights();
    } catch (error) {
        setupFailure("Не удалось получить права для завершения установки: " + error.message
                     + ". Резервный каталог: /opt/TunGo.previous.");
        installer.setCanceled();
        return;
    }
    var command = installer.status === QInstaller.Success ? "finish" : "restore";
    try {
        runSetupStep("replace.sh", [command, installer.value("TunGoSetupPID")]);
    } catch (error) {
        setupFailure("Не удалось завершить замену: " + error.message
                     + ". Резервный каталог: /opt/TunGo.previous.");
        installer.setCanceled();
        return;
    }
    installer.setValue("TunGoSetupActive", "false");
}

function installationCompleted() {
    if (installer.isCommandLineInstance())
        return;
    if (installer.isInstaller()) {
        installer.setAutomatedPageSwitchEnabled(true);
        return;
    }
    var page = gui.pageById(QInstaller.PerformInstallation);
    if (!page)
        return;
    if (installer.status != QInstaller.Success)
        return;
    page.title = "Удаление завершено";
    page.ProgressLabel.text = "TunGo удалён.";
    page.DownloadStatus.text = "";
}

function installationFailureText() {
    var reason = installer.value("TunGoSetupFailure");
    var log = installer.readFile(installer.environmentVariable("TUNGO_SETUP_LOG"), "UTF-8");
    // IFW emits the real operation error to its verbose log before rollback.
    if (!reason) {
        var failures = log.match(/^.*Operation ".*" with arguments ".*" failed: .+$/gm);
        var errors = log.match(/^.*installationError : [^:\n]+ : .+$/gm);
        if (failures)
            reason = failures[failures.length - 1].replace(/^.* failed: /, "");
        else if (errors)
            reason = errors[errors.length - 1].replace(/^.*installationError : [^:\n]+ : /, "");
    }
    return reason || "Установка прервана. Подробности в журнале установки.";
}

Controller.prototype.IntroductionPageCallback = function() {
    var page = gui.currentPageWidget();
    if (installer.isInstaller()) {
        // The introduction has no separate IFW page-list title; use its
        // object name as the sidebar fallback when the native title is hidden.
        page.objectName = "Обзор";
        page.title = "";
    } else {
        page.title = "Удаление TunGo";
    }
    page.MessageLabel.text = installer.isInstaller()
        ? "<p>Мастер установит TunGo или обновит его, если приложение уже есть на компьютере.</p>"
          + "<p>Ваши профили сохранятся.</p>"
        : "<p>Мастер удалит TunGo. Ваши профили останутся на компьютере.</p>";
};
Controller.prototype["ОбзорCallback"] = function() {
    this.IntroductionPageCallback();
};

Controller.prototype.ReadyForInstallationPageCallback = function() {
    // Keep IFW's actual disk-space/component errors instead of hiding them.
    if (!gui.isButtonEnabled(buttons.CommitButton))
        return;
    var page = gui.currentPageWidget();
    page.title = installer.isInstaller() ? "" : "Удалить TunGo?";
    if (installer.isInstaller()) {
        page.TaskDetailsBrowser.visible = false;
        page.MessageLabel.alignment = 0x21; // Qt::AlignLeft | Qt::AlignTop
    }
    page.MessageLabel.text = installer.isInstaller()
        ? "<p>Нажмите «Установить». Чтобы мастер мог установить TunGo, система может запросить пароль администратора.</p>"
          + "<p>Если не хватает системных пакетов, мастер скачает их из интернета.</p>"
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
    page.DetailsButton.visible = false;
    if (!installer.isInstaller()) {
        if (!page.DetailsBrowser.visible)
            page.DetailsButton.click();
        return;
    }

    page.title = "";
    page.ProgressLabel.visible = false;
    page.DownloadStatus.visible = false;
    var packageComponent = installer.componentByName("io.github.jscommander.tungo");
    var journal = packageComponent.userInterface("InstallationLogs").JournalView;
    var details = page.DetailsBrowser;
    // IFW keeps writing progress to its native details widget even when hidden.
    details.visible = false;
    page.ProductImagesScrollArea.visible = false;
    var previous = details.plainText;
    journal.plainText = previous;
    function updateJournal() {
        var current = details.plainText;
        if (previous && current.indexOf(previous + "\n") === 0)
            journal.append("<span>" + plainHtml(current.slice(previous.length + 1)) + "</span>");
        else
            journal.plainText = current;
        previous = current;
    }
    details.textChanged.connect(updateJournal);
    installer.installationFinished.connect(function() {
        details.textChanged.disconnect(updateJournal);
    });
};

Controller.prototype.FinishedPageCallback = function() {
    var page = gui.currentPageWidget();
    if (!installer.isInstaller()) {
        if (installer.status == QInstaller.Success)
            page.title = "TunGo удалён";
        return;
    }
    page.title = "";
    if (installer.status == QInstaller.Success) {
        page.MessageLabel.text = "<h2>TunGo установлен</h2><p>Откройте TunGo из меню приложений.</p>";
    } else {
        page.MessageLabel.text = '<h2 style="color:#ff9a94">Не удалось установить TunGo</h2>'
                               + '<p style="color:#ffb1ad">' + plainHtml(installationFailureText()) + "</p>";
        gui.setWizardPageButtonText(QInstaller.InstallationFinished, buttons.FinishButton, "Закрыть");
    }
    var packageComponent = installer.componentByName("io.github.jscommander.tungo");
    if (packageComponent && installer.removeWizardPageItem(packageComponent, "InstallationLogs")) {
        var form = packageComponent.userInterface("InstallationLogs");
        var fullLog = installer.readFile(installer.environmentVariable("TUNGO_SETUP_LOG"), "UTF-8");
        if (fullLog)
            form.JournalView.plainText = fullLog;
        installer.addWizardPageItem(packageComponent, "InstallationLogs", QInstaller.InstallationFinished);
        form.visible = true;
    }
};
