-- The window people see when they open "Install MacYMO" from the disk image.
property usbChoice : "USB cable"
property serverChoice : "DYMO LabelWriter Print Server"
property removeChoice : "Remove MacYMO from this Mac"
property notSet : "Not set"

-- Asks which label is on a roll. Returns its first DYMO number, or "none".
on askLabel(side, tool)
	set known to paragraphs of (do shell script tool & " labels")
	set current to do shell script tool & " loaded " & side
	if current is not in known then set current to notSet
	set picked to choose from list ({notSet} & known) with title "MacYMO" with prompt "Which label is on the " & side & " roll, seen from the front?" & return & "The DYMO number is on the back of the labels and on the box." default items {current} OK button name "Continue"
	if picked is false then error number -128
	if item 1 of picked is notSet then return "none"
	return text 1 thru 5 of item 1 of picked
end askLabel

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
		if choice is not removeChoice then set args to args & " " & askLabel("left", tool) & " " & askLabel("right", tool)
		set message to do shell script tool & args with administrator privileges
		if choice is not removeChoice then set message to message & return & return & "Choose MacYMO when you print."
		display dialog message with title "MacYMO" buttons {"OK"} default button "OK"
	on error problem number code
		if code is not -128 then display dialog problem with title "MacYMO" buttons {"OK"} default button "OK" with icon stop
	end try
end run
