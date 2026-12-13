"""Some files for the desktop of the home folder for testing."""
import glob, os, shutil
HERE = "/tmp/files-home/Desktop"
os.makedirs(HERE + "/Projects")
for name in ("Plan.txt", "Shopping list.txt", "A picture of something with a long name.txt"): open(f"{HERE}/{name}", "w").write(name)
for i, path in enumerate(sorted(glob.glob("/tmp/files-home/Pictures/Colour*"))[:2]): shutil.copy(path, f"{HERE}/Photo {i + 1}.png")
os.setxattr(HERE + "/Plan.txt", "user.xdg.tags", b"Red")
