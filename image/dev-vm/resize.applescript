-- Grow the main disk of a (stopped) VM. Usage: osascript resize.applescript NAME SIZE_MIB
on run argv
  set sizeMiB to (item 2 of argv) as integer
  tell application "UTM"
    set vm to virtual machine named (item 1 of argv)
    set cfg to configuration of vm
    set ds to drives of cfg
    set newDrives to {{id:(id of item 1 of ds), guest size:sizeMiB}}
    repeat with i from 2 to count of ds
      set end of newDrives to {id:(id of item i of ds)}
    end repeat
    set drives of cfg to newDrives
    update configuration vm with cfg
  end tell
end run
