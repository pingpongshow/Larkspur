"""Runs the Orca screen reader with the silent voice beside this file."""
import runpy, sys
import speechd  # Loaded first, so that Orca does not find the real one.
sys.argv[0] = "/usr/bin/orca"
runpy.run_path("/usr/bin/orca", run_name="__main__")
