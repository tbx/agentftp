# Layout of the disk image, used by scripts/build-dmg.sh (dmgbuild).
app = defines["app"]
format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"
background = defines["background"]
# The height includes the title bar, about 32. The picture is a little taller, so no edge shows.
window_rect = ((240, 200), (640, 432))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 112
text_size = 13
icon_locations = {"AgentFTP.app": (170, 200), "Applications": (470, 200)}
