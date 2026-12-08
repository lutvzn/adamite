loadTemplate("org.kde.plasma.desktop.defaultPanel")

var desktopsArray = desktopsForActivity(currentActivity());
for( var j = 0; j < desktopsArray.length; j++) {
    desktopsArray[j].wallpaperPlugin = 'org.kde.image';
}

// Pin Brave Origin, Dolphin and foot. foot.desktop runs adamite-foot, which starts
// the shared foot server on first use.
panels().forEach(function (panel) {
    panel.widgets("org.kde.plasma.icontasks").forEach(function (tasks) {
        tasks.currentConfigGroup = ["General"];
        tasks.writeConfig("launchers", [
            "applications:brave-origin.desktop",
            "applications:org.kde.dolphin.desktop",
            "applications:foot.desktop",
        ]);
    });
});
