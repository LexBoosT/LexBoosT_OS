// modify items
// Remove items by identifiers
modify(mode=mode.multiple
	where=this.id(id.restore_previous_versions,id.cast_to_device)
	vis=vis.remove)

// Move Cut/Copy/Rename/Delete to the top of the menu (Windows 11 icon-row style)
modify(where=this.id(id.cut, id.copy, id.rename, id.delete)
	col=1)
// Paste (and paste shortcut) stay in the icon row only when the clipboard has content;
// when the clipboard is empty Windows leaves the item disabled, so hide it there.
modify(where=!this.disabled and this.id(id.paste, id.paste_shortcut)
	col=1)
modify(where=this.id==id.delete sep="bottom")

modify(type="recyclebin" where=window.is_desktop and this.id==id.empty_recycle_bin pos=1 sep)

// Target menus use the same expression as their title (loc.* / title.*): a hard-coded
// English title ("Pin/Unpin", "file manage") never matches the French menu titles.
// Pin/unpin items are matched by id (language independent) and by English name.
modify(mode=mode.multiple
	where=this.id(id.unpin_from_start, id.unpin_from_start_menu, id.unpin_from_taskbar,
		id.unpin_from_quick_access, id.remove_from_quick_access)
	pos="bottom" menu=loc.pin_unpin)
modify(mode=mode.multiple
	where=this.id(id.pin_to_start, id.pin_to_start_menu, id.pin_to_taskbar,
		id.pin_to_quick_access, id.pin_current_folder_to_quick_access)
	pos="top" menu=loc.pin_unpin)
modify(find="unpin*" pos="bottom" menu=loc.pin_unpin)
modify(find="pin*" pos="top" menu=loc.pin_unpin)

modify(where=this.id==id.copy_as_path menu=loc.file_manage)
modify(type="dir.back|drive.back" where=this.id==id.customize_this_folder pos=1 sep="top" menu=loc.file_manage)

modify(where=str.equals(this.name, ["open in terminal", "open linux shell here",
		"ouvrir dans le terminal", "ouvrir l'interpréteur de commandes linux ici"])
	|| this.id==id.open_powershell_window_here
	pos="bottom" menu=title.terminal)

modify(mode=mode.multiple
	where=this.id(
		id.send_to,
		id.share,
		id.create_shortcut,
		id.set_as_desktop_background,
		id.rotate_left,
		id.rotate_right,
		id.map_network_drive,
		id.disconnect_network_drive,
		id.format,
		id.eject,
		id.give_access_to,
		id.include_in_library,
		id.print
	)
	pos=1 menu=title.more_options)
