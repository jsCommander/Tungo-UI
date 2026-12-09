function Controller() {
    if (!installer.isInstaller()) {
        var check = installer.execute("/bin/sh", ["/opt/TunGo/installer/prepare.sh", "check-running"]);
        if (check[1] != 0)
            throw new Error("Закройте TunGo через «Выход» перед удалением приложения.");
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
          + "<p>Если TunGo уже запущен, закройте его через «Выход».</p>"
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
