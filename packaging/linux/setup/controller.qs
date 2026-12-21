function Controller() {
    if (!installer.isInstaller()) {
        var check = installer.execute("/bin/sh", ["/opt/TunGo/installer/setup.sh", "check-running"]);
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
        var sudoUID = installer.environmentVariable("SUDO_UID") || "";
        installer.setValue("TunGoVPNUID", identity[2] === "0" && /^[1-9][0-9]*$/.test(sudoUID)
            ? sudoUID : identity[2]);
        // Qt will not validate a directory containing a maintenance tool. Use
        // a temporary path until the installer's preflight owns the replacement.
        installer.setValue("TargetDir", work + "/destination-check");
        // Qt may still write its component index after a failed installation.
        // Do not overwrite the index used by the restored maintenance tool.
        installer.setValue("TargetConfigurationFile", "components-" + work.split("/").pop() + ".xml");
        installer.installationStarted.connect(prepareInstallation);
        installer.installationFinished.connect(finishInstallation);
        if (!installer.isCommandLineInstance()) {
            // Don't offer to skip a failed operation; show the result.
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
    if (!installer.isInstaller() || installer.isCommandLineInstance())
        return;
    // Qt resets its details pane between preflight and the copy operations.
    var earlier = installer.value("TunGoPreflightLog") || "";
    installer.setValue("TunGoPreflightLog", earlier + (earlier ? "\n" : "") + message);
    var packageComponent = installer.componentByName("io.github.jscommander.tungo");
    var form = packageComponent && packageComponent.userInterface("InstallationLogs");
    if (form)
        form.JournalView.plainText += (form.JournalView.plainText ? "\n" : "") + message;
}

function plainHtml(text) {
    return text.replace(/&/g, "&amp;").replace(/</g, "&lt;")
               .replace(/>/g, "&gt;").replace(/\n/g, "<br>");
}

function runSetupStep(step, args) {
    var command = [installer.value("TunGoSetupWork") + "/setup.sh", step].concat(args || []);
    var result = installer.execute("/bin/sh", command, "", "UTF-8", "UTF-8");
    if (result.length !== 2)
        throw new Error("Не удалось выполнить шаг " + step + ".");
    var output = result[0].trim();
    if (output)
        setupLog(output);
    if (result[1] !== 0) {
        var lines = output.split("\n");
        var reason = lines[lines.length - 1] || step;
        throw new Error(reason + " (код выхода " + result[1] + ")");
    }
    return output;
}

function setupFailure(reason) {
    installer.setValue("TunGoSetupFailure", reason);
    setupLog("Installation failed: " + reason);
}

function prepareInstallation() {
    var work = installer.value("TunGoSetupWork");
    var stage = "Проверка каталога установки";
    try {
        if (installer.value("TargetDir") !== work + "/destination-check")
            throw new Error("TunGo нужно установить в /opt/TunGo.");
        runSetupStep("check-install-paths");
        stage = "Закрытие TunGo";
        // The user owns the session bus; request Quit before elevating.
        runSetupStep(installer.value("TunGoCloseRunning") === "true" ? "quit-app" : "check-running");
        stage = "Получение прав администратора";
        setupLog("Requesting administrator rights.");
        installer.gainAdminRights();
        stage = "Подготовка системы";
        setupLog("Preparing system dependencies and install directories.");
        runSetupStep("prepare-system");
        stage = "Подготовка замены";
        installer.setValue("TunGoReplacementStarted", "true");
        runSetupStep("begin-installation", [installer.value("TunGoSetupPID")]);
        installer.setValue("TargetDir", "/opt/TunGo");
        installer.setValue("TunGoSystemPrepared", "true");
    } catch (error) {
        // A JS exception in a signal slot alone does NOT stop IFW, and an
        // empty TargetDir reverts to its default. Cancel AND divert IFW's
        // initial Mkdir/permission handling into our disposable workspace.
        // No operation may touch the occupied installation path.
        var reason = stage + ": " + error.message;
        setupFailure(reason);
        installer.setCanceled();
        installer.setValue("TargetDir", work + "/aborted");
        restoreAfterFailure();
    }
}

function restoreAfterFailure() {
    if (installer.value("TunGoReplacementStarted") !== "true")
        return;
    installer.setValue("TunGoReplacementStarted", "false");
    try {
        installer.gainAdminRights();
        var output = runSetupStep("restore-installation", [installer.value("TunGoSetupPID")]);
        if (output.indexOf("[Recovery] The previous TunGo version was restored.") !== -1)
            installer.setValue("TunGoRecoveryMessage", "Предыдущая версия TunGo восстановлена.");
    } catch (error) {
        installer.setValue("TunGoRecoveryMessage",
            "Не удалось восстановить предыдущую версию. Проверьте журнал и /opt/TunGo.previous.");
        setupLog("Failed to restore the previous installation: " + error.message);
    }
}

function finishInstallation() {
    if (installer.value("TunGoReplacementStarted") !== "true")
        return;
    if (installer.status === QInstaller.Success) {
        try {
            installer.gainAdminRights();
            runSetupStep("commit-installation", [installer.value("TunGoSetupPID")]);
            installer.setValue("TunGoReplacementStarted", "false");
            return;
        } catch (error) {
            setupFailure("Не удалось завершить установку: " + error.message);
            installer.setCanceled();
        }
    }
    restoreAfterFailure();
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
    // IFW emits the operation error to its verbose log.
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
        ? "<p>Мастер установит TunGo или обновит установленную версию. Если установка не завершится, мастер восстановит предыдущую версию.</p>"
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
    if (installer.isInstaller()) {
        var work = installer.value("TunGoSetupWork");
        var running = installer.execute("/bin/sh", [work + "/setup.sh", "check-running"]);
        if (running[1] !== 0) {
            var answer = QMessageBox.question("TunGoCloseRunning", "Закрыть TunGo?",
                "TunGo сейчас работает. Закрыть приложение и продолжить установку?\n\n"
                + "Мастер дождётся отключения VPN. Профили сохранятся.",
                QMessageBox.Yes | QMessageBox.No, QMessageBox.No);
            installer.setValue("TunGoCloseRunning", answer === QMessageBox.Yes ? "true" : "false");
            if (answer !== QMessageBox.Yes)
                gui.rejectWithoutPrompt();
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
    var preflight = installer.value("TunGoPreflightLog") || "";
    function replaceJournal(output) {
        journal.plainText = preflight + (preflight && output ? "\n" : "") + output;
    }
    replaceJournal(previous);
    function updateJournal() {
        var current = details.plainText;
        var currentPreflight = installer.value("TunGoPreflightLog") || "";
        if (currentPreflight === preflight && previous && current.indexOf(previous + "\n") === 0)
            journal.append("<span>" + plainHtml(current.slice(previous.length + 1)) + "</span>");
        else {
            preflight = currentPreflight;
            replaceJournal(current);
        }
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
        var recovery = installer.value("TunGoRecoveryMessage");
        if (recovery)
            page.MessageLabel.text += "<p>" + plainHtml(recovery) + "</p>";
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
