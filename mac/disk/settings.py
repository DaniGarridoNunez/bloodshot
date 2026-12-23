# How the window of the disk image looks, for dmgbuild. scripts/release.sh uses it.
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
icon = defines["app"] + "/Contents/Resources/Bloodshot.icns"
background = defines["here"] + "/window.png"
window_rect = ((300, 300), (660, 420))
icon_locations = {"Bloodshot.app": (180, 190), "Applications": (480, 190)}
icon_size = 128
text_size = 13
format = "ULFO"
