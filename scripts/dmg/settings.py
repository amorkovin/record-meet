# dmgbuild settings for Record Meet's installer window (used by scripts/package.sh).
# Expects -D app=<path to RecordMeet.app> -D background=<path to background.png>; the @2x file next to
# it is picked up automatically. Icon centres must match scripts/dmg/background.swift.
import os.path

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")  # volume icon

background = defines["background"]  # noqa: F821
window_rect = ((200, 120), (540, 380))
default_view = "icon-view"
show_toolbar = False
show_sidebar = False
show_status_bar = False
show_pathbar = False
show_tab_view = False
show_icon_preview = False

icon_size = 128
text_size = 13
label_pos = "bottom"
arrange_by = None
icon_locations = {
    app_name: (140, 170),
    "Applications": (400, 170),
}
