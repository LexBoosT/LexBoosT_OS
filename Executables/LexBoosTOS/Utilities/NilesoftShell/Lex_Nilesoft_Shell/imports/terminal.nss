menu(type='*' where=(sel.count or wnd.is_taskbar or wnd.is_edit) title=title.terminal sep=sep.top image=icon.run_with_powershell)
{
	$tip_run_admin=["\xE1A7 Press [SHIFT key] or [RIGHT-CLICK] to run " + this.title + " as administrator", tip.warning, 1.0]
	$has_admin=key.shift() or key.rbutton()

	item(title=title.command_prompt tip=tip_run_admin admin=has_admin image cmd-prompt=`/K TITLE Command Prompt &ver& PUSHD "@sel.dir"`)
	item(title=title.windows_powershell admin=has_admin tip=tip_run_admin image cmd-ps=`-noexit -command Set-Location -Path '@sel.dir'`)
	// sel.dir = the folder itself, or the parent folder when a file is selected
	// (sel.path pointed wt -d at the file itself).
	item(where=package.exists("WindowsTerminal")
			title=title.Windows_Terminal
			tip=tip_run_admin
			admin=has_admin
			image='@package.path("WindowsTerminal")\WindowsTerminal.exe'
			cmd="wt.exe"
			arg=`-d "@sel.dir\."`)

	sep()
	item(title=loc.command_prompt_admin admin=true image cmd-prompt=`/K TITLE Command Prompt (Admin) &ver& PUSHD "@sel.dir"`)
	item(title=loc.windows_powershell_admin admin=true image cmd-ps=`-noexit -command Set-Location -Path '@sel.dir'`)
	item(where=package.exists("WindowsTerminal")
			title=loc.windows_terminal_admin
			admin=true
			image='@package.path("WindowsTerminal")\WindowsTerminal.exe'
			cmd="wt.exe"
			arg=`-d "@sel.dir\."`)
}

// PowerShell .ps1 script menu
menu(mode="single" type='file' find='.ps1' title=loc.powershell_script image=icon.run_with_powershell)
{
	item(title=loc.run_with_powershell image=icon.run_with_powershell cmd='powershell.exe' args='-NoProfile -ExecutionPolicy Bypass -File @sel.path.quote')
	item(title=loc.run_with_powershell_admin image=icon.run_with_powershell admin=true cmd='powershell.exe' args='-NoProfile -ExecutionPolicy Bypass -File @sel.path.quote')
}

// Batch .bat/.cmd script menu
menu(mode="single" type='file' find='.bat|.cmd' title=loc.batch_script image=icon.run_with_powershell)
{
	item(title=loc.run_batch image=icon.run_with_powershell cmd='cmd.exe' args='/K @sel.path.quote')
	item(title=loc.run_batch_admin image=icon.run_with_powershell admin=true cmd='cmd.exe' args='/K @sel.path.quote')
}
