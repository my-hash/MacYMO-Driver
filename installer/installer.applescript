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
		set message to do shell script "/bin/bash " & quoted form of (POSIX path of (path to resource tool)) & args with administrator privileges
		if choice is not removeChoice then set message to message & return & return & "Choose MacYMO when you print."
		display dialog message with title "MacYMO" buttons {"OK"} default button "OK"
	on error problem number code
		if code is not -128 then display dialog problem with title "MacYMO" buttons {"OK"} default button "OK" with icon stop
	end try
end run
