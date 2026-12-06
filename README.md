# Tray Music Player (Godot 4.3+)

1. Open `project.godot` in Godot 4.3 or newer (4.4/4.5 work too).
2. Press F5 to run. The app starts hidden: look for the blue play icon in the system tray.
3. Export for Windows: Project > Export > Windows Desktop. Under "Application" you can set the .exe icon.

Tray: left click = show/hide, middle click = play/pause, right click = menu (Quit etc.)
Window: fixed size, can't be moved or resized, X / Esc / Alt+F4 hides it to the tray.

Library: "+ Folder" (recursive), "+ Files", or drop files/folders onto the window. Rescan re-reads known folders.
Playback list: drag songs from Library (or use "Add to playback" / double-click), drag inside to reorder,
drag a song from the playback list onto the Library list (or press Del) to remove it. Shift/Ctrl-click and Ctrl+A multi-select.
Only songs in the playback list can be played.

Formats: mp3, ogg (Vorbis), wav. Embedded covers: ID3v2 APIC (mp3) and METADATA_BLOCK_PICTURE (ogg).
Falls back to cover.jpg / folder.png etc. in the song's folder.
State is saved in Godot's user:// folder (%APPDATA%/Godot/app_userdata/Tray Music Player).

## OS media integration (Windows, Godot 4.4+)
On start the app launches a hidden PowerShell helper (written to user://smtc_helper.ps1 from scripts/smtc_script.gd)
that owns a System Media Transport Controls session. Other apps and Windows itself then see the current song
(title, artist, album, cover, position) and can control it: media keys, the Windows volume/media flyout,
lock screen, Bluetooth headset buttons (play, pause, stop, next, previous, seek).
Helper messages show up in Godot's output as "[os_media] ...".

## Duplicates
"Hide duplicates" in the library: files with the same artist + title (case/punctuation/track-number
insensitive) and a length within 3 s count as one song. Only the best file stays visible:
lossless wav > highest bitrate (ogg weighted x1.25) > biggest file > has embedded cover.
The playback list is unaffected. Length/bitrate are read from the file headers while scanning.
