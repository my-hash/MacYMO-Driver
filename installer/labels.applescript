-- "MacYMO Labels": says which label is on each roll, and changes it.
property notSet : "Not set"

on tool(args)
	return "/bin/bash " & quoted form of (POSIX path of (path to resource "labels.sh")) & " " & args
end tool

on loaded(side)
	set label to do shell script tool("show " & side)
	if label is "" then return notSet
	return label
end loaded

on change(side)
	set known to paragraphs of (do shell script tool("list"))
	set picked to choose from list ({notSet} & known) with title "MacYMO Labels" with prompt "Which label is on the " & side & " roll, seen from the front?" & return & "The DYMO number is on the back of the labels and on the box." default items {loaded(side)} OK button name "Save"
	if picked is false then return
	set number_ to "none"
	if item 1 of picked is not notSet then set number_ to text 1 thru 5 of item 1 of picked
	set command to tool("set " & side & " " & number_)
	try
		do shell script command
	on error
		-- Accounts that may not manage printers need an administrator's password.
		do shell script command with administrator privileges
	end try
end change

on run
	try
		if loaded("left") is notSet and loaded("right") is notSet then
			change("left")
			change("right")
		end if
		repeat
			set answer to display dialog "Left roll:" & return & loaded("left") & return & return & "Right roll:" & return & loaded("right") with title "MacYMO Labels" buttons {"Change Left", "Change Right", "Done"} default button "Done"
			if button returned of answer is "Done" then return
			if button returned of answer is "Change Left" then change("left")
			if button returned of answer is "Change Right" then change("right")
		end repeat
	on error problem number code
		if code is not -128 then display dialog problem with title "MacYMO Labels" buttons {"OK"} default button "OK" with icon stop
	end try
end run
