-- The window people see when they open "Install MacYMO" from the disk image.
property usbChoice : "USB cable"
property serverChoice : "DYMO LabelWriter Print Server"
property removeChoice : "Remove MacYMO from this Mac"

on tool(name)
	return "/bin/bash " & quoted form of (POSIX path of (path to resource name))
end tool

on run
	set picked to choose from list {usbChoice, serverChoice, removeChoice} with title "MacYMO" with prompt "How is your LabelWriter 450 Twin Turbo connected?" default items {usbChoice} OK button name "Continue"
	if picked is false then return
	set choice to item 1 of picked
	try
		if choice is removeChoice then
			do shell script tool("server.sh") & " remove; pkill -x MacYMOServer || true"
			set message to do shell script tool("uninstall.sh") with administrator privileges
			display dialog message with title "MacYMO" buttons {"OK"} default button "OK"
			return
		end if
		set args to " usb"
		if choice is serverChoice then
			set answer to display dialog "Enter the print server's IP address or name." default answer "" with title "MacYMO" buttons {"Cancel", "Continue"} default button "Continue"
			set args to " server " & quoted form of (text returned of answer)
		end if
		set answer to display dialog "Do you also want to print labels from websites?" & return & return & "Some websites print through DYMO's own software. The MacYMO server takes its place. It is a small program that runs in the background, and only this Mac can reach it." & return & return & "To print from apps, you don't need it." with title "MacYMO" buttons {"Cancel", "Yes, Add the Server", "No"} default button "No" cancel button "Cancel"
		set web to button returned of answer is not "No"
		set command to tool("install.sh") & args
		if web then set command to command & " && " & tool("install.sh") & " web"
		set message to do shell script command with administrator privileges
	on error problem number code
		if code is not -128 then display dialog problem with title "MacYMO" buttons {"OK"} default button "OK" with icon stop
		return
	end try
	if web then
		try
			display dialog "macOS will now ask you to approve a certificate, so that websites can reach the MacYMO server. It is made on this Mac and only works for this Mac." & return & return & "Expect to enter your Mac password up to 3 times: once to approve the new certificate, and again while older MacYMO certificates are removed." with title "MacYMO" buttons {"Continue"} default button "Continue"
			set message to message & return & (do shell script tool("server.sh") & " start; pkill -x 'MacYMOServer|MacYMOSettings' || true; open '/Applications/MacYMO Server.app'")
		on error problem
			-- The driver is in place either way.
			display dialog message & return & return & problem with title "MacYMO" buttons {"Continue"} default button "Continue" with icon caution
		end try
	end if
	display dialog message & return & return & "Next, check which label is on each roll. Open MacYMO Labels in your Applications folder whenever you change a roll." with title "MacYMO" buttons {"Continue"} default button "Continue"
	do shell script "open '/Applications/MacYMO Labels.app'"
end run
