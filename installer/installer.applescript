-- The window people see when they open "Install MacYMO" from the disk image.
property usbChoice : "USB cable"
property serverChoice : "DYMO LabelWriter Print Server"
property removeChoice : "Remove MacYMO from this Mac"

on run
	set picked to choose from list {usbChoice, serverChoice, removeChoice} with title "MacYMO" with prompt "How is your LabelWriter 450 Twin Turbo connected?" default items {usbChoice} OK button name "Continue"
	if picked is false then return
	set choice to item 1 of picked
	set tool to "install.sh"
	set args to " usb"
	if choice is serverChoice then
		set answer to display dialog "Enter the print server's IP address or name." default answer "" with title "MacYMO" buttons {"Cancel", "Install"} default button "Install"
		set args to " server " & quoted form of (text returned of answer)
	else if choice is removeChoice then
		set tool to "uninstall.sh"
		set args to ""
	end if
	try
		set tool to "/bin/bash " & quoted form of (POSIX path of (path to resource tool))
		set message to do shell script tool & args with administrator privileges
		if choice is removeChoice then
			display dialog message with title "MacYMO" buttons {"OK"} default button "OK"
		else
			display dialog message & return & return & "Next, check which label is on each roll. Open MacYMO Labels in your Applications folder whenever you change a roll." with title "MacYMO" buttons {"Continue"} default button "Continue"
			do shell script "open '/Applications/MacYMO Labels.app'"
		end if
	on error problem number code
		if code is not -128 then display dialog problem with title "MacYMO" buttons {"OK"} default button "OK" with icon stop
	end try
end run
