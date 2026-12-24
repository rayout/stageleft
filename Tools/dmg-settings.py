# Evaluated by dmgbuild. All files come from the build staging directory.
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
background = defines["background"]
icon = app + "/Contents/Resources/StageLeft.icns"
window_rect = ((150, 150), (640, 380))
icon_locations = {"StageLeft.app": (160, 190), "Applications": (480, 190)}
icon_size = 108
text_size = 14
format = "UDZO"
size = "48m"
default_view = "icon-view"
