#pragma once

/// Locks this process and all that it starts in for good: they read the system and `file`, write in
/// `folder`, and reach nobody. For work on files that may have been made to do harm. 0 if all of it worked.
int larkspur_lock_down(const char *file, const char *folder);

/// Runs a program that says nothing and waits for it. What it ended with, or -1.
int larkspur_run(const char *program, char *const words[]);
