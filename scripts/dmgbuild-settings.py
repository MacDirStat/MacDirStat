"""Finder layout for the MacDirStat drag-and-drop installer disk image."""

app = defines["app"]
background_path = defines["background"]

files = [(app, "MacDirStat.app")]
symlinks = {"Applications": "/Applications"}

icon_locations = {
    "MacDirStat.app": (150, 137),
    "Applications": (410, 137),
}
background = background_path
window_rect = ((130, 80), (560, 286))
default_view = "icon-view"
show_icon_preview = False
show_sidebar = False
show_status_bar = False
show_toolbar = False
show_pathbar = False
arrange_by = None
icon_size = 96
text_size = 14
label_pos = "bottom"
