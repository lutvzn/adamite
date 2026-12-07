import json
import os
import sys

import gi

gi.require_version("GioUnix", "2.0")
from gi.repository import Gio, GioUnix


def catalog():
    apps = []
    for app in Gio.AppInfo.get_all():
        if not isinstance(app, GioUnix.DesktopAppInfo) or not app.should_show():
            continue
        desktop_id = app.get_id()
        name = app.get_display_name()
        # Flatpaks all run /usr/bin/flatpak, which would match every one of them.
        executable = os.path.basename(app.get_executable() or "")
        terms = dict.fromkeys((
            desktop_id.removesuffix(".desktop"),
            executable if executable != "flatpak" else "",
            app.get_name(),
            *(app.get_keywords() or ()),
            *(app.get_categories() or "").split(";"),
        ))
        apps.append({
            "id": desktop_id,
            "name": name,
            "generic": app.get_generic_name() or "",
            "terms": [term for term in terms if term and term != name],
        })
    return sorted(apps, key=lambda app: (app["name"].casefold(), app["id"]))


if __name__ == "__main__":
    json.dump(catalog(), sys.stdout, ensure_ascii=False, separators=(",", ":"))
